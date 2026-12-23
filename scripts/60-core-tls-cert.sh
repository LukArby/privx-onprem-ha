#!/usr/bin/env bash
# 60-core-tls-cert.sh — CA-signed TLS certificate for the PrivX Core web server (nginx)
#
# Needed to run HAProxy with "verify required" in production and to make the
# PrivX microservices trust the Load Balancer's certificate.
# Official procedure: https://privx.docs.ssh.com/v46/docs/advanced-configuration/ssl-tls-security/ssltls-security
#
# Steps (repeat on EVERY Core, also after a restore: PX-8190 does not restore nginx):
#   1. sudo scripts/60-core-tls-cert.sh --csr
#        shows/checks /etc/nginx/ssl/nginx.csr (the SAN must include PRIVX_FQDN).
#        With --regen it regenerates the CSR with /opt/privx/scripts/init_nginx.sh.
#   2. have the CSR signed by your corporate CA (server auth), get cert + chain.
#   3. sudo scripts/60-core-tls-cert.sh --install --cert core.crt --chain ca-chain.pem [--lb-chain lb-ca-chain.pem]
#        installs /etc/nginx/ssl/nginx.crt (cert+chain), updates the microservices'
#        trust anchors with the LB certificate's chain (in HA) and restarts nginx/privx.
#
# After the certificate change, the components (Extender/Carrier/Web Proxy) must be
# redeployed with a new config (official docs, step "Redeploy Components").
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

MODE="" CERT="" CHAIN="" LB_CHAIN="" REGEN="no"
while [ $# -gt 0 ]; do
  case "$1" in
    --csr) MODE="csr"; shift ;;
    --regen) REGEN="yes"; shift ;;
    --install) MODE="install"; shift ;;
    --cert) CERT="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --chain) CHAIN="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    --lb-chain) LB_CHAIN="$(arg_value "$1" "${2:-}")"; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done
[ -n "$MODE" ] || die "Specify --csr or --install --cert <crt> --chain <chain>"

require_root; load_env; start_logging
require_vars PRIVX_FQDN
[ -x /opt/privx/scripts/init_nginx.sh ] || die "PrivX is not installed on this node"
SSL_DIR="/etc/nginx/ssl"

case "$MODE" in
  csr)
    if [ "$REGEN" = "yes" ]; then
      warn "Regenerating CSR and KEY with init_nginx.sh: the current certificate and any pinning on the LB will no longer be valid"
      TS="$(date +%Y%m%d-%H%M%S)"
      for F in nginx.key nginx.crt nginx.csr; do [ -f "$SSL_DIR/$F" ] && cp -a "$SSL_DIR/$F" "$SSL_DIR/$F.bak.$TS"; done
      /opt/privx/scripts/init_nginx.sh
    elif [ ! -f "$SSL_DIR/nginx.csr" ]; then
      die "No CSR in $SSL_DIR. To generate it (this also regenerates the key!) use: $0 --csr --regen"
    fi
    openssl req -in "$SSL_DIR/nginx.csr" -noout -text | grep -A1 -E "Subject:|Subject Alternative Name" | sed 's/^/    /'
    if grep -q "DNS:${PRIVX_FQDN}" < <(openssl req -in "$SSL_DIR/nginx.csr" -noout -text); then
      ok "SAN includes DNS:${PRIVX_FQDN}"
    else
      die "SAN does NOT include ${PRIVX_FQDN}: check the PRIVX_DNS_NAMES used by postinstall, then --csr --regen"
    fi
    summary_box "CSR: $SSL_DIR/nginx.csr" "Have it signed by the CA (server auth, SANs preserved), then:" \
      "  sudo $0 --install --cert core.crt --chain ca-chain.pem"
    ;;
  install)
    [ -f "$CERT" ] && [ -f "$CHAIN" ] || die "--cert and --chain are required"
    grep -q "DNS:${PRIVX_FQDN}" < <(openssl x509 -in "$CERT" -noout -ext subjectAltName) \
      || die "The signed certificate does not have DNS:${PRIVX_FQDN} in its SAN (did the CA strip the SANs?)"
    openssl verify -CAfile "$CHAIN" "$CERT" >/dev/null || die "The certificate cannot be verified with the chain provided"
    CPUB="$(openssl x509 -in "$CERT" -noout -pubkey)"
    KPUB="$(openssl pkey -in "$SSL_DIR/nginx.key" -pubout 2>/dev/null || true)"
    if [ -n "$KPUB" ] && [ "$CPUB" != "$KPUB" ]; then
      die "The certificate does not match the key $SSL_DIR/nginx.key (CSR regenerated after signing?)"
    fi
    cp -a "$SSL_DIR/nginx.crt" "$SSL_DIR/nginx.crt.bak.$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
    { cat "$CERT"; echo; cat "$CHAIN"; } | sed '/^$/d' > "$SSL_DIR/nginx.crt"
    chown root:nginx "$SSL_DIR/nginx.crt"; chmod 0640 "$SSL_DIR/nginx.crt"; restorecon "$SSL_DIR/nginx.crt" 2>/dev/null || true
    ok "$SSL_DIR/nginx.crt installed (cert + chain)"
    TRUST="${LB_CHAIN:-$CHAIN}"
    [ -f "$TRUST" ] || die "LB chain not found: $TRUST"
    # must have Unix line endings (official docs requirement)
    TRUST_LF="$(mktemp)"; tr -d '\r' < "$TRUST" > "$TRUST_LF"
    /opt/privx/scripts/init_nginx.sh update-trust "$TRUST_LF" || { rm -f "$TRUST_LF"; die "update-trust failed"; }
    rm -f "$TRUST_LF"
    ok "microservice trust anchors updated with $(basename "$TRUST")"
    nginx -t >/dev/null 2>&1 || die "nginx -t failed"
    systemctl restart nginx
    systemctl restart privx
    ok "nginx and privx restarted"
    summary_box \
      "Core certificate installed on $(hostname)." \
      "On the LB: put the CA in ${CORE_CA_PEM:-/etc/haproxy/certs/privx-core-ca.pem} and run again" \
      "  sudo scripts/30-install-lb.sh --core-ca ca-chain.pem" \
      "Repeat this script on the other Core. Then redeploy Carrier/Web Proxy/Extender if present."
    ;;
esac
