#!/usr/bin/env bash
# smoke-test.sh — post-install functional tests, runnable from any host that
# reaches the Load Balancer (for example the LB itself or an admin machine).
# No root needed. Reads privx.env if present (PRIVX_FQDN, ports, Cores).
#
# Usage: scripts/smoke-test.sh [--direct]     (--direct: also tests each Core individually)
set -uo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"
set +e

DIRECT="no"; [ "${1:-}" = "--direct" ] && DIRECT="yes"
for _f in "${PRIVX_ENV:-}" "$PWD/privx.env" "$REPO_DIR/privx.env" "$DEPLOY_DIR/privx.env"; do
  [ -n "$_f" ] && [ -f "$_f" ] && { load_env; break; }
done
PRIVX_FQDN="${PRIVX_FQDN:-privx-lab.local}"
LB_EXTRA_PORTS="${LB_EXTRA_PORTS:-2222 3389}"
[ -n "${PRIVX_ENV_FILE:-}" ] || warn "privx.env not found: using PRIVX_FQDN=$PRIVX_FQDN (export PRIVX_ENV=/path/privx.env)"

PASS=0; FAIL=0
t_ok()   { PASS=$((PASS+1)); ok "$1"; }
t_fail() { FAIL=$((FAIL+1)); warn "$1"; }

step "HTTPS through the Load Balancer (${PRIVX_FQDN})"
CODE="$(curl -sk -o /dev/null -w '%{http_code}' "https://${PRIVX_FQDN}/monitor-service/api/v1/instance/status")"
[ "$CODE" = "200" ] && t_ok "monitor-service status = 200" || t_fail "monitor-service status = $CODE"
CODE="$(curl -sk -o /dev/null -w '%{http_code}' "https://${PRIVX_FQDN}/status.html")"
[ "$CODE" = "200" ] && t_ok "status.html = 200" || t_fail "status.html = $CODE"
if grep -qi '^set-cookie: route=' < <(curl -skI "https://${PRIVX_FQDN}/"); then
  t_ok "affinity cookie 'route' present"
else
  t_fail "cookie 'route' missing: Carrier/Web Proxy/Extender in HA will not work correctly"
fi
if curl -s -o /dev/null -w '%{http_code}' "https://${PRIVX_FQDN}/" >/dev/null 2>&1; then
  t_ok "LB certificate valid against the system CAs"
else
  warn "LB certificate not valid against the system CAs (self-signed? in prod it must come from a trusted CA)"
fi
EXP="$(echo | openssl s_client -connect "${PRIVX_FQDN}:443" -servername "${PRIVX_FQDN}" 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)"
[ -n "$EXP" ] && log "LB cert expiry: $EXP"

step "Port 80 (redirect + CRL)"
CODE="$(curl -s -o /dev/null -w '%{http_code}' "http://${PRIVX_FQDN}/")"
case "$CODE" in 200|301|302|307|308) t_ok "port 80 answers ($CODE)";; *) t_fail "port 80: $CODE";; esac

step "Native TCP ports"
for P in ${LB_EXTRA_PORTS:-}; do
  [ "$P" = "80" ] && continue
  if timeout 3 bash -c "echo >/dev/tcp/${PRIVX_FQDN}/$P" 2>/dev/null; then t_ok "port $P open"; else t_fail "port $P closed"; fi
done
if timeout 3 bash -c "echo >/dev/tcp/${PRIVX_FQDN}/2222" 2>/dev/null; then
  BANNER="$(timeout 3 nc "${PRIVX_FQDN}" 2222 </dev/null 2>/dev/null | head -1)"
  [[ "$BANNER" == SSH-* ]] && t_ok "SSH bastion banner: $BANNER" || warn "no SSH banner on 2222"
fi

if [ "$DIRECT" = "yes" ]; then
  step "Individual Cores (direct access: must work from the LB, NOT from clients)"
  for H in "${CORE_01_HOST:-}" "${CORE_02_HOST:-}"; do
    [ -n "$H" ] || continue
    CODE="$(curl -sk -o /dev/null -w '%{http_code}' --resolve "${PRIVX_FQDN}:443:$(getent hosts "$H" | awk 'NR==1{print $1}')" "https://${PRIVX_FQDN}/monitor-service/api/v1/instance/status")"
    [ "$CODE" = "200" ] && t_ok "$H monitor-service = 200" || t_fail "$H monitor-service = $CODE"
  done
fi

summary_box "Smoke test: PASS=$PASS FAIL=$FAIL" "Complete the manual tests in production/GO-LIVE-CHECKLIST.md (login, SSH/RDP through the UI, recording, failover)."
[ "$FAIL" -eq 0 ]
