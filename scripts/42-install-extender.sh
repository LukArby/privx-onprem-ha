#!/usr/bin/env bash
# 42-install-extender.sh — PrivX Extender (optional module: access to networks/targets the Cores cannot reach)
#
# Prerequisite: configuration file downloaded from the PrivX UI
#   Deployment > VPC/VPN Extenders  (one config per Extender,
#   same Routing Prefix for the Extenders of the same HA cluster)
#
# Usage: sudo scripts/42-install-extender.sh /root/extender-config.toml [--fips]
#
# Network: Extender -> LB 443/tcp and 2322/tcp (Extender v2); Extender -> SSH/RDP/web targets.
# Official docs: https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components (Extender)
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

CFG="${1:-}"; FIPS="no"
[ "${2:-}" = "--fips" ] && FIPS="yes"
[ -n "$CFG" ] && [ -f "$CFG" ] || die "Usage: $0 <extender-config.toml> [--fips]"

require_root; load_env; start_logging; check_os
require_vars PRIVX_VERSION PRIVX_FQDN

step "1/3 Package"
baseline_packages
setup_ssh_repo
if [ "$FIPS" = "yes" ]; then install_pinned PrivX-Extender-FIPS; else install_pinned PrivX-Extender; fi

step "2/3 Configuration"
install -m 600 -o root -g root "$CFG" /opt/privx/etc/extender-config.toml
ok "/opt/privx/etc/extender-config.toml installed (600)"
for P in 443 2322; do
  timeout 5 bash -c "echo >/dev/tcp/${PRIVX_FQDN}/$P" 2>/dev/null && ok "${PRIVX_FQDN}:$P reachable" || warn "${PRIVX_FQDN}:$P NOT reachable (open the port on the LB for this Extender)"
done

step "3/3 extender-postinstall.sh and service"
/opt/privx/scripts/extender-postinstall.sh || die "extender-postinstall.sh failed"
systemctl enable --now privx-extender >/dev/null
sleep 3
systemctl is-active --quiet privx-extender && ok "privx-extender running" || warn "privx-extender not running: journalctl -u privx-extender"
summary_box \
  "Extender installed on $(hostname)" \
  "Check in the UI: Monitoring > Status (Extender status)." \
  "Note PX-8191: an Extender v2 can show as 'Unregistered' even when it is registered correctly."
