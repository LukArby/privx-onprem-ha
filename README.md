<p align="center">
<img src="assets/banner.svg" alt="privx-onprem-ha: PrivX 46 in high availability on your own servers, from one variables file" width="100%">
</p>

<p align="center">
<a href="https://github.com/LukArby/privx-onprem-ha/actions/workflows/ci.yml"><img src="https://github.com/LukArby/privx-onprem-ha/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3fb950" alt="MIT license"></a>
<img src="https://img.shields.io/badge/PrivX-46.0-58a6ff" alt="PrivX 46.0">
<img src="https://img.shields.io/badge/OS-RHEL%20%7C%20Rocky%209-d29922" alt="RHEL / Rocky 9">
<img src="https://img.shields.io/badge/shell-bash-56d4dd" alt="Written in Bash">
</p>

An unofficial install kit for **SSH PrivX 46.0 on-premises in high availability** (PostgreSQL, two Cores, HAProxy load balancer) without Kubernetes. One variables file (`privx.env`) and one script per node role make the installation **repeatable and non-interactive**.

> **New here? Start with [`QUICKSTART.md`](QUICKSTART.md)**: a numbered path, machine by machine.

> **Version note:** this kit targets PrivX **46.0** (released 2026-12-03) and has been checked against the official v46 documentation. It was lab-tested on PrivX 46.0; as with any install kit, run it in a test environment before production. See [`production/VERSION-PINNING.md`](production/VERSION-PINNING.md).

> **Not affiliated with, endorsed by or supported by SSH Communications Security.** PrivX is their trademark. PrivX itself is not included: you need your own license and access to the vendor's package repository. Check every step against the [official PrivX 46 documentation](https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/privx-high-availability-deployment) and run it in a test environment before production. Provided as is, without warranty.

## Profiles

| Profile (`PRIVX_PROFILE`) | Goal | What changes in the scripts | Allowed in production |
|---------------------------|------|-----------------------------|-----------------------|
| `lab` | validate PrivX and learn the flow | self-signed certs allowed, local audit, Core cert pinning, 443 open from the admin subnets to the Cores | No |
| `prod` | resilient service | the scripts **stop** if: certs are not provided, `AUDIT_NFS_EXPORT` is empty, `DB_SSLMODE` ≠ `verify-full`, `BACKUP_TARGET` is empty, a Carrier/Web Proxy shares a host with another one or with a Core | Yes, after `production/GO-LIVE-CHECKLIST.md` |

## Target architecture

| Component | Role | Production notes |
|-----------|------|------------------|
| Load balancer (HAProxy) | single entry point | 443 in HTTP mode with the `route` affinity cookie, TCP passthrough for native traffic, two nodes plus a VIP |
| PrivX Core 01/02 | application servers (nginx + microservices) | not reachable directly by clients; nginx certificate signed by a CA; fixed `privx` UID |
| PostgreSQL | PrivX database | external and dedicated; TLS `verify-full`; replication, failover and backups proven |
| Audit storage | `/var/privx/audit` | NFS or NAS shared between both Cores; retention defined |
| Carrier + Web Proxy (optional) | Web Access | dedicated, separate hosts; at least two pairs sharing a Routing Prefix |
| Extender (optional) | access to networks the Cores cannot reach | dedicated hosts; at least two sharing a Routing Prefix |

![Architecture: clients, load balancer, two PrivX Cores, PostgreSQL, audit storage, targets and the optional modules](docs/images/architecture.svg)

The install order is drawn in [`QUICKSTART.md`](QUICKSTART.md).

## Example IP plan (adapt it in `privx.env`)

| Role | Hostname | Example IP | Resources (official docs) |
|------|----------|------------|---------------------------|
| Load balancer | `privx-lb` | `192.0.2.183` | 2 vCPU, 4 GB |
| PrivX Core 01/02 | `privx-core-01/02` | `.181` / `.182` | prod: 8 vCPU, 16 GB, 100 GB (<100k users); lab: 2 vCPU, 4 GB |
| PostgreSQL | `privx-db` | `.180` | 4 vCPU, 8 GB+, fast storage |
| Carrier 01/02 | `privx-carrier-01/02` | `.184` / `.185` | 16 vCPU, 64 GB, 100 GB for <50 concurrent web sessions |
| Web Proxy 01/02 | `privx-web-proxy-01/02` | `.186` / `.187` | 2 vCPU, 4 GB, 15 GB |
| Extender (optional) | `privx-extender-01` | — | 2 vCPU, 4 GB, 15 GB |
| Audit storage | `privx-nas` | `.188` | per retention |

## Ports on the load balancer

| Port | Protocol | Use | Enabled when |
|------|----------|-----|--------------|
| 443 | HTTPS + cookie affinity | UI, API, Carrier/Web Proxy/Extender | always |
| 80 | HTTP | redirects and Windows smart-card CRLs (never a blind redirect) | `LB_EXTRA_PORTS` contains 80 |
| 2222 | TCP | SSH Bastion for native clients | idem |
| 1080 | TCP | SSH native proxy | idem |
| 3389 | TCP | Native RDP | idem |
| 2322 | TCP | Extender service SSH listener | Extenders are present |
| 8443 | TCP | Client certificate authentication | enabled |
| 20080 | TCP + PROXY v2 towards the Cores | API Proxy | idem |

Known limitation from the official documentation: with native SSH/RDP clients the audit log records the load balancer's IP, not the client's.

Full matrix: [`production/FIREWALL-MATRIX.md`](production/FIREWALL-MATRIX.md).

## Detailed guides

| Topic | Guide |
|-------|-------|
| Core HA: what the scripts do, v46 notes, certificates, UID | [`core/setup-ha-nodes.md`](core/setup-ha-nodes.md) |
| Database: TLS, `pg_hba`, replication, backup | [`database/setup-postgresql.md`](database/setup-postgresql.md) |
| Load balancer: HAProxy, keepalived, VIP | [`load-balancer/setup-load-balancer.md`](load-balancer/setup-load-balancer.md) |
| Web Access: Carrier + Web Proxy HA | [`web-access/setup-web-proxy-ha.md`](web-access/setup-web-proxy-ha.md) |
| Web Access behind a load balancer | [`web-access/LOAD-BALANCING.md`](web-access/LOAD-BALANCING.md) |
| Extender | [`extender/setup-extender.md`](extender/setup-extender.md) |

## If something goes wrong

| Symptom | Where to look |
|---------|---------------|
| A script stops on `[XX]` | The full log in `/var/log/privx-deploy/<script>-<date>.log` |
| `postinstall.sh` fails | `/var/log/privx-install.log` on the Core |
| A Core does not answer on 443 | `systemctl status privx nginx`, `systemctl --failed`, `journalctl -u privx-monitor-service` |
| HAProxy backend DOWN | `echo 'show stat' \| sudo socat /var/lib/haproxy/stats -`; the SAN of the Core certificate must contain the FQDN (`scripts/preflight-check.sh`) |
| DB `verify-full` fails | `DB_HOST` must resolve to `DB_IP`; the SAN of the database certificate must contain `DB_HOST` |
| Carriers or Web Proxies do not register | `/var/log/privx/privx-carrier.log`, `/var/log/privx/privx-web-proxy.log`; port 443 towards the load balancer; the `route` cookie |
| Reinstalling a node from scratch | `dnf remove PrivX*`, `rm -rf /opt/privx /var/backups/privx`, then repeat from step 2 |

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
docs/images/                  diagrams: .svg shown here, .drawio editable source (open in draw.io)
tools/make_diagrams.py        generates both from one description
```

## Validating the repository

```bash
scripts/validate-docs.sh   # syntax, permissions, links, HAProxy template consistency, shellcheck, deprecated paths
```

The CI workflow (`.github/workflows/ci.yml`) runs the same gate plus `haproxy -c` on the rendered template.

## License

[MIT](LICENSE)
