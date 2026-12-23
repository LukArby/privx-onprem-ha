# PrivX 46.0 — version pinning and controlled installation

Goal: keep a plain `dnf install PrivX` from installing a version other than the one the change approved.

## 1. Rule

In production, install only the version approved by the change, the same on every component:

```text
PRIVX_VERSION="46.0"     # privx.env: Core, Carrier, Web Proxy, Extender
```

The `scripts/*-install-*.sh` scripts use `install_pinned` (in `scripts/lib/common.sh`): they resolve the exact NEVRA with `dnf --showduplicates list`, install `PKG-<NEVRA>` and **stop** if a different version is already on the node. Upgrades are out of their scope and follow section 5.

Version status as of December 2026 ([official release notes](https://privx.docs.ssh.com/v46/docs/deployment/release-notes-for-this-release)): the latest release is **46.0** (2026-12-03); 46, 45 and 44 are supported and 43 follows the LTS lifecycle (current LTS **43.2.LTS.2**). From PrivX 48 only the two most recent major versions get standard support. 46 is non-LTS: if you must stay on the LTS line, do not use this version.

Supported upgrade paths to 46.0: with downtime from 43.x, 44.x or 45.x; zero-downtime from 45.x only.

## 2. Online repository

List the available versions:

```bash
sudo rpm --import https://product-repository.ssh.com/info.fi-ssh.com-pubkey.asc
sudo curl https://product-repository.ssh.com/rhel9/ssh-products.repo -o /etc/yum.repos.d/ssh-products.repo
sudo dnf clean all
sudo dnf --showduplicates list PrivX PrivX-Carrier PrivX-Web-Proxy
```

Install the exact 46.0 NEVRA returned by the repo. Example, to be adapted to the real format shown by `dnf`:

```bash
sudo dnf install -y 'PrivX-46.0*'
sudo dnf install -y 'PrivX-Carrier-46.0*'
sudo dnf install -y 'PrivX-Web-Proxy-46.0*'
sudo dnf install -y 'PrivX-Extender-46.0*'
```

Block any automatic updates or document the upgrade policy. Do not let generic patching update PrivX outside a change:

```bash
sudo dnf install -y python3-dnf-plugin-versionlock
sudo dnf versionlock add PrivX PrivX-Carrier PrivX-Web-Proxy PrivX-Extender   # on the nodes where they are installed
```

## 3. Offline RPMs

For closed environments or a strict change process:

```bash
sha256sum PrivX-46.0*.rpm PrivX-Carrier-46.0*.rpm PrivX-Web-Proxy-46.0*.rpm
sudo rpm --checksig PrivX-46.0*.rpm PrivX-Carrier-46.0*.rpm PrivX-Web-Proxy-46.0*.rpm
sudo dnf install -y ./PrivX-46.0*.x86_64.rpm
sudo dnf install -y ./PrivX-Carrier-46.0*.x86_64.rpm
sudo dnf install -y ./PrivX-Web-Proxy-46.0*.x86_64.rpm
```

Record checksums, signatures and install output in the change ticket.

## 4. Post-install evidence

```bash
rpm -qa | sort | egrep 'PrivX|privx'
systemctl list-units --type=service | grep -i privx || true
systemctl list-units --type=service --state=failed
```

## 5. Future updates

Official procedures ([HA deployment → Upgrade](https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/privx-high-availability-deployment)):

- **Zero-downtime upgrade (ZDU)**, for later minor releases of the same major or to the next major version: on each Core `sudo /opt/privx/scripts/upgrade_first_stage.sh PrivX-<ver>`, then once, on any Core, `sudo /opt/privx/scripts/upgrade_second_stage.sh`. Between the two stages PrivX is in maintenance mode.
- **Upgrade with downtime**: `systemctl stop privx` on the secondaries, upgrade the primary, then the secondaries.
- Upgrade the Cores and the database first, then the components; upgrade Carriers and Web Proxies together.
- After the upgrade: verify the Extender/Carrier/Web Proxy configs (PX-1835), update `PRIVX_VERSION` in `privx.env` and repeat `preflight-check.sh`.
- Coming from 44 or earlier with RDP or Web connections: review CPU, memory and audit-trail storage first (requirements increased in 45).

Before an upgrade:

```text
[ ] DB backup taken and verified.
[ ] PrivX backup taken with `/opt/privx/scripts/backup.sh`.
[ ] Enough DB space for migrations (they can temporarily triple the DB size).
[ ] Upgrade tested in a separate environment.
[ ] Rollback procedure approved.
[ ] Change window approved.
```
