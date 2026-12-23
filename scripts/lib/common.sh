#!/usr/bin/env bash
# Shared library for the PrivX on-prem HA install scripts.
# Do not run directly: it is sourced by the scripts in scripts/.
#
# Main functions:
#   load_env            loads privx.env (PRIVX_ENV, ./privx.env, /etc/privx-deploy/privx.env)
#   require_root        exits unless root
#   require_vars A B    exits if the variables are empty
#   check_os            checks for RHEL/Rocky/Alma 9
#   setup_ssh_repo      imports the GPG key and the SSH.COM repo (rhel9)
#   install_pinned PKG  installs PKG at exactly PRIVX_VERSION
#   fw_allow_from SRC PORT   firewalld rich rule source->port
#   write_etc_hosts     adds the privx.env entries to /etc/hosts (idempotent)
#   is_prod             true if PRIVX_PROFILE=prod

set -euo pipefail

# ---------- output ----------
if [ -t 1 ]; then
  C_RED=$'\033[0;31m'; C_GRN=$'\033[0;32m'; C_YLW=$'\033[0;33m'; C_BLU=$'\033[0;34m'; C_NC=$'\033[0m'
else
  C_RED=''; C_GRN=''; C_YLW=''; C_BLU=''; C_NC=''
fi

log()  { printf '%s[*]%s %s\n' "$C_BLU" "$C_NC" "$*"; }
ok()   { printf '%s[OK]%s %s\n' "$C_GRN" "$C_NC" "$*"; }
warn() { printf '%s[!!]%s %s\n' "$C_YLW" "$C_NC" "$*" >&2; }
die()  { printf '%s[XX]%s %s\n' "$C_RED" "$C_NC" "$*" >&2; exit 1; }
step() { printf '\n%s== %s ==%s\n' "$C_BLU" "$*" "$C_NC"; }

# ---------- paths ----------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DEPLOY_DIR="/etc/privx-deploy"
LOG_DIR="/var/log/privx-deploy"

# ---------- prerequisites ----------
require_root() {
  [ "$(id -u)" -eq 0 ] || die "Run as root (sudo)."
}

require_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "Required command not found: $c"
  done
}

# arg_value OPT VALUE: prints VALUE or exits if it is missing (for parsing "--opt value")
arg_value() {
  [ -n "${2:-}" ] || die "Option $1 requires a value"
  printf '%s' "$2"
}

require_vars() {
  local v missing=0
  for v in "$@"; do
    if [ -z "${!v:-}" ]; then
      warn "Required variable is empty in privx.env: $v"
      missing=1
    fi
  done
  [ "$missing" -eq 0 ] || die "Fill in the missing variables in privx.env and run again."
}

# ---------- env ----------
load_env() {
  local candidates=("${PRIVX_ENV:-}" "$PWD/privx.env" "$REPO_DIR/privx.env" "$DEPLOY_DIR/privx.env")
  local f
  for f in "${candidates[@]}"; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    set -a
    # shellcheck disable=SC1090
    source "$f"
    set +a
    PRIVX_ENV_FILE="$f"
    export PRIVX_ENV_FILE
    log "privx.env loaded from: $f"
    local perm
    perm=$(stat -c '%a' "$f" 2>/dev/null || echo "")
    if [ -n "$perm" ] && [ "$perm" != "600" ] && [ "$perm" != "400" ]; then
      warn "privx.env has mode $perm: chmod 600 is recommended (it holds passwords)."
    fi
    return 0
  done
  die "privx.env not found. Copy privx.env.example to privx.env, fill it in and put it in $DEPLOY_DIR/ (or export PRIVX_ENV=/path/privx.env)."
}

is_prod() { [ "${PRIVX_PROFILE:-lab}" = "prod" ]; }

prod_block() {
  # prod_block "message": exits in prod, warns and continues in lab.
  if is_prod; then
    die "[PROD] $*"
  else
    warn "[LAB] $* (allowed in lab only)"
  fi
}

# ---------- file logging ----------
start_logging() {
  mkdir -p "$LOG_DIR"
  local name
  name="$(basename "${BASH_SOURCE[1]}" .sh)"
  LOG_FILE="$LOG_DIR/${name}-$(date +%Y%m%d-%H%M%S).log"
  export LOG_FILE
  exec > >(tee -a "$LOG_FILE") 2>&1
  log "Log: $LOG_FILE"
}

# ---------- OS ----------
check_os() {
  [ -f /etc/os-release ] || die "Cannot read /etc/os-release"
  # shellcheck disable=SC1091
  . /etc/os-release
  case "${ID:-}" in
    rhel|rocky|almalinux) ;;
    *) die "OS not supported by this guide: ${PRETTY_NAME:-?}. Use RHEL/Rocky 9.2+ (Alma 9 is allowed for the Extender only)." ;;
  esac
  case "${VERSION_ID:-}" in
    9*) ok "OS: ${PRETTY_NAME}" ;;
    8*) warn "OS ${PRETTY_NAME}: PrivX supports RHEL/Rocky 8.x but this guide is tested on 9.x" ;;
    *) die "Unsupported OS version: ${VERSION_ID:-?}" ;;
  esac
  [ "$(uname -m)" = "x86_64" ] || die "Unsupported architecture: $(uname -m) (x86_64 required)"
}

# ---------- node baseline ----------
baseline_packages() {
  log "Base packages (chrony, firewalld, utilities)"
  dnf install -y -q chrony firewalld curl openssl bind-utils nc policycoreutils-python-utils >/dev/null
  systemctl enable --now chronyd firewalld >/dev/null
  ok "chronyd and firewalld are active"
}

write_etc_hosts() {
  [ "${PRIVX_WRITE_ETC_HOSTS:-yes}" = "yes" ] || { log "PRIVX_WRITE_ETC_HOSTS=no: /etc/hosts left unchanged"; return 0; }
  local marker_start="# BEGIN privx-deploy" marker_end="# END privx-deploy"
  local tmp
  tmp="$(mktemp)"
  # remove the previous block
  sed "/^${marker_start}$/,/^${marker_end}$/d" /etc/hosts > "$tmp"
  {
    echo "$marker_start"
    _hosts_line "$DB_IP" "$DB_HOST"
    _hosts_line "$CORE_01_IP" "$CORE_01_HOST"
    _hosts_line "$CORE_02_IP" "$CORE_02_HOST"
    _hosts_line "${LB_VIP:-$LB_IP}" "$LB_HOST $PRIVX_FQDN"
    [ -n "${LB2_IP:-}" ] && _hosts_line "$LB2_IP" "$LB2_HOST"
    [ -n "${CARRIER_01_IP:-}" ] && _hosts_line "$CARRIER_01_IP" "$CARRIER_01_HOST"
    [ -n "${CARRIER_02_IP:-}" ] && _hosts_line "$CARRIER_02_IP" "$CARRIER_02_HOST"
    [ -n "${WEB_PROXY_01_IP:-}" ] && _hosts_line "$WEB_PROXY_01_IP" "$WEB_PROXY_01_HOST"
    [ -n "${WEB_PROXY_02_IP:-}" ] && _hosts_line "$WEB_PROXY_02_IP" "$WEB_PROXY_02_HOST"
    [ -n "${EXTENDER_01_IP:-}" ] && _hosts_line "$EXTENDER_01_IP" "$EXTENDER_01_HOST"
    [ -n "${EXTENDER_02_IP:-}" ] && _hosts_line "$EXTENDER_02_IP" "$EXTENDER_02_HOST"
    echo "$marker_end"
  } >> "$tmp"
  cat "$tmp" > /etc/hosts
  rm -f "$tmp"
  ok "/etc/hosts updated (privx-deploy block)"
}

_hosts_line() {
  local ip="$1" names="$2"
  [ -n "$ip" ] && [ -n "$names" ] && printf '%s %s\n' "$ip" "$names"
  return 0
}

set_hostname_if_needed() {
  local wanted="$1"
  [ -n "$wanted" ] || return 0
  if [ "$(hostnamectl --static 2>/dev/null || hostname)" != "$wanted" ]; then
    hostnamectl set-hostname "$wanted"
    ok "hostname set to $wanted"
  fi
}

# ---------- repo SSH.COM ----------
setup_ssh_repo() {
  log "SSH.COM repository (rhel9)"
  rpm --import https://product-repository.ssh.com/info.fi-ssh.com-pubkey.asc
  if [ ! -f /etc/yum.repos.d/ssh-products.repo ]; then
    curl -fsSL https://product-repository.ssh.com/rhel9/ssh-products.repo -o /etc/yum.repos.d/ssh-products.repo
  fi
  dnf -q makecache >/dev/null || true
  ok "ssh-products repo present"
}

setup_epel() {
  rpm -q epel-release >/dev/null 2>&1 || dnf install -y -q https://dl.fedoraproject.org/pub/epel/epel-release-latest-9.noarch.rpm >/dev/null
  ok "EPEL present"
}

# install_pinned PKG [ENV...]: installs PKG at exactly PRIVX_VERSION.
# Does nothing if the package is already installed at the right version.
install_pinned() {
  local pkg="$1"; shift || true
  local installed=""
  if rpm -q "$pkg" >/dev/null 2>&1; then
    installed="$(rpm -q --qf '%{VERSION}' "$pkg")"
  fi
  if [ -n "$installed" ]; then
    if [[ "$installed" == "${PRIVX_VERSION}"* ]]; then
      ok "$pkg already installed ($installed)"
      return 0
    fi
    die "$pkg is installed at version $installed, which differs from PRIVX_VERSION=$PRIVX_VERSION. Upgrades are out of scope for this script: see production/VERSION-PINNING.md"
  fi
  local nevra
  nevra="$(dnf -q --showduplicates list "$pkg" 2>/dev/null | awk -v p="$pkg" -v v="$PRIVX_VERSION" '$1 ~ "^"p"\\." && $2 ~ "^"v {print $2}' | sort -V | tail -1)"
  [ -n "$nevra" ] || die "No $PRIVX_VERSION version of $pkg in the repo. Check: dnf --showduplicates list $pkg"
  log "Installing $pkg-$nevra"
  # shellcheck disable=SC2068
  env $@ dnf install -y "$pkg-$nevra"
  ok "$pkg-$nevra installed"
}

# ---------- firewall ----------
fw_allow_from() {
  # fw_allow_from SRC PORT[/proto]
  local src="$1" port="$2" proto="tcp"
  [[ "$port" == */* ]] && { proto="${port#*/}"; port="${port%/*}"; }
  [[ "$src" == */* ]] || src="${src}/32"
  firewall-cmd -q --permanent --add-rich-rule="rule family='ipv4' source address='${src}' port protocol='${proto}' port='${port}' accept"
}

fw_reload() { firewall-cmd -q --reload; ok "firewalld reloaded"; }

fw_remove_service() {
  # in prod we do not leave the generic services of the public zone open
  local s
  for s in "$@"; do firewall-cmd -q --permanent --remove-service="$s" 2>/dev/null || true; done
}

# ---------- misc helpers ----------
gen_password() { openssl rand -base64 24 | tr -d '/+=' | cut -c1-28; }

wait_http_200() {
  # wait_http_200 URL TIMEOUT_SEC
  local url="$1" t="${2:-120}" i=0
  until curl -fsk -o /dev/null "$url"; do
    i=$((i+5)); [ "$i" -ge "$t" ] && return 1
    sleep 5
  done
  return 0
}

summary_box() {
  printf '\n%s' "$C_GRN"
  printf '==================================================================\n'
  printf ' %s\n' "$@"
  printf '==================================================================%s\n\n' "$C_NC"
}
