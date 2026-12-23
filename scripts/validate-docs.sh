#!/usr/bin/env bash
# Local validation gate for the PrivX on-prem HA delivery package.
# Intended for CI and for pre-delivery checks on a maintainer workstation.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ERRORS=0

section() {
  printf '\n== %s ==\n' "$1"
}

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  ERRORS=$((ERRORS + 1))
}

warn() {
  printf 'WARN: %s\n' "$1" >&2
}

check_bash_syntax() {
  section "Bash syntax"

  local script
  while IFS= read -r -d '' script; do
    if bash -n "$script"; then
      printf 'OK: %s\n' "${script#"$ROOT_DIR"/}"
    else
      fail "Bash syntax failed: ${script#"$ROOT_DIR"/}"
    fi
  done < <(find "$ROOT_DIR/scripts" -type f -name '*.sh' -print0)
}

check_script_permissions() {
  section "Script permissions"

  local script
  while IFS= read -r -d '' script; do
    case "$script" in */lib/*) continue ;; esac
    if [ -x "$script" ]; then
      printf 'OK: %s is executable\n' "${script#"$ROOT_DIR"/}"
    else
      fail "Script is not executable: ${script#"$ROOT_DIR"/}"
    fi
  done < <(find "$ROOT_DIR/scripts" -type f -name '*.sh' -print0)
}

check_internal_links() {
  section "Markdown internal links"

  local md line link target rel_dir
  while IFS= read -r -d '' md; do
    rel_dir="$(dirname "$md")"

    while IFS= read -r line; do
      link="${line#*](}"
      link="${link%%)*}"
      link="${link%%#*}"

      [ -z "$link" ] && continue
      [[ "$link" =~ ^https?:// ]] && continue
      [[ "$link" =~ ^mailto: ]] && continue
      [[ "$link" =~ ^# ]] && continue

      link="${link#<}"
      link="${link%>}"
      target="$rel_dir/$link"

      if [ ! -e "$target" ] && [ ! -e "$ROOT_DIR/$link" ]; then
        fail "Broken link in ${md#"$ROOT_DIR"/}: $line"
      fi
    done < <(grep -Eo "\\[[^]]+\\]\\('[^)]+\\'\\)|\\[[^]]+\\]\\([^)]+\\)" "$md" || true)
  done < <(find "$ROOT_DIR" -name '*.md' -not -path '*/.git/*' -print0)

  if [ "$ERRORS" -eq 0 ]; then
    printf 'OK: all internal Markdown links resolve\n'
  fi
}

check_haproxy_placeholders() {
  section "HAProxy production baseline"

  local cfg="$ROOT_DIR/load-balancer/haproxy-production.cfg"

  if grep -Eq '^[[:space:]]*server .*verify none' "$cfg"; then
    fail "Production HAProxy config contains an active backend with verify none"
  else
    printf 'OK: no active HAProxy backend uses verify none\n'
  fi

  if grep -Eq '^[[:space:]]*bind .*:443[[:space:]].*ssl' "$cfg" &&
     grep -Eq '^[[:space:]]*cookie route insert indirect nocache' "$cfg"; then
    printf 'OK: HTTPS frontend/backend keep TLS termination and route affinity\n'
  else
    fail "HAProxy 443 TLS termination or route affinity not found"
  fi
}

check_haproxy_template() {
  section "HAProxy template vs example"

  local tpl="$ROOT_DIR/load-balancer/haproxy-production.cfg.template"
  local cfg="$ROOT_DIR/load-balancer/haproxy-production.cfg"
  local rendered
  [ -f "$tpl" ] || { fail "Template missing: load-balancer/haproxy-production.cfg.template"; return; }

  if grep -q '__[A-Z_0-9]*__' "$cfg"; then
    fail "Rendered example still contains placeholders: load-balancer/haproxy-production.cfg"
  else
    printf 'OK: no unresolved placeholders in haproxy-production.cfg\n'
  fi

  # The example file must be the template rendered with the lab values
  # (we ignore the comment header, which is different on purpose).
  rendered="$(sed -e 's|__PRIVX_VERSION__|46.0|g' -e 's|__PRIVX_FQDN__|privx-lab.local|g' \
    -e 's|__CORE_01_HOST__|privx-core-01|g' -e 's|__CORE_02_HOST__|privx-core-02|g' \
    -e 's|__LB_CERT_PEM__|/etc/haproxy/certs/privx-lb.pem|g' -e 's|__CORE_CA_PEM__|/etc/haproxy/certs/privx-core-ca.pem|g' \
    "$tpl" | grep -v '^#')"
  if [ "$rendered" = "$(grep -v '^#' "$cfg")" ]; then
    printf 'OK: haproxy-production.cfg matches the rendered template\n'
  else
    fail "haproxy-production.cfg differs from template: re-render it (see load-balancer/setup-load-balancer.md)"
  fi
}

check_no_wrong_paths() {
  section "Known-wrong paths"

  # Official path of the nginx certificate: /etc/nginx/ssl/nginx.crt
  if grep -rn --include='*.md' --include='*.sh' '/opt/privx/etc/nginx' "$ROOT_DIR" | grep -v 'validate-docs.sh' >/dev/null; then
    fail "Found deprecated path /opt/privx/etc/nginx (official: /etc/nginx/ssl)"
  else
    printf 'OK: no references to /opt/privx/etc/nginx\n'
  fi

  if [ -f "$ROOT_DIR/privx.env" ]; then
    fail "privx.env present in the repo tree: it contains secrets and must never be committed"
  else
    printf 'OK: no privx.env in repo tree\n'
  fi
}

check_shellcheck() {
  section "shellcheck"
  if ! command -v shellcheck >/dev/null 2>&1; then
    warn "shellcheck not installed, skipping (CI runs it)"
    return
  fi
  if shellcheck -S warning -e SC1091 "$ROOT_DIR"/scripts/*.sh "$ROOT_DIR"/scripts/lib/*.sh; then
    printf 'OK: shellcheck clean\n'
  else
    fail "shellcheck reported issues"
  fi
}

check_required_docs() {
  section "Required production documents"

  local required=(
    "README.md"
    "production/GO-LIVE-CHECKLIST.md"
    "production/FIREWALL-MATRIX.md"
    "production/BACKUP-RESTORE-DR.md"
    "production/VERSION-PINNING.md"
    "production/MONITORING.md"
    "load-balancer/haproxy-production.cfg"
    "load-balancer/haproxy-production.cfg.template"
    "privx.env.example"
    "QUICKSTART.md"
    "scripts/lib/common.sh"
    "scripts/00-prepare-node.sh"
    "scripts/10-install-db.sh"
    "scripts/20-install-core.sh"
    "scripts/30-install-lb.sh"
    "scripts/40-install-carrier.sh"
    "scripts/41-install-web-proxy.sh"
    "scripts/42-install-extender.sh"
    "scripts/60-core-tls-cert.sh"
    "scripts/90-backup-core.sh"
    "scripts/smoke-test.sh"
  )

  local item
  for item in "${required[@]}"; do
    if [ -s "$ROOT_DIR/$item" ]; then
      printf 'OK: %s\n' "$item"
    else
      fail "Required file missing or empty: $item"
    fi
  done
}

check_diagrams() {
  section "Diagrams"

  if ! command -v python3 >/dev/null 2>&1; then
    warn "python3 not found: diagram check skipped"
    return
  fi

  local tmp name ext
  tmp="$(mktemp -d)"
  if ! python3 - "$ROOT_DIR" "$tmp" <<'PY'
import importlib.util, pathlib, sys
root, tmp = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("make_diagrams", root / "tools" / "make_diagrams.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
for d in mod.DIAGRAMS:
    (tmp / (d["name"] + ".svg")).write_text(mod.svg(d), encoding="utf-8")
    (tmp / (d["name"] + ".drawio")).write_text(mod.drawio(d), encoding="utf-8")
PY
  then
    fail "tools/make_diagrams.py failed"
    rm -rf "$tmp"
    return
  fi

  for name in "$tmp"/*; do
    ext="${name##*/}"
    if cmp -s "$name" "$ROOT_DIR/docs/images/$ext"; then
      printf 'OK: docs/images/%s is up to date\n' "$ext"
    else
      fail "docs/images/$ext is out of date: run python3 tools/make_diagrams.py"
    fi
  done
  rm -rf "$tmp"
}

main() {
  check_bash_syntax
  check_script_permissions
  check_internal_links
  check_haproxy_placeholders
  check_haproxy_template
  check_no_wrong_paths
  check_shellcheck
  check_required_docs
  check_diagrams

  section "Summary"
  if [ "$ERRORS" -gt 0 ]; then
    printf 'Validation failed with %d error(s).\n' "$ERRORS" >&2
    exit 1
  fi

  printf 'Validation passed.\n'
}

main "$@"
