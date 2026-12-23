#!/usr/bin/env bash
# 41-install-web-proxy.sh — PrivX Web Proxy (Web Access module, dedicated host)
#
# Prerequisite: configuration file downloaded from the PrivX UI
#   Deployment > Web Access Gateways > Proxy Config
#   (a DIFFERENT config for each Web Proxy, same pair as its Carrier)
#
# Usage: sudo scripts/41-install-web-proxy.sh /root/web-proxy-config.toml
#
# Firewall: 18080/18443/18444 open ONLY from the Carriers' IPs (CARRIER_0x_IP).
# Official docs: https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components (Web Proxy)
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

CFG="${1:-}"
[ -n "$CFG" ] && [ -f "$CFG" ] || die "Usage: $0 <web-proxy-config.toml downloaded from the UI>"

require_root; load_env; start_logging; check_os
require_vars PRIVX_VERSION PRIVX_FQDN CARRIER_01_IP

if is_prod; then
  rpm -q PrivX >/dev/null 2>&1 && die "[PROD] The Web Proxy must not be installed on a PrivX Core"
  rpm -q PrivX-Carrier >/dev/null 2>&1 && die "[PROD] Carrier and Web Proxy must run on separate hosts"
fi

step "1/4 Packages"
baseline_packages
setup_epel
setup_ssh_repo
install_pinned PrivX-Web-Proxy

step "2/4 Configuration"
install -m 600 -o root -g root "$CFG" /opt/privx/etc/web-proxy-config.toml
ok "/opt/privx/etc/web-proxy-config.toml installed (600)"

step "3/4 Firewall: 18080/18443/18444 from the Carriers only"
for SRC in "${CARRIER_01_IP:-}" "${CARRIER_02_IP:-}"; do
  [ -n "$SRC" ] || continue
  for P in 18080 18443 18444; do fw_allow_from "$SRC" "$P"; done
done
fw_reload
timeout 5 bash -c "echo >/dev/tcp/${PRIVX_FQDN}/443" 2>/dev/null && ok "${PRIVX_FQDN}:443 reachable" || warn "${PRIVX_FQDN}:443 NOT reachable"

step "4/4 web-proxy-postinstall.sh and service"
/opt/privx/scripts/web-proxy-postinstall.sh || die "web-proxy-postinstall.sh failed (log: /var/log/privx/privx-web-proxy.log)"
systemctl enable --now privx-web-proxy >/dev/null
sleep 3
systemctl is-active --quiet privx-web-proxy && ok "privx-web-proxy running" || warn "privx-web-proxy not running: journalctl -u privx-web-proxy"
summary_box \
  "Web Proxy installed on $(hostname)" \
  "Check in the UI: Monitoring > Status (Web Proxy status)" \
  "Negative test from a user subnet: nc -vz $(hostname) 18080  -> must FAIL"
