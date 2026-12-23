#!/usr/bin/env bash
# 30-install-lb.sh — HAProxy in front of the PrivX Cores
#
# What it does (idempotent):
#   1. installs haproxy + SELinux tools
#   2. certificates: LB frontend (cert+chain+key in one PEM) and the Cores' CA
#      - --lb-cert/--lb-key/--lb-chain  -> builds LB_CERT_PEM
#      - --core-ca <file>               -> CA that signs the Cores' nginx certs
#      - --pin-core-certs               -> downloads the Cores' current nginx certs and
#                                          uses them as trust (CORE_TLS_TRUST_MODE=pin)
#      - no option                      -> lab: self-signed for the LB + pinning of the Cores
#   3. renders haproxy.cfg from the template with the values in privx.env
#   4. SELinux (HAProxy ports) and firewalld by source (ADMIN/USER_SUBNETS)
#   5. haproxy -c, enable, reload, health check test
#
# Usage:
#   sudo scripts/30-install-lb.sh                                  # lab
#   sudo scripts/30-install-lb.sh --lb-cert lb.crt --lb-key lb.key --lb-chain chain.pem --core-ca core-ca.pem
#
# Official docs: https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/example-haproxy-configuration
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

LB_CRT="" LB_KEY="" LB_CHAIN="" CORE_CA_SRC="" PIN="no"
while [ $# -gt 0 ]; do
  case "$1" in
    --lb-cert) LB_CRT="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --lb-key) LB_KEY="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --lb-chain) LB_CHAIN="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --core-ca) CORE_CA_SRC="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --pin-core-certs) PIN="yes"; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

require_root
load_env
start_logging
check_os
require_vars PRIVX_VERSION PRIVX_FQDN LB_HOST CORE_01_HOST CORE_02_HOST CORE_01_IP CORE_02_IP LB_CERT_PEM CORE_CA_PEM
CORE_TLS_TRUST_MODE="${CORE_TLS_TRUST_MODE:-ca}"

CERT_DIR="$(dirname "$LB_CERT_PEM")"
TEMPLATE="$REPO_DIR/load-balancer/haproxy-production.cfg.template"
[ -f "$TEMPLATE" ] || die "Template not found: $TEMPLATE"

step "1/6 Packages"
baseline_packages
dnf install -y -q haproxy policycoreutils-python-utils >/dev/null
ok "haproxy $(haproxy -v 2>/dev/null | head -1 | awk '{print $3}')"
mkdir -p "$CERT_DIR"
chmod 700 "$CERT_DIR"
# HAProxy logging: with a chroot in /var/lib/haproxy the /dev/log socket must exist
# inside the chroot (official SSH.COM / RHEL recipe). Output: /var/log/haproxy.log
cat > /etc/rsyslog.d/99-haproxy.conf <<'RSYS'
$AddUnixListenSocket /var/lib/haproxy/dev/log
:programname, startswith, "haproxy" {
  /var/log/haproxy.log
  stop
}
RSYS
mkdir -p /var/lib/haproxy/dev
systemctl restart rsyslog 2>/dev/null || true

step "2/6 LB frontend certificate -> $LB_CERT_PEM"
if [ -n "$LB_CRT" ] && [ -n "$LB_KEY" ]; then
  [ -f "$LB_CRT" ] && [ -f "$LB_KEY" ] || die "LB cert/key not found"
  { cat "$LB_CRT"; [ -n "$LB_CHAIN" ] && cat "$LB_CHAIN"; cat "$LB_KEY"; } > "$LB_CERT_PEM"
  ok "PEM built from cert + chain + key"
elif [ -f "$LB_CERT_PEM" ]; then
  ok "PEM already present, left untouched"
else
  prod_block "No LB certificate provided: generating a self-signed one for ${PRIVX_FQDN}"
  TMPK="$(mktemp)"; TMPC="$(mktemp)"
  openssl req -x509 -nodes -days 825 -newkey rsa:3072 -keyout "$TMPK" -out "$TMPC" \
    -subj "/CN=${PRIVX_FQDN}" -addext "subjectAltName=DNS:${PRIVX_FQDN},DNS:${LB_HOST}" >/dev/null 2>&1
  cat "$TMPC" "$TMPK" > "$LB_CERT_PEM"; rm -f "$TMPK" "$TMPC"
  ok "self-signed certificate generated (825 days)"
fi
chmod 600 "$LB_CERT_PEM"; chown root:root "$LB_CERT_PEM"
openssl x509 -in "$LB_CERT_PEM" -noout -subject -enddate | sed 's/^/    /'

step "3/6 Trust for the Cores -> $CORE_CA_PEM (mode: ${CORE_TLS_TRUST_MODE})"
pin_core_certs() {
  : > "$CORE_CA_PEM.tmp"
  for H in "$CORE_01_HOST" "$CORE_02_HOST"; do
    log "downloading the nginx certificate of $H"
    if ! openssl s_client -connect "$H:443" -servername "$PRIVX_FQDN" </dev/null 2>/dev/null \
         | openssl x509 -outform PEM >> "$CORE_CA_PEM.tmp"; then
      rm -f "$CORE_CA_PEM.tmp"; die "Cannot read the certificate of $H:443 (Core not installed yet, or firewall)"
    fi
  done
  mv "$CORE_CA_PEM.tmp" "$CORE_CA_PEM"; chmod 644 "$CORE_CA_PEM"
  ok "pinning: $CORE_CA_PEM holds the Cores' current certs (redo it if they change!)"
}

if [ -n "$CORE_CA_SRC" ]; then
  [ -f "$CORE_CA_SRC" ] || die "Core CA not found: $CORE_CA_SRC"
  install -m 644 "$CORE_CA_SRC" "$CORE_CA_PEM"
  ok "Core CA installed"
elif [ "$PIN" = "yes" ] || [ "${CORE_TLS_TRUST_MODE}" = "pin" ]; then
  pin_core_certs
elif [ -f "$CORE_CA_PEM" ]; then
  ok "Core CA already present, left untouched"
else
  prod_block "CORE_CA_PEM missing and no --core-ca: pinning the Cores' self-signed certs"
  pin_core_certs
fi
# The Cores' certs must have SAN = PRIVX_FQDN (postinstall.sh sets it)
for H in "$CORE_01_HOST" "$CORE_02_HOST"; do
  if grep -q "DNS:${PRIVX_FQDN}" < <(openssl s_client -connect "$H:443" -servername "$PRIVX_FQDN" </dev/null 2>/dev/null | openssl x509 -noout -ext subjectAltName 2>/dev/null); then
    ok "$H: SAN includes ${PRIVX_FQDN}"
  else
    warn "$H: the nginx certificate does NOT have DNS:${PRIVX_FQDN} in its SAN -> verifyhost will fail. Check PRIVX_DNS_NAMES / scripts/60-core-tls-cert.sh"
  fi
done

step "4/6 Render haproxy.cfg"
[ -f /etc/haproxy/haproxy.cfg ] && cp -a /etc/haproxy/haproxy.cfg "/etc/haproxy/haproxy.cfg.bak.$(date +%Y%m%d-%H%M%S)"
sed -e "s|__PRIVX_VERSION__|${PRIVX_VERSION}|g" \
    -e "s|__PRIVX_FQDN__|${PRIVX_FQDN}|g" \
    -e "s|__CORE_01_HOST__|${CORE_01_HOST}|g" \
    -e "s|__CORE_02_HOST__|${CORE_02_HOST}|g" \
    -e "s|__LB_CERT_PEM__|${LB_CERT_PEM}|g" \
    -e "s|__CORE_CA_PEM__|${CORE_CA_PEM}|g" \
    "$TEMPLATE" > /etc/haproxy/haproxy.cfg
if grep -Eq '__[A-Z0-9_]+__' < <(grep -v '^[[:space:]]*#' /etc/haproxy/haproxy.cfg); then
  die "Unreplaced placeholders in haproxy.cfg"
fi
haproxy -c -f /etc/haproxy/haproxy.cfg >/dev/null || die "haproxy.cfg is not valid"
ok "/etc/haproxy/haproxy.cfg is valid"

step "5/6 SELinux and firewall"
if command -v getenforce >/dev/null && [ "$(getenforce)" != "Disabled" ]; then
  for P in 1080 2222 2322 3389 8443 20080; do
    semanage port -a -t http_port_t -p tcp "$P" 2>/dev/null || semanage port -m -t http_port_t -p tcp "$P" 2>/dev/null || true
  done
  setsebool -P haproxy_connect_any 1 2>/dev/null || true
  ok "SELinux: HAProxy ports labelled http_port_t"
fi
fw_remove_service http https cockpit 2>/dev/null || true
for NET in ${ADMIN_SUBNETS:-} ${USER_SUBNETS:-}; do
  fw_allow_from "$NET" 443
  for P in ${LB_EXTRA_PORTS:-}; do
    case "$P" in 80|1080|2222|3389|8443) fw_allow_from "$NET" "$P" ;; esac
  done
done
for NET in ${ADMIN_SUBNETS:-}; do
  for P in ${LB_EXTRA_PORTS:-}; do [ "$P" = "20080" ] && fw_allow_from "$NET" 20080; done
done
for IP in "${EXTENDER_01_IP:-}" "${EXTENDER_02_IP:-}"; do
  [ -n "$IP" ] && { fw_allow_from "$IP" 443; fw_allow_from "$IP" 2322; }
done
for IP in "${CARRIER_01_IP:-}" "${CARRIER_02_IP:-}" "${WEB_PROXY_01_IP:-}" "${WEB_PROXY_02_IP:-}"; do
  [ -n "$IP" ] && fw_allow_from "$IP" 443
done
fw_reload
log "Active rules:"; firewall-cmd --list-rich-rules | sed 's/^/    /'

step "6/6 Start and test"
systemctl enable --now haproxy >/dev/null
systemctl reload haproxy
sleep 3
if curl -fsk -o /dev/null "https://127.0.0.1/monitor-service/api/v1/instance/status" -H "Host: ${PRIVX_FQDN}"; then
  ok "health check through the LB OK"
else
  warn "health check through the LB failed: 'echo show stat | socat /var/lib/haproxy/stats -' and journalctl -u haproxy"
fi
summary_box \
  "HAProxy ready. Test from outside:" \
  "  curl -sk https://${PRIVX_FQDN}/monitor-service/api/v1/instance/status" \
  "  UI: https://${PRIVX_FQDN}/" \
  "Next steps: license (Settings > License), then scripts/smoke-test.sh" \
  "Produzione: secondo LB + VIP (keepalived) — load-balancer/setup-load-balancer.md"
