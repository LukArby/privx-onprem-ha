#!/usr/bin/env bash
# 40-install-carrier.sh — PrivX Carrier (Web Access module, dedicated host)
#
# Prerequisite: configuration file downloaded from the PrivX UI
#   Deployment > Web Access Gateways > Carrier Config
#   (a DIFFERENT config for each Carrier; same Routing Prefix for HA)
#
# Usage: sudo scripts/40-install-carrier.sh /root/carrier-config.toml
#
# Official docs: https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components (Carrier)
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

CFG="${1:-}"
[ -n "$CFG" ] && [ -f "$CFG" ] || die "Usage: $0 <carrier-config.toml downloaded from the UI>"

require_root; load_env; start_logging; check_os
require_vars PRIVX_VERSION PRIVX_FQDN LB_IP

if is_prod; then
  rpm -q PrivX >/dev/null 2>&1 && die "[PROD] The Carrier must not be installed on a PrivX Core"
  rpm -q PrivX-Web-Proxy >/dev/null 2>&1 && die "[PROD] Carrier and Web Proxy must run on separate hosts"
fi

step "1/5 Docker CE (the Carrier's container runtime)"
baseline_packages
dnf install -y -q dnf-plugins-core >/dev/null
[ -f /etc/yum.repos.d/docker-ce.repo ] || dnf config-manager --add-repo=https://download.docker.com/linux/centos/docker-ce.repo >/dev/null
rpm -q docker-ce >/dev/null 2>&1 || dnf install -y -q docker-ce >/dev/null
systemctl enable --now docker >/dev/null
ok "docker $(docker --version | awk '{print $3}' | tr -d ,) running"

step "2/5 PrivX-Carrier package ${PRIVX_VERSION}"
setup_ssh_repo
install_pinned PrivX-Carrier

step "3/5 Configuration"
install -m 600 -o root -g root "$CFG" /opt/privx/etc/carrier-config.toml
ok "/opt/privx/etc/carrier-config.toml installed (600)"
grep -Eq "^[[:space:]]*known_lb_cookies" /opt/privx/etc/carrier-config.toml && log "known_lb_cookies present in the config (our HAProxy uses the 'route' cookie, recognized by default)"

step "4/5 Connectivity to PrivX (${PRIVX_FQDN}:443) and the Web Proxies"
timeout 5 bash -c "echo >/dev/tcp/${PRIVX_FQDN}/443" 2>/dev/null && ok "${PRIVX_FQDN}:443 reachable" || warn "${PRIVX_FQDN}:443 NOT reachable: the Carrier will not register"
for WP in "${WEB_PROXY_01_HOST:-}" "${WEB_PROXY_02_HOST:-}"; do
  [ -n "$WP" ] || continue
  for P in 18080 18443 18444; do
    timeout 3 bash -c "echo >/dev/tcp/$WP/$P" 2>/dev/null && ok "$WP:$P ok" || warn "$WP:$P not reachable (Web Proxy not installed yet, or firewall)"
  done
done

step "5/5 carrier-postinstall.sh and service"
/opt/privx/scripts/carrier-postinstall.sh || die "carrier-postinstall.sh failed (log: /var/log/privx/privx-carrier.log)"
systemctl enable --now privx-carrier >/dev/null
sleep 3
systemctl is-active --quiet privx-carrier && ok "privx-carrier running" || warn "privx-carrier not running: journalctl -u privx-carrier"
summary_box \
  "Carrier installed on $(hostname)" \
  "Check in the UI: Monitoring > Status (Carrier status)" \
  "Log: /var/log/privx/privx-carrier.log"
