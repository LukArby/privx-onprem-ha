# PrivX Extender 46.0 setup (optional module)

The Extender is needed when the Cores cannot reach the targets directly (segregated networks, VPCs, remote sites): the Cores talk to the Extender, which opens the SSH/RDP/web sessions towards its own network. It is an optional module; the base path is in `QUICKSTART.md`.

Official reference: [Setting up PrivX components — Extender](https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components), [Extender configuration](https://privx.docs.ssh.com/v46/docs/advanced-configuration/privx-extender-configuration), [Extender v2](https://privx.docs.ssh.com/v46/docs/advanced-configuration/extender-v2).

## 1. Requirements (official docs)

| Item | Value |
|------|-------|
| OS | RHEL 8.x/9.x, Rocky 8.4+/9.x, Alma 9.5 |
| Hardware | 2 vCPU, 4 GB RAM, 15 GB |
| Package | `PrivX-Extender` (RHEL 9 FIPS: `PrivX-Extender-FIPS`) |
| Config | `/opt/privx/etc/extender-config.toml`, postinstall `/opt/privx/scripts/extender-postinstall.sh`, service `privx-extender` |
| Outbound | LB 443/tcp (registration), LB 2322/tcp (Extender service SSH listener, v2), DNS 53, target SSH/RDP/web |
| Inbound | 8443/tcp (Extender v1), 10443/tcp (Extender v2) from its own network if the use case requires it |
| HA | ≥ 2 Extenders with the **same Routing Prefix** = same HA cluster; if one goes down, connections move to the others |

## 2. Procedure

1. UI: `Deployment > VPC/VPN Extenders` → create the Extender (Routing Prefix, e.g. `site-a`) and download `extender-config.toml`. Use a **different** config for each Extender.
2. On the node:

```bash
sudo scripts/00-prepare-node.sh --hostname privx-extender-01
sudo scripts/42-install-extender.sh /root/extender-config.toml        # --fips for PrivX-Extender-FIPS
```

3. On the LB: `EXTENDER_0x_IP` in `privx.env` and `30-install-lb.sh` open 443 and 2322 from those IPs only (the HAProxy template already has the 2322 frontend → Core 2322 backend).
4. UI `Monitoring > Status`: check the Extender status. Note **PX-8191**: an Extender v2 in normal mode may show as *Unregistered* even when it is registered.

Manual installation:

```bash
sudo rpm --import https://product-repository.ssh.com/info.fi-ssh.com-pubkey.asc
sudo curl https://product-repository.ssh.com/rhel9/ssh-products.repo -o /etc/yum.repos.d/ssh-products.repo
sudo dnf --showduplicates list PrivX-Extender
sudo dnf install -y 'PrivX-Extender-46.0*'
sudo install -m 600 extender-config.toml /opt/privx/etc/extender-config.toml
sudo /opt/privx/scripts/extender-postinstall.sh
sudo systemctl enable --now privx-extender
```

## 3. Firewall

| Source | Destination | Port | Note |
|--------|-------------|------|------|
| Extender | Load Balancer | 443/tcp | registration and control |
| Extender | Load Balancer | 2322/tcp | Extender service (v2) |
| Extender | SSH/RDP/web targets | 22, 3389, 80/443 or custom | only the targets on its own network |
| Core | targets behind an Extender | — | do **not** open: the Cores must not reach them directly |

Full matrix: `production/FIREWALL-MATRIX.md`, section 6.

## 4. Upgrade

- **PX-1835**: the config is not migrated on upgrade → [KB merging changes](https://privx.docs.ssh.com/v46/docs/knowledge-base/merging-changes-on-extendercarrierwebproxy-upgrade).
- Keep the Extender and the Cores on the same `PRIVX_VERSION`.
- After a certificate change on the LB/Core, redeploy the Extender with a new config (it has to trust the new certificate).
