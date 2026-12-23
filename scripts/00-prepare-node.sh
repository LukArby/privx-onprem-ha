#!/usr/bin/env bash
# 00-prepare-node.sh — common baseline for ANY node (DB, Core, LB, Carrier, Web Proxy, Extender)
#
# What it does:
#   - checks OS (RHEL/Rocky 9), root, privx.env
#   - dnf update, chrony + firewalld active
#   - hostname (if passed with --hostname) and /etc/hosts from the IP plan in privx.env
#   - copies privx.env to /etc/privx-deploy/privx.env (chmod 600)
#
# Usage:
#   sudo scripts/00-prepare-node.sh --hostname privx-core-01
#   sudo scripts/00-prepare-node.sh            # leaves the hostname alone
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

WANTED_HOSTNAME=""
SKIP_UPDATE="no"
while [ $# -gt 0 ]; do
  case "$1" in
    --hostname) WANTED_HOSTNAME="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --skip-update) SKIP_UPDATE="yes"; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

require_root
load_env
start_logging
check_os
require_vars PRIVX_FQDN LB_IP CORE_01_HOST CORE_01_IP CORE_02_HOST CORE_02_IP DB_HOST DB_IP

step "1/5 System update"
if [ "$SKIP_UPDATE" = "no" ]; then
  dnf update -y -q >/dev/null && ok "dnf update done"
else
  warn "dnf update skipped (--skip-update)"
fi

step "2/5 Base packages, NTP, firewall"
baseline_packages
if ! grep -q yes < <(timedatectl show --property=NTPSynchronized --value 2>/dev/null); then
  warn "NTP not synchronized yet: waiting 10s"
  sleep 10
fi

step "3/5 Hostname and /etc/hosts"
set_hostname_if_needed "$WANTED_HOSTNAME"
write_etc_hosts

step "4/5 Copy privx.env to $DEPLOY_DIR"
mkdir -p "$DEPLOY_DIR"
if [ "$(readlink -f "$PRIVX_ENV_FILE")" != "$DEPLOY_DIR/privx.env" ]; then
  install -m 600 -o root -g root "$PRIVX_ENV_FILE" "$DEPLOY_DIR/privx.env"
fi
chmod 600 "$DEPLOY_DIR/privx.env"
ok "$DEPLOY_DIR/privx.env ready (600 root)"

step "5/5 Summary"
summary_box \
  "Node ready: $(hostname)  profile=$PRIVX_PROFILE  version=$PRIVX_VERSION" \
  "Next step, depending on the node's role:" \
  "  DB        -> sudo scripts/10-install-db.sh" \
  "  Core 01   -> sudo scripts/20-install-core.sh --primary" \
  "  Core 02   -> sudo scripts/20-install-core.sh --secondary <backup.tgz>" \
  "  LB        -> sudo scripts/30-install-lb.sh" \
  "  Carrier   -> sudo scripts/40-install-carrier.sh <carrier-config.toml>" \
  "  Web Proxy -> sudo scripts/41-install-web-proxy.sh <web-proxy-config.toml>" \
  "  Extender  -> sudo scripts/42-install-extender.sh <extender-config.toml>"
