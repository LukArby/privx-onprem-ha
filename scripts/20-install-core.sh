#!/usr/bin/env bash
# 20-install-core.sh — PrivX Core (application server) in HA, NON-interactive install
#
# Modes:
#   --primary                 first node: installs PrivX ${PRIVX_VERSION}, runs postinstall.sh
#                             with the official environment variables (no wizard), creates the
#                             backup to use for the other nodes.
#   --secondary <backup.tgz>  additional nodes: installs the same package with SKIP_POSTINSTALL=1,
#                             restore.sh from the primary's backup, then postinstall.sh
#                             (official HA "physical servers" procedure).
#   --export-backup           backup.sh + tar only, to add nodes later.
#
# Node prerequisites:
#   - scripts/00-prepare-node.sh has been run
#   - /root/privx-db-trust-anchor.pem copied from the DB node (or pass --db-ca <file>)
#   - if AUDIT_NFS_EXPORT is set: the NFS export is reachable
#
# Official references:
#   https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components
#   https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/privx-high-availability-deployment
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

MODE="" BACKUP_TGZ="" DB_CA_SRC="/root/privx-db-trust-anchor.pem"
while [ $# -gt 0 ]; do
  case "$1" in
    --primary) MODE="primary"; shift ;;
    --secondary) MODE="secondary"; BACKUP_TGZ="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --export-backup) MODE="export"; shift ;;
    --db-ca) DB_CA_SRC="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done
[ -n "$MODE" ] || die "Specify --primary, --secondary <backup.tgz> or --export-backup"

require_root
load_env
start_logging
check_os
require_vars PRIVX_VERSION PRIVX_FQDN DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD DB_SSLMODE DB_TRUST_ANCHOR \
             PRIVX_SUPERUSER PRIVX_SUPERUSER_PASSWORD PRIVX_SUPERUSER_EMAIL PRIVX_NUM_TRUSTED_LB PRIVX_NTP_SERVER LB_IP

AUDIT_DIR="/var/privx/audit"
BACKUP_ROOT="/var/backups/privx"

# ---------------------------------------------------------------------------
export_backup() {
  step "PrivX configuration backup (backup.sh)"
  local out dir
  out="$(/opt/privx/scripts/backup.sh 2>&1 | tee /dev/stderr)" || die "backup.sh failed"
  dir="$(printf '%s\n' "$out" | sed -n 's|.*Backup done, see \(/var/backups/privx/[^/]*\)/backup.log.*|\1|p' | tail -1)"
  [ -n "$dir" ] && [ -d "$dir" ] || dir="$(ls -1dt "$BACKUP_ROOT"/*/ 2>/dev/null | head -1 | sed 's:/$::')"
  [ -d "$dir" ] || die "Backup directory not found in $BACKUP_ROOT"
  local tgz="${dir}.tar.gz"
  tar -C "$BACKUP_ROOT" -czf "$tgz" "$(basename "$dir")"
  chmod 600 "$tgz"
  ok "Backup: $tgz"
  warn "NOTE (PX-8190): backup.sh does NOT include the nginx configuration or the database. Save /etc/krb5.* separately."
  summary_box \
    "Backup ready: $tgz" \
    "Copy it to the secondary node, then:" \
    "  scp $tgz root@${CORE_02_HOST}:/root/" \
    "  ssh root@${CORE_02_HOST} 'sudo scripts/20-install-core.sh --secondary /root/$(basename "$tgz")'" \
    "Also keep an off-node copy (production/BACKUP-RESTORE-DR.md)."
}

if [ "$MODE" = "export" ]; then
  [ -x /opt/privx/scripts/backup.sh ] || die "PrivX is not installed on this node"
  export_backup
  exit 0
fi

# ---------------------------------------------------------------------------
step "1/9 Package prerequisites and repositories"
baseline_packages
setup_epel
setup_ssh_repo
# psql client from the same major as the DB server (official v46 steps: "dnf module enable postgresql:16")
if ! rpm -q postgresql >/dev/null 2>&1; then
  dnf -y -q module enable "postgresql:${PG_MAJOR:-16}" >/dev/null 2>&1 \
    || warn "postgresql:${PG_MAJOR:-16} module not available: installing the default psql client"
fi
dnf install -y -q postgresql nfs-utils >/dev/null   # psql client for the tests + NFS
ok "psql and nfs-utils present"

step "2/9 privx user with the same UID/GID on every node"
if [ -n "${PRIVX_UID:-}" ] && [ -n "${PRIVX_GID:-}" ]; then
  getent group privx >/dev/null || groupadd -r -g "$PRIVX_GID" privx
  getent passwd privx >/dev/null || useradd -r -u "$PRIVX_UID" -g privx -d /opt/privx -s /sbin/nologin privx
  ok "privx user uid=$(id -u privx) gid=$(id -g privx)"
else
  warn "PRIVX_UID/PRIVX_GID not set: the RPM picks the UID. With audit on NFS make sure it is the same on every Core (id privx)."
fi

step "3/9 Database trust anchor"
[ -f "$DB_CA_SRC" ] || die "DB trust anchor not found: $DB_CA_SRC (copy it from the DB node: /root/privx-db-trust-anchor.pem)"
mkdir -p /opt/privx/etc
install -m 644 -o root -g root "$DB_CA_SRC" "$DB_TRUST_ANCHOR"
install -m 644 -o root -g root "$DB_CA_SRC" /etc/pki/ca-trust/source/anchors/privx-postgresql-ca.pem
update-ca-trust
ok "trust anchor in $DB_TRUST_ANCHOR and in the system CA store"

step "4/9 DB connection test (${DB_SSLMODE})"
if is_prod && [ "$DB_SSLMODE" != "verify-full" ]; then
  die "[PROD] DB_SSLMODE must be verify-full (current: $DB_SSLMODE)"
fi
PG_SSL="$(PGPASSWORD="$DB_PASSWORD" psql "host=${DB_HOST} port=${DB_PORT} dbname=${DB_NAME} user=${DB_USER} sslmode=${DB_SSLMODE} sslrootcert=${DB_TRUST_ANCHOR}" -qAt -c "SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid();" 2>&1)" \
  || die "DB connection failed: $PG_SSL"
[ "$PG_SSL" = "t" ] || die "The DB connection does not use TLS"
ok "DB ${DB_HOST}:${DB_PORT}/${DB_NAME} reachable over TLS as ${DB_USER}"

step "5/9 Audit storage ${AUDIT_DIR}"
mkdir -p "$AUDIT_DIR"
if [ -n "${AUDIT_NFS_EXPORT:-}" ]; then
  if ! grep -qs " ${AUDIT_DIR} " /etc/fstab; then
    echo "${AUDIT_NFS_EXPORT} ${AUDIT_DIR} nfs ${AUDIT_NFS_OPTIONS:-rw,hard,noatime,_netdev} 0 0" >> /etc/fstab
  fi
  systemctl daemon-reload
  mountpoint -q "$AUDIT_DIR" || mount "$AUDIT_DIR" || die "NFS mount of ${AUDIT_NFS_EXPORT} failed"
  ok "NFS mounted on $AUDIT_DIR"
else
  prod_block "AUDIT_NFS_EXPORT is empty: audit trail on local disk, NOT shared between the Cores"
fi

step "6/9 Install PrivX ${PRIVX_VERSION} (postinstall deferred)"
install_pinned PrivX SKIP_POSTINSTALL=1
chown privx:privx "$AUDIT_DIR" 2>/dev/null || true
[ -f /opt/privx/scripts/postinstall_env ] && log "Variables supported by postinstall: /opt/privx/scripts/postinstall_env"

# Env file for the non-interactive postinstall (official SSH.COM variables)
PI_ENV="$(mktemp /var/tmp/privx-postinstall.XXXXXX)"
chmod 600 "$PI_ENV"
trap 'rm -f "$PI_ENV"' EXIT      # never leave passwords in /var/tmp, not even on error
cat > "$PI_ENV" <<ENV
export PRIVX_DNS_NAMES="${PRIVX_FQDN}"
export PRIVX_NUM_TRUSTED_LB="${PRIVX_NUM_TRUSTED_LB}"
export PRIVX_IP_ADDRESSES=" "
export PRIVX_SUPERUSER="${PRIVX_SUPERUSER}"
export PRIVX_SUPERUSER_PASSWORD="${PRIVX_SUPERUSER_PASSWORD}"
export PRIVX_SUPERUSER_EMAIL="${PRIVX_SUPERUSER_EMAIL}"
export PRIVX_USE_EXTERNAL_DATABASE=1
export PRIVX_DATABASE_NAME="${DB_NAME}"
export PRIVX_DATABASE_USERNAME="${DB_USER}"
export PRIVX_DATABASE_PASSWORD="${DB_PASSWORD}"
export PRIVX_POSTGRES_ADDRESS="${DB_HOST}"
export PRIVX_POSTGRES_PORT="${DB_PORT}"
export DB_EXTERNAL_CREATE_PSQL_USER=false
export DB_EXTERNAL_CREATE_PSQL_DATABASE=false
export PRIVX_DATABASE_SSLMODE="${DB_SSLMODE}"
export PRIVX_DATABASE_ADDITIONAL_PARAMS="sslrootcert=${DB_TRUST_ANCHOR}"
export PRIVX_NOTIFICATION_BACKEND=db
export PRIVX_KEYVAULT_PKCS11_ENABLE=0
export PRIVX_NTP_SERVER="${PRIVX_NTP_SERVER}"
ENV

run_postinstall() {
  log "Running /opt/privx/scripts/postinstall.sh (non-interactive)"
  # shellcheck disable=SC1090
  ( set -a; source "$PI_ENV"; set +a; /opt/privx/scripts/postinstall.sh ) \
    || die "postinstall.sh failed: see /var/log/privx-install.log and $LOG_FILE"
}

case "$MODE" in
  primary)
    step "7/9 postinstall.sh (primary node)"
    if [ -d /opt/privx/keyvault ]; then
      ok "keyvault already present: postinstall already ran, skipping"
    else
      run_postinstall
    fi
    ;;
  secondary)
    step "7/9 restore.sh from the primary + postinstall.sh"
    [ -n "$BACKUP_TGZ" ] && [ -f "$BACKUP_TGZ" ] || die "Backup not found: $BACKUP_TGZ"
    if [ -d /opt/privx/keyvault ]; then
      ok "keyvault already present: node already configured, skipping restore"
    else
      mkdir -p "$BACKUP_ROOT"
      tar -C "$BACKUP_ROOT" -xzf "$BACKUP_TGZ"
      BDIR="$(tar -tzf "$BACKUP_TGZ" | awk -F/ 'NR==1{print $1}')"
      [ -d "$BACKUP_ROOT/$BDIR" ] || die "Extracted directory not found"
      /opt/privx/scripts/restore.sh "$BACKUP_ROOT/$BDIR" || die "restore.sh failed"
      ok "restore.sh completed from $BDIR"
      run_postinstall
    fi
    ;;
esac
rm -f "$PI_ENV"
systemctl enable --now privx >/dev/null 2>&1 || true
chown -R privx:privx "$AUDIT_DIR" 2>/dev/null || true

step "8/9 Core firewall"
fw_remove_service http https cockpit 2>/dev/null || true
for PORT in 80 443 1080 2222 2322 3389 8443 20080; do
  fw_allow_from "$LB_IP" "$PORT"
  [ -n "${LB2_IP:-}" ] && fw_allow_from "$LB2_IP" "$PORT"
done
if ! is_prod; then
  # in lab we also allow direct access from the admin subnets for debugging
  for NET in ${ADMIN_SUBNETS:-}; do fw_allow_from "$NET" 443; fw_allow_from "$NET" 80; done
  warn "[LAB] 80/443 also open from ADMIN_SUBNETS for debugging; in prod from the LB only"
fi
fw_reload

step "9/9 Service checks"
if wait_http_200 "https://localhost/status.html" 180; then
  ok "nginx answers on https://localhost/status.html"
else
  warn "status.html is not answering yet: check 'systemctl status privx nginx'"
fi
if wait_http_200 "https://localhost/monitor-service/api/v1/instance/status" 240; then
  ok "monitor-service OK"
else
  warn "monitor-service is not answering: journalctl -u privx-monitor-service"
fi
FAILED="$(systemctl list-units --type=service --state=failed --no-legend 2>/dev/null | grep -i privx || true)"
if [ -z "$FAILED" ]; then ok "no privx service in failed state"; else warn "Failed services:"; printf '%s\n' "$FAILED"; fi
rpm -qa | grep -i '^PrivX' | sort

if [ "$MODE" = "primary" ]; then
  export_backup
  summary_box \
    "Primary Core ready: $(hostname)" \
    "UI (once the LB is up): https://${PRIVX_FQDN}/   user: ${PRIVX_SUPERUSER}" \
    "Superuser password: in privx.env (PRIVX_SUPERUSER_PASSWORD), not printed" \
    "Next steps: 1) Core 02 --secondary  2) LB  3) license in Settings > License" \
    "CA-signed nginx certificate for HAProxy verify required: scripts/60-core-tls-cert.sh"
else
  summary_box \
    "Secondary Core ready: $(hostname)" \
    "Check in the UI: Monitoring > Status (both Cores online)" \
    "PX-8190: the nginx config is NOT restored from the backup: if you installed a" \
    "CA-signed certificate on the primary, run scripts/60-core-tls-cert.sh here too."
fi
