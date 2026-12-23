# PrivX 46.0 - Backup, restore and disaster recovery

This section is a minimal runbook. Adapt it to your company policies and to the DB/storage model you chose.

## 1. Assets to protect

| Asset | Contents | Method |
|-------|----------|--------|
| PrivX PostgreSQL | Application data, configuration, metadata | DB backup per the DB policy |
| PrivX backup | PrivX server configuration | `/opt/privx/scripts/backup.sh` |
| Audit storage | Audit trail and session recordings | Backup/NAS snapshot per retention |
| Certificates and CAs | LB, Core, DB, integrations | Corporate vault/PKI |
| HAProxy config | LB config and public certificates | Git/change + secure backup |
| Carrier/Web Proxy config | Configs downloaded from the UI | Secure backup, tight permissions |

## 2. PrivX Core backup

Official docs ([Backup and restore](https://privx.docs.ssh.com/v46/docs/deployment/backup-and-restore)): `backup.sh` saves "current configuration files and certificates" to `/var/backups/privx/<hostname>_<date>_<version>`; it does **not** include the database (back that up with the PostgreSQL tools) and does **not** include `/etc/krb5.conf` and `/etc/krb5.keytab`; because of PX-8190 it does not restore the nginx configuration. In HA without Dedicated Server Roles the backup is identical on every Core.

Recommended script (daily cron on every Core):

```bash
sudo scripts/90-backup-core.sh
# = backup.sh + extras (/etc/nginx/ssl, /etc/nginx/conf.d/privx.conf, /etc/krb5.*) + tar.gz + sha256
#   + BACKUP_KEEP_DAYS retention + rsync to BACKUP_TARGET (privx.env)
```

By hand:

```bash
sudo /opt/privx/scripts/backup.sh
sudo ls -lah /var/backups/privx/
sudo rsync -a /var/backups/privx/<backup-dir>/ backup-target:/secure/privx/core-backups/<date>/
```

Do not use manual tars of `/opt/privx` as your primary procedure.

Official restore on a new node: stop the services, restore the DB, copy the backup, `SKIP_POSTINSTALL=1 dnf install PrivX-<same version>`, `restore.sh <dir>`, `postinstall.sh` (this is exactly what `scripts/20-install-core.sh --secondary` does), then restore nginx (`scripts/60-core-tls-cert.sh --install` or a copy from `extra/nginx-ssl`).

## 3. PostgreSQL backup

Logical lab example:

```bash
pg_dump -h privx-db -U privx -d privx -Fc -f privx_$(date +%F_%H%M).dump
```

Production:

- use an approved DB tool;
- encrypt backups;
- store them off-node;
- monitor the jobs;
- test restores periodically;
- define RPO/RTO.

## 4. Restore test

Run restores in a separate environment, never directly in production without a change.

Restore checklist:

```text
[ ] Isolated restore VM/host ready.
[ ] DB restore completed.
[ ] PrivX backup restore completed with `/opt/privx/scripts/restore.sh`.
[ ] Certificates and trust anchors consistent.
[ ] UI login succeeds.
[ ] SSH/RDP/Web session tested.
[ ] Audit/recording verified.
[ ] Evidence attached to the change.
```

## 5. Failover test

### Core

```text
1. Open a session and verify access through the LB.
2. Shut down or isolate Core 01.
3. Verify UI login and new SSH/RDP/Web sessions.
4. Bring Core 01 back online.
5. Repeat with Core 02.
```

### Load Balancer

```text
1. Verify the VIP is active on LB 01.
2. Shut down/isolate LB 01.
3. Verify the VIP on LB 02.
4. Test the UI and the native ports.
5. Restore LB 01 and verify failback if expected.
```

### PostgreSQL

```text
1. Take a backup before the test.
2. Simulate a failover per the DB runbook.
3. Verify the Cores reconnect.
4. Verify login and sessions.
5. Document the actual timings and any anomalies.
```

### Web Access

```text
1. Open a web target through Web Access.
2. Isolate Carrier/Web Proxy pair A.
3. Open a new web session and verify pair B is used.
4. Restore A and repeat the other way round.
```

## 6. Suggested retention (to fill in)

```text
Daily DB backup:           __ days
Weekly DB backup:          __ weeks
PrivX backup:              __ days
Audit trail:               __ days/months
Session recordings:        __ days/months
HAProxy/SIEM logs:         __ days/months
```

## 7. DR success criteria

```text
Declared RPO:
Declared RTO:
Measured DB restore time:
Measured PrivX restore time:
Measured service recovery time:
Gap against RTO/RPO:
Corrective actions:
```
