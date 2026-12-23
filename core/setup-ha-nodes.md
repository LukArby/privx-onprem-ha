# PrivX Core HA 46.0 setup

This guide explains what `scripts/20-install-core.sh` does and how to step in by hand when needed. The full operational path is in `QUICKSTART.md`.

Official references: [HA deployment](https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/privx-high-availability-deployment), [Setting up PrivX components](https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components), [SSL/TLS security](https://privx.docs.ssh.com/v46/docs/advanced-configuration/ssl-tls-security/ssltls-security).

> Production: install **only** the approved version (`PRIVX_VERSION` in `privx.env`). The script resolves the exact NEVRA from the SSH.COM repo and refuses to continue if a different version is already on the node.

## 1. Prerequisites (handled by `00-prepare-node.sh`)

- RHEL/Rocky 9.2+ x86_64 up to date, `chronyd` in sync (a skew of a few minutes makes authorizations fail), `firewalld` active.
- Hostname and name resolution for all nodes (`/etc/hosts` managed in the `privx-deploy` block, or corporate DNS with `PRIVX_WRITE_ETC_HOSTS="no"`).
- `/etc/privx-deploy/privx.env` (600 root).
- DB trust anchor copied to `/root/privx-db-trust-anchor.pem` (produced by `10-install-db.sh`).

## 2. What `20-install-core.sh --primary` does

| Step | Action | Reference |
|-------|--------|-------------|
| 1 | EPEL, SSH.COM repo (`rpm --import` + `ssh-products.repo`), `psql` client, `nfs-utils` | "Setting up" docs |
| 2 | creates the `privx` user/group with fixed `PRIVX_UID`/`PRIVX_GID` (same UID on every Core: an HA requirement for the shared audit) | HA docs |
| 3 | DB trust anchor into `/opt/privx/etc/privx-db-trust-anchor.pem` and the system CAs | official playbooks |
| 4 | tests `psql ... sslmode=verify-full` and checks the session is TLS (`pg_stat_ssl`) | — |
| 5 | mounts `AUDIT_NFS_EXPORT` on `/var/privx/audit` (fstab `_netdev`); mandatory in prod | HA docs |
| 6 | `dnf install PrivX-<version>` with `SKIP_POSTINSTALL=1` | HA docs |
| 7 | `postinstall.sh` **non-interactive** with the variables below | "Setting up" docs |
| 8 | firewalld: PrivX ports open only from the LB (in lab also 80/443 from `ADMIN_SUBNETS`) | `production/FIREWALL-MATRIX.md` |
| 9 | verifies `status.html`, `monitor-service`, failed units; then `backup.sh` + tar for Core 02 | — |

### Variables used for the non-interactive `postinstall.sh`

The wizard skips every question whose variable is already defined. The script writes a temporary file (600) and deletes it at the end.

```bash
PRIVX_DNS_NAMES="<PRIVX_FQDN>"          # public FQDN: ends up in the SAN of the nginx cert
PRIVX_NUM_TRUSTED_LB="1"                # 0 = no LB
PRIVX_IP_ADDRESSES=" "
PRIVX_SUPERUSER / PRIVX_SUPERUSER_PASSWORD / PRIVX_SUPERUSER_EMAIL
PRIVX_USE_EXTERNAL_DATABASE=1
PRIVX_DATABASE_NAME / PRIVX_DATABASE_USERNAME / PRIVX_DATABASE_PASSWORD
PRIVX_POSTGRES_ADDRESS="<DB_HOST>"  PRIVX_POSTGRES_PORT="5432"
DB_EXTERNAL_CREATE_PSQL_USER=false      # DB and user already created by 10-install-db.sh:
DB_EXTERNAL_CREATE_PSQL_DATABASE=false  # no postgres superuser password needed
PRIVX_DATABASE_SSLMODE="verify-full"
PRIVX_DATABASE_ADDITIONAL_PARAMS="sslrootcert=/opt/privx/etc/privx-db-trust-anchor.pem"
PRIVX_NOTIFICATION_BACKEND=db
PRIVX_KEYVAULT_PKCS11_ENABLE=0          # 1 only with a PKCS#11 HSM
PRIVX_NTP_SERVER="<PRIVX_NTP_SERVER>"
```

The complete, authoritative list is in `/opt/privx/scripts/postinstall_env` on the installed node. If you want the classic interactive wizard: `sudo /opt/privx/scripts/postinstall.sh` with no variables.

Idempotency: if `/opt/privx/keyvault` exists the script treats the node as already configured and does not run `postinstall.sh` again.

## 3. What `20-install-core.sh --secondary <backup.tgz>` does (official "physical servers" procedure)

1. the same steps 1-6 as the primary (same package, `SKIP_POSTINSTALL=1`);
2. extracts the backup into `/var/backups/privx/` and runs `/opt/privx/scripts/restore.sh <dir>`;
3. runs `/opt/privx/scripts/postinstall.sh` (the configuration comes from the restore; the same variables are passed anyway to avoid prompts).

Alternative method for VMs: clone Core 01 after the first setup, then on the clone:

```bash
sudo rm -f /etc/machine-id && sudo systemd-machine-id-setup
sudo hostnamectl set-hostname privx-core-02   # and fix the IPs
sudo /opt/privx/scripts/postinstall.sh
```

## 4. Core nginx certificate (production)

Official paths: `/etc/nginx/ssl/nginx.crt`, `nginx.key`, `nginx.csr`; script `/opt/privx/scripts/init_nginx.sh`.

`postinstall.sh` generates a CSR with SAN = `PRIVX_DNS_NAMES` (the public FQDN) and a self-signed cert. To use HAProxy with `verify required` in production:

```bash
sudo scripts/60-core-tls-cert.sh --csr                     # check the SAN; --regen to regenerate
# have the CSR signed by the corporate CA (server auth; the SANs must be preserved)
sudo scripts/60-core-tls-cert.sh --install --cert core.crt --chain ca-chain.pem --lb-chain lb-ca-chain.pem
```

The script installs `nginx.crt` (cert + chain, `root:nginx` 0640, `restorecon`), runs `init_nginx.sh update-trust <LB cert chain>` (in HA the microservices must trust the **Load Balancer's certificate**, not their own) and restarts `nginx` and `privx`. After the change, Extenders, Carriers and Web Proxies must be redeployed with new configs.

In a lab, `30-install-lb.sh` can instead *pin* the Cores' self-signed certs (`CORE_TLS_TRUST_MODE="pin"`): it works, but must be redone every time a Core regenerates its certificate.

## 5. Core firewall

Production: end clients never talk to the Cores directly.

```bash
LB_IP="192.0.2.183"
for PORT in 80 443 1080 2222 2322 3389 8443 20080; do
  sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${LB_IP}/32' port protocol='tcp' port='${PORT}' accept"
done
sudo firewall-cmd --reload
```

Egress from the Core: DB 5432, DNS 53, NTP 123, SMTP, SSH/RDP/web targets, IdP. Full matrix: `production/FIREWALL-MATRIX.md`.

## 6. Shared audit trail

`/var/privx/audit` receives the audit trail and the session recordings, and in HA it **must** be shared (NFS or a secure NAS) with the same `privx` UID/GID on every Core.

```bash
# privx.env
AUDIT_NFS_EXPORT="privx-nas:/export/privx-audit"
PRIVX_UID="1900"; PRIVX_GID="1900"
```

Check: `id privx` identical on both Cores, `mount | grep /var/privx/audit`, write test as `privx`.

## 7. Notes specific to PrivX 46.0 (official release notes)

- **PX-8190 — backup/restore does not restore the nginx configuration**: after `--secondary` or a restore, repeat `60-core-tls-cert.sh --install` and check `/etc/nginx/ssl/` again. `90-backup-core.sh` saves `/etc/nginx/ssl` and `/etc/nginx/conf.d/privx.conf` separately.
- **PX-1835**: Extender/Carrier/Web Proxy configs are not migrated on upgrade; see the [KB on merging changes](https://privx.docs.ssh.com/v46/docs/knowledge-base/merging-changes-on-extendercarrierwebproxy-upgrade).
- **PX-8191**: Extender v2 may show "Unregistered" even when it is registered.
- **PostgreSQL**: 12-18 supported (PostgreSQL 18 is new in 46). 46 is the last major release that supports PostgreSQL 12 and 13; PostgreSQL 14 support ends in Q2 2027.
- **Upgrading from 44 or earlier** with RDP or Web connections: review CPU, memory and audit-trail storage (requirements increased in 45).
- **PX-9080**: RSA signing keys of external OIDC providers are limited to 4096 bits; check them before upgrading.
- **LTS**: 46 is non-LTS; the current LTS is 43.2.LTS.2. The **PrivX Agent is discontinued** from v44 (it still works but gets no fixes).

## Repository layout

```text
QUICKSTART.md                 <- step-by-step guide for newcomers
privx.env.example             <- the ONLY variables file (copy to privx.env, never commit it)
scripts/
  gen-secrets.sh              generates the empty passwords in privx.env
  00-prepare-node.sh          baseline for every node (update, chrony, firewalld, hosts, env copy)
  10-install-db.sh            PostgreSQL 16 + TLS + pg_hba + PrivX role/DB + firewall
  20-install-core.sh          PrivX Core: --primary (non-interactive postinstall) / --secondary <backup>
  30-install-lb.sh            HAProxy: certificate, Core CA, template render, SELinux, firewall
  40-install-carrier.sh       [Web Access module] Carrier (Docker + package + UI config)
  41-install-web-proxy.sh     [Web Access module] Web Proxy (firewall open to the Carriers only)
  42-install-extender.sh      [Extender module]
  60-core-tls-cert.sh         CA-signed nginx certificate on the Cores + update-trust (prod)
  90-backup-core.sh           backup.sh + extras (nginx, krb5) + retention + off-node copy
  preflight-check.sh          pre- and post-install checks on a Core
  smoke-test.sh               functional tests through the load balancer (health, route cookie, ports)
  validate-docs.sh            repository gate (CI)
  lib/common.sh               shared functions
load-balancer/
  haproxy-production.cfg.template   source rendered by 30-install-lb.sh
  haproxy-production.cfg            example rendered with the lab values
  haproxy-lab-original.cfg          historical official example (verify none), reference only
  setup-load-balancer.md
core/setup-ha-nodes.md        Core HA details (what the scripts do, v46 notes, certificates, UID)
database/setup-postgresql.md  database details (TLS, pg_hba, replication, backup)
web-access/                   Web Access module (Carrier + Web Proxy) and load balancing
extender/setup-extender.md    Extender module
production/                   go-live checklist, firewall matrix, backup/DR, pinning, monitoring, changelog
docs/images/                  architecture and flow diagrams
```

## Validating the repository

```bash
scripts/validate-docs.sh   # syntax, permissions, links, HAProxy template consistency, shellcheck, deprecated paths
```

The CI workflow (`.github/workflows/ci.yml`) runs the same gate plus `haproxy -c` on the rendered template.

## Disclaimer

This is an independent, personal project built and tested in a lab on PrivX 46.0. It is **not affiliated with, endorsed by or supported by SSH Communications Security**. PrivX is a trademark of SSH Communications Security; it is used here only to describe the product these scripts install. PrivX itself is not distributed with this repository: you need your own license and access to the vendor's package repository.

Check every step against the [official PrivX 46 documentation](https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/privx-high-availability-deployment) and run it in a test environment before production. Provided as is, without warranty.

## License

[MIT](LICENSE)
