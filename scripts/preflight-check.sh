#!/usr/bin/env bash
# PrivX on-prem HA — Preflight & post-install validation (expected version from privx.env)
# Run on every Core node to check prerequisites and state.
# Exit 0 = all OK, exit 1 = at least one critical check failed.

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

PASS=0
WARN=0
FAIL=0

pass()  { PASS=$((PASS+1)); echo -e "  ${GREEN}✓${NC} $1"; }
warn()  { WARN=$((WARN+1)); echo -e "  ${YELLOW}⚠${NC} $1"; }
fail()  { FAIL=$((FAIL+1)); echo -e "  ${RED}✗${NC} $1"; }

# ---------- Configurable parameters ----------
# If privx.env exists (./privx.env, ../privx.env or /etc/privx-deploy/privx.env)
# the values are read from it. The PRIVX_* variables below remain as overrides.
for _f in "${PRIVX_ENV:-}" "$PWD/privx.env" "$(dirname "$0")/../privx.env" /etc/privx-deploy/privx.env; do
    if [ -n "$_f" ] && [ -f "$_f" ]; then
        # shellcheck disable=SC1090
        set -a
        # shellcheck disable=SC1090
        source "$_f"
        set +a
        echo "privx.env: $_f"
        break
    fi
done
DB_HOST="${PRIVX_DB_HOST:-${DB_HOST:-privx-db}}"
DB_PORT="${PRIVX_DB_PORT:-${DB_PORT:-5432}}"
DB_USER="${PRIVX_DB_USER:-${DB_USER:-privx}}"
DB_NAME="${PRIVX_DB_NAME:-${DB_NAME:-privx}}"
DB_CA="${PRIVX_DB_CA:-${DB_TRUST_ANCHOR:-/opt/privx/etc/privx-db-trust-anchor.pem}}"
DB_PASS="${DB_PASSWORD:-}"

LB_HOST="${PRIVX_LB_HOST:-${PRIVX_FQDN:-privx-lab.local}}"
EXPECTED_VERSION="${PRIVX_VERSION:-46.0}"

NTP_SERVICE="chronyd"

# ---------- 1. OS & Kernel ----------
echo ""
echo "=== 1. Operating system ==="

if [ -f /etc/os-release ]; then
    source /etc/os-release
    if [[ "$ID" =~ ^(rhel|rocky|almalinux|centos)$ ]] && [[ "$VERSION_ID" =~ ^9 ]]; then
        pass "OS: $PRETTY_NAME"
    else
        warn "OS: $PRETTY_NAME — guide tested on RHEL/Rocky 9"
    fi
else
    fail "Cannot determine the distribution"
fi

KERNEL=$(uname -r)
pass "Kernel: $KERNEL"

# ---------- 2. Hostname & DNS ----------
echo ""
echo "=== 2. Hostname & name resolution ==="

HOSTNAME=$(hostname -f 2>/dev/null || hostname)
pass "Hostname: $HOSTNAME"

for HOST in "$DB_HOST" "$LB_HOST"; do
    if getent hosts "$HOST" &>/dev/null; then
        IP=$(getent hosts "$HOST" | awk '{print $1}' | head -1)
        pass "Resolves $HOST → $IP"
    else
        fail "Cannot resolve $HOST — check /etc/hosts or DNS"
    fi
done

# ---------- 3. NTP ----------
echo ""
echo "=== 3. NTP ==="

if systemctl is-active --quiet "$NTP_SERVICE" 2>/dev/null; then
    pass "$NTP_SERVICE running"
else
    fail "$NTP_SERVICE not running"
fi

if grep -q yes < <(timedatectl show --property=NTPSynchronized --value 2>/dev/null); then
    pass "NTP synchronized"
else
    warn "NTP may not be synchronized"
fi

# ---------- 4. Firewall ----------
echo ""
echo "=== 4. Firewall ==="

if systemctl is-active --quiet firewalld 2>/dev/null; then
    pass "firewalld running"
else
    warn "firewalld not running — check your network policies"
fi

# ---------- 5. DB connectivity ----------
echo ""
echo "=== 5. PostgreSQL database ==="

if command -v psql &>/dev/null; then
    pass "psql client present"
else
    warn "psql client not found — install postgresql"
fi

if timeout 5 bash -c "echo >/dev/tcp/$DB_HOST/$DB_PORT" 2>/dev/null; then
    pass "Port $DB_HOST:$DB_PORT reachable"
else
    fail "Port $DB_HOST:$DB_PORT not reachable"
fi

if [ -f "$DB_CA" ]; then
    pass "Database CA present: $DB_CA"

    EXPIRY=$(openssl x509 -enddate -noout -in "$DB_CA" 2>/dev/null | cut -d= -f2)
    if [ -n "$EXPIRY" ]; then
        EXPIRY_EPOCH=$(date -d "$EXPIRY" +%s 2>/dev/null || echo 0)
        NOW_EPOCH=$(date +%s)
        DAYS_LEFT=$(( (EXPIRY_EPOCH - NOW_EPOCH) / 86400 ))
        if [ "$DAYS_LEFT" -lt 30 ]; then
            warn "Database CA expires in $DAYS_LEFT days ($EXPIRY)"
        elif [ "$DAYS_LEFT" -lt 90 ]; then
            warn "Database CA expires in $DAYS_LEFT days ($EXPIRY) — plan the renewal"
        else
            pass "Database CA expires in $DAYS_LEFT days"
        fi
    fi
else
    fail "Database CA not found: $DB_CA"
fi

# SSL connection test
if command -v psql &>/dev/null && [ -f "$DB_CA" ]; then
    if PGPASSWORD="$DB_PASS" psql "host=$DB_HOST port=$DB_PORT dbname=$DB_NAME user=$DB_USER sslmode=verify-full sslrootcert=$DB_CA" -c "SELECT 1;" &>/dev/null; then
        pass "DB SSL verify-full connection OK"
    else
        warn "DB SSL verify-full connection failed (password missing in privx.env, or wrong DB/cert)"
    fi
fi

# ---------- 6. Load Balancer connectivity ----------
echo ""
echo "=== 6. Load Balancer ==="

if timeout 5 bash -c "echo >/dev/tcp/$LB_HOST/443" 2>/dev/null; then
    pass "Port $LB_HOST:443 reachable"
else
    warn "Port $LB_HOST:443 not reachable (it may not be up yet)"
fi

# ---------- 7. PrivX packages ----------
echo ""
echo "=== 7. PrivX packages ==="

PRIVX_PKGS=$(rpm -qa 2>/dev/null | sort | grep -iE 'PrivX|privx' || true)
if [ -n "$PRIVX_PKGS" ]; then
    while IFS= read -r pkg; do
        if [[ "$pkg" == *"$EXPECTED_VERSION"* ]]; then
            pass "Package: $pkg"
        else
            warn "Package is not $EXPECTED_VERSION: $pkg"
        fi
    done <<< "$PRIVX_PKGS"
else
    warn "No PrivX package installed (pre-install run?)"
fi

# ---------- 8. PrivX services ----------
echo ""
echo "=== 8. PrivX services ==="

FAILED=$(systemctl list-units --type=service --state=failed --no-pager --no-legend 2>/dev/null | grep -i privx || true)
if [ -n "$FAILED" ]; then
    while IFS= read -r svc; do
        fail "Failed service: $svc"
    done <<< "$FAILED"
else
    pass "No PrivX service in failed state"
fi

PRIVX_SERVICES=$(systemctl list-units --type=service --no-pager --no-legend 2>/dev/null | grep -i privx || true)
if [ -n "$PRIVX_SERVICES" ]; then
    while IFS= read -r svc; do
        SVC_NAME=$(echo "$svc" | awk '{print $1}')
        SVC_STATE=$(echo "$svc" | awk '{print $4}')
        if [ "$SVC_STATE" = "running" ]; then
            pass "Service running: $SVC_NAME"
        else
            warn "Service not running: $SVC_NAME ($SVC_STATE)"
        fi
    done <<< "$PRIVX_SERVICES"
fi

# ---------- 9. Audit storage ----------
echo ""
echo "=== 9. Audit storage ==="

AUDIT_DIR="/var/privx/audit"
if [ -d "$AUDIT_DIR" ]; then
    pass "Audit directory present: $AUDIT_DIR"

    AUDIT_OWNER=$(stat -c '%U:%G' "$AUDIT_DIR" 2>/dev/null || echo "unknown")
    if [ "$AUDIT_OWNER" = "privx:privx" ]; then
        pass "Audit ownership correct: $AUDIT_OWNER"
    else
        warn "Audit ownership: $AUDIT_OWNER — expected privx:privx"
    fi

    if grep -q "$AUDIT_DIR" < <(mount); then
        pass "Audit directory mounted (NFS/NAS)"
    else
        warn "Audit directory not mounted — check whether it should be shared NFS/NAS"
    fi

    AVAIL=$(df -BG "$AUDIT_DIR" 2>/dev/null | tail -1 | awk '{print $4}' | tr -d 'G')
    if [ -n "$AVAIL" ] && [ "$AVAIL" -lt 10 ]; then
        warn "Audit space available: ${AVAIL}G — below the recommended threshold"
    elif [ -n "$AVAIL" ]; then
        pass "Audit space available: ${AVAIL}G"
    fi
else
    warn "Audit directory missing: $AUDIT_DIR"
fi

# ---------- 10. Core certificates ----------
echo ""
echo "=== 10. Certificates ==="

# Official path of the PrivX web server certificate: /etc/nginx/ssl/nginx.crt
for CERT_PATH in /etc/nginx/ssl/nginx.crt /etc/haproxy/certs/privx-lb.pem; do
    if [ -f "$CERT_PATH" ]; then
        EXPIRY=$(openssl x509 -enddate -noout -in "$CERT_PATH" 2>/dev/null | cut -d= -f2)
        if [ -n "$EXPIRY" ]; then
            EXPIRY_EPOCH=$(date -d "$EXPIRY" +%s 2>/dev/null || echo 0)
            NOW_EPOCH=$(date +%s)
            DAYS_LEFT=$(( (EXPIRY_EPOCH - NOW_EPOCH) / 86400 ))
            if [ "$DAYS_LEFT" -lt 30 ]; then
                fail "Certificate $CERT_PATH expires in $DAYS_LEFT days!"
            elif [ "$DAYS_LEFT" -lt 90 ]; then
                warn "Certificate $CERT_PATH expires in $DAYS_LEFT days"
            else
                pass "Certificate $CERT_PATH OK ($DAYS_LEFT days)"
            fi
        fi
    fi
done

if [ -f /etc/nginx/ssl/nginx.crt ] && [ -n "${PRIVX_FQDN:-}" ]; then
    if grep -q "DNS:${PRIVX_FQDN}" < <(openssl x509 -in /etc/nginx/ssl/nginx.crt -noout -ext subjectAltName 2>/dev/null); then
        pass "nginx.crt: SAN includes ${PRIVX_FQDN}"
    else
        fail "nginx.crt: SAN does NOT include ${PRIVX_FQDN} (HAProxy verifyhost will fail)"
    fi
    if openssl verify -CApath /etc/pki/tls/certs /etc/nginx/ssl/nginx.crt &>/dev/null; then
        pass "nginx.crt signed by a CA the system trusts"
    else
        warn "nginx.crt self-signed or CA not in the system trust store (fine in lab; in prod use scripts/60-core-tls-cert.sh)"
    fi
fi

if getent passwd privx &>/dev/null; then
    PUID="$(id -u privx)"; PGID="$(id -g privx)"
    if [ -n "${PRIVX_UID:-}" ] && { [ "$PUID" != "$PRIVX_UID" ] || [ "$PGID" != "${PRIVX_GID:-$PRIVX_UID}" ]; }; then
        fail "privx user uid=$PUID gid=$PGID differs from privx.env (PRIVX_UID=$PRIVX_UID): inconsistent permissions on the NFS audit share"
    else
        pass "privx user uid=$PUID gid=$PGID"
    fi
fi

# ---------- 11. Disk space ----------
echo ""
echo "=== 11. Disk space ==="

DISK_LINES=$(df -BG / /var /opt 2>/dev/null | tail -n +2 | sort -u)
while IFS= read -r line; do
    [ -z "$line" ] && continue
    MOUNT=$(echo "$line" | awk '{print $6}')
    AVAIL=$(echo "$line" | awk '{print $4}' | tr -d 'G')
    USE=$(echo "$line" | awk '{print $5}' | tr -d '%')
    if [ "$USE" -gt 90 ]; then
        fail "Disk $MOUNT at ${USE}% (${AVAIL}G free)"
    elif [ "$USE" -gt 80 ]; then
        warn "Disk $MOUNT at ${USE}% (${AVAIL}G free)"
    else
        pass "Disk $MOUNT at ${USE}% (${AVAIL}G free)"
    fi
done <<< "$DISK_LINES"

# ---------- Summary ----------
echo ""
echo "=========================================="
echo -e "  ${GREEN}PASS${NC}: $PASS   ${YELLOW}WARN${NC}: $WARN   ${RED}FAIL${NC}: $FAIL"
echo "=========================================="
echo ""

if [ "$FAIL" -gt 0 ]; then
    echo -e "${RED}Some checks failed. Fix them before go-live.${NC}"
    exit 1
else
    if [ "$WARN" -gt 0 ]; then
        echo -e "${YELLOW}All critical checks passed, but there are warnings to review.${NC}"
    else
        echo -e "${GREEN}All checks passed.${NC}"
    fi
    exit 0
fi
