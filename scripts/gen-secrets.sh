#!/usr/bin/env bash
# Fills the empty passwords in privx.env with secure random values.
# Usage: scripts/gen-secrets.sh [/path/privx.env]
# Passwords are NOT printed: they stay only in the file (chmod 600).
set -euo pipefail

ENV_FILE="${1:-${PRIVX_ENV:-$(dirname "$0")/../privx.env}}"
[ -f "$ENV_FILE" ] || { echo "File not found: $ENV_FILE (copy privx.env.example to privx.env)"; exit 1; }

gen() { openssl rand -base64 24 | tr -d '/+=' | cut -c1-28; }

fill() {
  local var="$1"
  if grep -Eq "^${var}=\"\"" "$ENV_FILE"; then
    local val
    val="$(gen)"
    sed -i "s|^${var}=\"\"|${var}=\"${val}\"|" "$ENV_FILE"
    echo "[OK] $var generated"
  else
    echo "[--] $var already set, left untouched"
  fi
}

fill DB_PASSWORD
fill PG_ADMIN_PASSWORD
fill PRIVX_SUPERUSER_PASSWORD

chmod 600 "$ENV_FILE"
echo
echo "Done. $ENV_FILE now holds the secrets (mode 600)."
echo "Copy it to every node as /etc/privx-deploy/privx.env and store it in your company vault."
echo "Do not commit it and do not send it by email/chat: share it over a secure channel only."
