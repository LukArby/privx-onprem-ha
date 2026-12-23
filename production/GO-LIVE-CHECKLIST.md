# PrivX 46.0 - Production go-live checklist

This checklist decides whether the installation is ready for production. If any item is `NO`, go-live should not proceed without a formal risk acceptance.

## 1. Architecture and ownership

| Check | Result | Notes |
|------|-------|------|
| Architecture updated and approved | [ ] Yes [ ] No | Diagrams, IPs, FQDN, flows |
| PrivX technical owner named | [ ] Yes [ ] No | Name/team |
| DB owner named | [ ] Yes [ ] No | Name/team |
| Load Balancer owner named | [ ] Yes [ ] No | Name/team |
| Incident and support contacts documented | [ ] Yes [ ] No | Distributed list |
| Test environment separate from production | [ ] Yes [ ] No | Needed for upgrade tests |

## 2. Version and packages

| Check | Result | Evidence |
|------|-------|----------|
| PrivX Core installed at 46.0 | [ ] Yes [ ] No | `rpm -qa` |
| PrivX Carrier installed at 46.0 | [ ] Yes [ ] No | `rpm -qa` |
| PrivX Web Proxy installed at 46.0 | [ ] Yes [ ] No | `rpm -qa` |
| RPM or repo version pinning documented | [ ] Yes [ ] No | `production/VERSION-PINNING.md` |
| RPM checksums/signatures verified if offline | [ ] Yes [ ] No | Change evidence |
| `PRIVX_VERSION` in `privx.env` = installed version, versionlock active | [ ] Yes [ ] No | `dnf versionlock list` |
| `privx.env` stored in the vault and absent from the repo | [ ] Yes [ ] No | `scripts/validate-docs.sh` |

Evidence command:

```bash
rpm -qa | sort | egrep 'PrivX|privx'
```

## 3. Load Balancer

| Check | Result | Evidence |
|------|-------|----------|
| Redundant LB or HA LB service | [ ] Yes [ ] No | VIP / architecture |
| Port 443 in HTTP mode with cookie affinity | [ ] Yes [ ] No | HAProxy config |
| Affinity cookie `route` kept, or configured in the components | [ ] Yes [ ] No | Carrier/Web Proxy config |
| 443 backend with `verify required` | [ ] Yes [ ] No | HAProxy config |
| Core CA present on HAProxy | [ ] Yes [ ] No | `/etc/haproxy/certs/privx-core-ca.pem` |
| Port 80 handles CRL/redirects, no untested blind redirect | [ ] Yes [ ] No | HTTP/CRL test |
| Published LB ports tested | [ ] Yes [ ] No | 80/443 and, if enabled, 1080/2222/2322/3389/8443/20080 |
| Full firewall matrix approved | [ ] Yes [ ] No | `production/FIREWALL-MATRIX.md` |
| HAProxy logs centralized | [ ] Yes [ ] No | SIEM/syslog |

## 4. PrivX Core

| Check | Result | Evidence |
|------|-------|----------|
| Two Cores online behind the LB | [ ] Yes [ ] No | UI `Monitoring > Status` |
| Direct access to the Cores blocked for end clients | [ ] Yes [ ] No | Firewall test |
| NTP active and consistent | [ ] Yes [ ] No | `timedatectl` |
| Core nginx certificates CA-signed, SAN = public FQDN, trust anchors updated (`60-core-tls-cert.sh`) | [ ] Yes [ ] No | `openssl x509 -in /etc/nginx/ssl/nginx.crt -noout -ext subjectAltName` |
| Core certificates valid and monitored | [ ] Yes [ ] No | Expiry dates |
| `preflight-check.sh` with FAIL=0 on both Cores | [ ] Yes [ ] No | Script output |
| PrivX services with no failed units | [ ] Yes [ ] No | `systemctl --failed` |
| PrivX backup scheduled (`90-backup-core.sh` + `BACKUP_TARGET`) and stored off-node | [ ] Yes [ ] No | cron + backup path |

## 5. PostgreSQL database

| Check | Result | Evidence |
|------|-------|----------|
| PostgreSQL external and dedicated | [ ] Yes [ ] No | FQDN/cluster |
| SSL enabled | [ ] Yes [ ] No | `postgresql.conf` |
| DB certificate with DNS/IP SANs | [ ] Yes [ ] No | Cert dump |
| DB CA in the Cores' trust anchors | [ ] Yes [ ] No | File + `update-ca-trust` |
| `sslmode=verify-full` test from every Core | [ ] Yes [ ] No | `SELECT 1` output |
| Port 5432 restricted to the Cores only | [ ] Yes [ ] No | Firewall/pg_hba |
| DB backup scheduled | [ ] Yes [ ] No | Job/scheduler |
| DB restore tested | [ ] Yes [ ] No | Test report |
| DB failover tested, or manual procedure proven | [ ] Yes [ ] No | Test report |

## 6. Audit trail and recordings

| Check | Result | Evidence |
|------|-------|----------|
| `/var/privx/audit` shared between the Cores | [ ] Yes [ ] No | Mount/fstab |
| `privx` UID/GID consistent across the Cores (`PRIVX_UID`/`PRIVX_GID`) | [ ] Yes [ ] No | `id privx` |
| Audit retention defined | [ ] Yes [ ] No | Policy |
| Space sized and monitored | [ ] Yes [ ] No | Alert |
| SSH/RDP/Web session recording verified | [ ] Yes [ ] No | Replay evidence |

## 7. Web Access

| Check | Result | Evidence |
|------|-------|----------|
| At least two logical Carrier/Web Proxy pairs | [ ] Yes [ ] No | UI deployment |
| Carriers and Web Proxies on separate hosts | [ ] Yes [ ] No | Hostname/IP evidence |
| Carriers/Web Proxies not installed on the PrivX Cores | [ ] Yes [ ] No | Hostname/IP evidence |
| Same Routing Prefix within the HA pair | [ ] Yes [ ] No | `web1` or other |
| Separate config files for each component | [ ] Yes [ ] No | Hash/config |
| Web Proxy address without scheme or port | [ ] Yes [ ] No | UI/config |
| Web Proxy ports open only from the Carriers | [ ] Yes [ ] No | 18080/18443/18444, positive and negative test |
| Carrier/Web Proxy egress towards the LB and the targets validated | [ ] Yes [ ] No | 443 to the LB, Web Proxy to the web targets |
| Web Access failover tested | [ ] Yes [ ] No | Power off pair A/B |

## 8. Functional tests

| Case | Result | Notes |
|------|-------|------|
| UI login with the admin user | [ ] OK [ ] KO |  |
| Login with a standard/AD/OIDC user, if planned | [ ] OK [ ] KO |  |
| SSH session through the UI | [ ] OK [ ] KO | Recording verified |
| RDP session through the UI | [ ] OK [ ] KO | Recording verified |
| Native SSH Bastion 2222 | [ ] OK [ ] KO |  |
| Native RDP 3389 | [ ] OK [ ] KO |  |
| Web Access HTTP/HTTPS | [ ] OK [ ] KO |  |
| Session after Core failover | [ ] OK [ ] KO |  |
| Session after LB failover | [ ] OK [ ] KO |  |

## 9. Monitoring and operations

| Check | Result | Evidence |
|------|-------|----------|
| PrivX runtime and performance monitoring | [ ] Yes [ ] No | Tool |
| Alerts on failed/degraded PrivX services | [ ] Yes [ ] No | Alert rule |
| DB alerts | [ ] Yes [ ] No | Alert rule |
| Audit storage alerts | [ ] Yes [ ] No | Alert rule |
| Certificate expiry alerts | [ ] Yes [ ] No | Alert rule |
| Incident runbook available | [ ] Yes [ ] No | Link |
| Upgrade runbook available | [ ] Yes [ ] No | Link |
| Concurrent load test completed | [ ] Yes [ ] No | Report |

## 10. Go-live decision

```text
GO-LIVE APPROVED: [ ] Yes [ ] No
Date:
Change ID:
Approvers:
Accepted exceptions:
Next review:
```
