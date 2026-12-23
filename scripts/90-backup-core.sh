#!/usr/bin/env bash
# 90-backup-core.sh — PrivX Core configuration backup + off-node copy (cron-friendly)
#
# What it does:
#   1. /opt/privx/scripts/backup.sh  (config + certificates; NOT the DB, NOT nginx: PX-8190)
#   2. adds to the backup: /etc/nginx/ssl (nginx cert/key), /etc/nginx/conf.d/privx.conf,
#      /etc/krb5.conf and /etc/krb5.keytab if present (required by the official docs)
#   3. tar.gz in /var/backups/privx/, retention BACKUP_KEEP_DAYS
#   4. rsync to BACKUP_TARGET (if set in privx.env)
#
# Suggested cron (root):  15 2 * * * /opt/privx-deploy/scripts/90-backup-core.sh >/dev/null 2>&1
# The DATABASE backup is separate: see production/BACKUP-RESTORE-DR.md.
set -euo pipefail
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

require_root; load_env; start_logging
[ -x /opt/privx/scripts/backup.sh ] || die "PrivX is not installed"
BACKUP_ROOT="/var/backups/privx"
KEEP="${BACKUP_KEEP_DAYS:-30}"

step "backup.sh"
OUT="$(/opt/privx/scripts/backup.sh 2>&1)" || { printf '%s\n' "$OUT"; die "backup.sh failed"; }
DIR="$(printf '%s\n' "$OUT" | sed -n 's|.*Backup done, see \(/var/backups/privx/[^/]*\)/backup.log.*|\1|p' | tail -1)"
[ -d "$DIR" ] || DIR="$(ls -1dt "$BACKUP_ROOT"/*/ 2>/dev/null | head -1 | sed 's:/$::')"
[ -d "$DIR" ] || die "backup directory not found"
ok "PrivX backup: $DIR"

step "Extras: nginx and kerberos"
mkdir -p "$DIR/extra"
[ -d /etc/nginx/ssl ] && cp -a /etc/nginx/ssl "$DIR/extra/nginx-ssl"
[ -f /etc/nginx/conf.d/privx.conf ] && cp -a /etc/nginx/conf.d/privx.conf "$DIR/extra/"
for F in /etc/krb5.conf /etc/krb5.keytab; do [ -f "$F" ] && cp -a "$F" "$DIR/extra/"; done
chmod -R go-rwx "$DIR/extra"
ok "extras saved in $DIR/extra"

step "Archive and retention"
TGZ="${DIR}.tar.gz"
tar -C "$BACKUP_ROOT" -czf "$TGZ" "$(basename "$DIR")" && chmod 600 "$TGZ"
sha256sum "$TGZ" > "$TGZ.sha256"
find "$BACKUP_ROOT" -maxdepth 1 \( -name '*.tar.gz' -o -name '*.sha256' \) -mtime +"$KEEP" -delete
find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -mtime +"$KEEP" -exec rm -rf {} +
ok "$TGZ (retention ${KEEP} days)"

if [ -n "${BACKUP_TARGET:-}" ]; then
  step "Off-node copy -> $BACKUP_TARGET"
  require_cmd rsync
  rsync -a --chmod=600 "$TGZ" "$TGZ.sha256" "$BACKUP_TARGET" && ok "copied" || die "rsync failed"
else
  prod_block "BACKUP_TARGET is empty: the backup stays ONLY on this node"
fi
