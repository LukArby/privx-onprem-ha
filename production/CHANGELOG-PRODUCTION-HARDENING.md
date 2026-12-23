# Changelog of production hardening applied to this guide

---

## Alignment with PrivX 46.0 (December 2026)

Checked against the official v46 documentation (release notes, Preparing for Deployment, Setting up PrivX Components, HA deployment, example HAProxy configuration, Extender v2, backup and restore, TLS).

- Reference version and `PRIVX_VERSION` default moved from 44.0 to 46.0; documentation links moved to v46.
- `PG_MAX_CONNECTIONS` default raised from 500 to 660 (official minimum: 330 x number of PrivX servers).
- HAProxy: HTTPS health check written as in the v46 example (`http-check send ... ver HTTP/1.1 hdr Host privx`).
- Core: the psql client is installed from the `postgresql:${PG_MAJOR}` module, as in the v46 install steps.
- PostgreSQL support range updated to 12-18; upgrade paths, LTS status and known issues updated (PX-4616 no longer listed).
- Web UI menu paths updated (`Deployment > VPC/VPN Extenders`, `Deployment > Web Access Gateways`, `Monitoring > Status`).

---

## Review against the official v44 documentation + per-role automation (September 2026)

### Corrections against the official documentation

- **Core web server certificate path**: `/opt/privx/etc/nginx/nginx.crt` was wrong; the official path is `/etc/nginx/ssl/nginx.crt` (+ `nginx.key`, `nginx.csr`), managed by `/opt/privx/scripts/init_nginx.sh`. Fixed in `preflight-check.sh`, `MONITORING.md`, `core/setup-ha-nodes.md`. `validate-docs.sh` now blocks the deprecated path.
- **CA-signed Core certificate procedure** (was missing, but needed for HAProxy `verify required`): new `scripts/60-core-tls-cert.sh` following the official SSL/TLS security page (CSR, `nginx.crt` root:nginx 0640 + restorecon, `init_nginx.sh update-trust` with the **Load Balancer's** certificate chain in HA, nginx/privx restart, component redeploy).
- **HAProxy**: `verifyhost`/`sni`/`check-sni` now point to the public FQDN (the SAN that `postinstall.sh` puts in the nginx cert via `PRIVX_DNS_NAMES`), not the Core hostname. Closed the "TO VERIFY accept-proxy" note: the official example does not use it. Documented that the official example enforces TLS 1.3 on the frontend (TLS >= 1.2 here, with a note) and the official limitation "the audit records the LB's IP with native clients".
- **Non-interactive installation**: `postinstall.sh` accepts environment variables (`PRIVX_DNS_NAMES`, `PRIVX_NUM_TRUSTED_LB`, `PRIVX_USE_EXTERNAL_DATABASE`, `PRIVX_DATABASE_*`, `DB_EXTERNAL_CREATE_PSQL_USER=false`, `DB_EXTERNAL_CREATE_PSQL_DATABASE=false`, ...); the list is in `/opt/privx/scripts/postinstall_env`. Used in `20-install-core.sh`: no wizard, no `postgres` superuser password from the Cores, `postgres` lines removed from `pg_hba.conf`.
- **backup.sh**: documented that it does not include the DB, `/etc/krb5.*` or (PX-8190) the nginx configuration; directory name `<hostname>_<date>_<version>`. New `90-backup-core.sh` also saves the extras.
- **`privx` UID/GID**: the official HA requirement for the shared audit made explicit and automated (`PRIVX_UID`/`PRIVX_GID`, check in preflight).
- **Version status**: current LTS 43.2.LTS.1, 44/43/42 supported, 41 unsupported, v36 LTS until the end of 2026.
- Official requirements recorded (OS RHEL/Rocky 9.2+, PostgreSQL 12-17 / FIPS 16-17, sizing, inbound/outbound ports) and the Extender added as a module (`extender/setup-extender.md`, `42-install-extender.sh`).

### Automation

- `privx.env.example`: the only variables file for all nodes; `scripts/gen-secrets.sh` generates the empty passwords.
- `scripts/lib/common.sh` + `00-prepare-node.sh`, `10-install-db.sh`, `20-install-core.sh` (`--primary` / `--secondary` / `--export-backup`), `30-install-lb.sh`, `40-install-carrier.sh`, `41-install-web-proxy.sh`, `42-install-extender.sh`, `60-core-tls-cert.sh`, `90-backup-core.sh`, `smoke-test.sh`. A `prod` profile that blocks the lab shortcuts (self-signed, local audit, weak sslmode, local-only backup, Carrier + Web Proxy on the same host).
- `load-balancer/haproxy-production.cfg.template` as the source; `haproxy-production.cfg` is the rendered example and CI verifies they match.
- `preflight-check.sh` reads `privx.env` (expected version, DB password for the verify-full test, nginx cert SAN, privx UID).
- `QUICKSTART.md` for newcomers; README rewritten around the base path + optional modules; Web Access made an optional module.
- `.gitlab-ci.yml`: shellcheck at warning level, HAProxy validation on the rendered template, `validate-docs.sh` gate.

---

## Pre-go-live delivery hardening (July 2026)

- Added `scripts/validate-docs.sh` as a local and CI gate for script syntax, executable permissions, internal markdown links, mandatory production documents, and an HAProxy baseline with no active `verify none` backends.
- Made `scripts/preflight-check.sh` and `scripts/validate-docs.sh` executable, so the operational experience stays consistent after unzipping.
- Updated `.gitlab-ci.yml`: shellcheck and HAProxy validation are blocking; the HAProxy check creates temporary CI-safe certificates, prepares dummy runtime directories/hosts, and normalizes the RHEL `PROFILE=SYSTEM` ciphers for the Alpine image.
- Removed the dated forecast about the future LTS and replaced it with an explicit vendor verification gate before go-live.
- Clarified that `privx-lab.local` remains a lab name and must not be used as an example production FQDN.
- Extended `production/FIREWALL-MATRIX.md` as the single test/production document, traceable to the official PrivX v44 documentation, separating PrivX application ports from environment-specific ports, covering all port categories for LB, Core, DB, identity provider, direct targets, Extender, Carrier/Web Proxy, audit, logs, backup and monitoring, plus `firewall-cmd` templates for production-grade rules.

---

## Upgrade to PrivX 44.0 (June 2026)

### Motivation

Upgrade of this guide from PrivX 43.1 to PrivX 44.0 (release 2026-06-15).
Official release notes: https://privx.docs.ssh.com/v44/docs/deployment/release-notes-for-this-release

### Changes applied

- All references to `43.1` updated to `44.0` across the guide files.
- Preflight script: version grep updated to `44.0`.
- `dnf install` commands updated to `PrivX-44.0*`, `PrivX-Carrier-44.0*`, `PrivX-Web-Proxy-44.0*`.
- HAProxy production config: version comment updated.
- Added known-issue note PX-8190 in `core/setup-ha-nodes.md`: backup/restore does not restore the nginx configuration.
- Added known-issue note PX-4616 in `web-access/setup-web-proxy-ha.md`: after an upgrade, Carriers and Web Proxies may fail to reconnect — restart the services.
- Added LTS note in the README and in the Core runbook: PrivX 44 is a non-LTS release; the supported LTS branch and the upgrade/downgrade paths must be verified with SSH Communications Security before go-live.
- Added `privx-agent` deprecation note in the README.
- Added note about the `postinstall.sh` improvement in `core/setup-ha-nodes.md`: it no longer prompts for the PostgreSQL superuser password during version checks.

### Infrastructure impact

No breaking infrastructure change from 43.1:

- Same ports, same HAProxy, same PostgreSQL 16, same HA architecture.
- No breaking API change.
- HAProxy confirmed as the preferred Ingress Controller (Nginx Ingress deprecated for K8s).
- PostgreSQL 12/13 will be deprecated in 2027; this guide already uses PostgreSQL 16.

### Files updated

```text
README.md
core/setup-ha-nodes.md
database/setup-postgresql.md
web-access/setup-web-proxy-ha.md
load-balancer/setup-load-balancer.md
load-balancer/haproxy-production.cfg
production/VERSION-PINNING.md
production/FIREWALL-MATRIX.md
production/GO-LIVE-CHECKLIST.md
production/BACKUP-RESTORE-DR.md
production/MONITORING.md
production/CHANGELOG-PRODUCTION-HARDENING.md
scripts/preflight-check.sh
```

---

## Changes applied

- Title and README updated from a home-lab guide to a lab + production guide for PrivX 43.1.
- Added the go-live gate and the production checklist.
- Added version pinning for PrivX, Carrier and Web Proxy 43.1.
- Updated HAProxy:
  - port 80 passes to the PrivX backend for redirect/CRL compatibility;
  - port 443 in HTTP mode with `route` cookie affinity;
  - Core backend over TLS with `verify required` and a dedicated CA;
  - the original lab configuration preserved as `haproxy-lab-original.cfg`.
- Updated the PostgreSQL guide:
  - CA in the system trust anchors;
  - `sslmode=verify-full` test;
  - `pg_hba.conf` restricted to the Cores;
  - mandatory backup/restore/failover.
- Updated the Core guide:
  - controlled 43.1 installation;
  - firewall by source;
  - official backup/restore.
- Updated the Web Access guide:
  - 43.1 packages;
  - separate configurations;
  - Web Proxy firewall limited to the Carriers.
- Added the production firewall matrix.
- Added the backup/restore/DR runbook.

## New files

```text
production/GO-LIVE-CHECKLIST.md
production/VERSION-PINNING.md
production/FIREWALL-MATRIX.md
production/BACKUP-RESTORE-DR.md
production/CHANGELOG-PRODUCTION-HARDENING.md
load-balancer/haproxy-production.cfg
load-balancer/haproxy-lab-original.cfg
```

## Files updated

```text
README.md
core/setup-ha-nodes.md
database/setup-postgresql.md
load-balancer/setup-load-balancer.md
web-access/LOAD-BALANCING.md
web-access/setup-web-proxy-ha.md
```

## Web Access production fix

- Tightened the production rule: Carriers and Web Proxies are logical pairs but must be installed on separate hosts.
- Clarified that installing a Carrier and a Web Proxy on the same server is allowed only in lab/evaluation.
- Added a gate: Carriers/Web Proxies must not be installed on the PrivX Cores.

---

## Hardening round 2 — production readiness

### Changes

- Removed the duplicate `load-balancer/haproxy.cfg` (it was identical to `haproxy-production.cfg`).
- Sanitized the placeholder passwords in `database/setup-postgresql.md`, generating them with `openssl rand`.
- Completed the truncated `README.md`: closed the hosts block, added sections for the guides, the production documentation, the validation scripts, and IP customization.
- Fixed the hostnames in `/etc/hosts` in the README: `privx-web-01`/`privx-web-02` → `privx-carrier-01`/`privx-carrier-02`/`privx-web-proxy-01`/`privx-web-proxy-02`.
- Updated `load-balancer/setup-load-balancer.md` to clarify which config to use.

### New files

```text
.gitignore
.gitlab-ci.yml
LICENSE
CONTRIBUTING.md
scripts/preflight-check.sh
production/MONITORING.md
```

### Files removed

```text
load-balancer/haproxy.cfg              # duplicate of haproxy-production.cfg
```
