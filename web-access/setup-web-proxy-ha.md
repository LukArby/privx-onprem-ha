# PrivX Web Access HA 46.0 setup (optional module)

This guide configures Web Access HA with a **PrivX Carrier** and a **PrivX Web Proxy** on separate hosts in production. It is an **optional module**: you only need it if you publish HTTP/HTTPS targets through an isolated browser. The base path (DB, Cores, LB) is in `QUICKSTART.md`.

Scripts: `scripts/40-install-carrier.sh <carrier-config.toml>` and `scripts/41-install-web-proxy.sh <web-proxy-config.toml>` (they read `privx.env`, install the `PRIVX_VERSION` version, apply the firewall and in `prod` refuse to install on the same host or on a Core). Official reference: [Setting up PrivX components](https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components).

> Production rule: a Carrier and a Web Proxy are always deployed as a logical pair, but they **must not be on the same server**. Sharing a host is acceptable for lab/evaluation only. Also, the Web Carrier and Web Proxy must not be installed on the PrivX Cores.
>
> Every Carrier and every Web Proxy must have its own configuration and credentials. Do not copy the same config file to several components.

## 1. Concept

Web Access always needs:

- at least 1 PrivX Carrier;
- at least 1 PrivX Web Proxy;
- a dedicated configuration for each component;
- HTTPS/WSS connectivity from the component to the PrivX endpoint exposed by the Load Balancer.

In HA, PrivX groups the pairs through the **Routing Prefix**. Two pairs with the same Routing Prefix, for example `web1`, are treated as alternatives within the same Web Access cluster.

## 2. Lab or production

| Profile | Choice | Allowed in production |
|---------|--------|-----------------------|
| Minimal lab / evaluation | 1 VM with Carrier + Web Proxy | No |
| HA lab / evaluation | 2 VMs, each with Carrier + Web Proxy | No |
| Production | at least 2 Carriers and at least 2 Web Proxies on separate hosts | Yes |

In production the separation is not just an architectural preference: it segregates the browser/container hosting the user session from the component that applies access control and secret/password injection. So treat as **blocking** any design where the Carrier and the Web Proxy sit on the same machine or on a PrivX Core.

## 3. Recommended production topology

Minimal production-grade HA example:

```text
privx-carrier-01  ->  privx-web-proxy-01
privx-carrier-02  ->  privx-web-proxy-02

Common Routing Prefix: web1
PrivX endpoint: https://privx.example.local, i.e. the Load Balancer in front of the Cores
```

Rules:

- each Carrier is on a dedicated host;
- each Web Proxy is on a dedicated host;
- no Carrier/Web Proxy is installed on the PrivX Cores;
- the Web Proxy address configured in the UI points to the Web Proxy host as seen from its Carrier;
- ports `18080`, `18443`, `18444` on the Web Proxy accept traffic only from the authorized Carriers.

## 4. Creating the configurations in the UI

In the PrivX UI:

1. Go to `Deployment > Web Access Gateways`.
2. Create the first Gateway pair.
3. Set `Routing Prefix = web1`.
4. Download `Carrier Config` and `Proxy Config`.
5. Create or download a second, separate configuration for the second pair.
6. Use `Routing Prefix = web1` again.

Each pair must have its own credentials/config. Do not copy the same config file to several components.

The Web Proxy address configured in the UI must be an IP or DNS name reachable from the Carrier, with no `https://` scheme and no port.

## 5. Carrier 46.0 installation

With the script (recommended):

```bash
sudo scripts/00-prepare-node.sh --hostname privx-carrier-01
sudo scripts/40-install-carrier.sh /root/carrier-config.toml
```

By hand, on each Carrier host (the required container runtime is Docker CE; Podman is allowed by the docs for those migrating from Carrier ≤ 34):

```bash
sudo dnf update -y
sudo dnf install -y dnf-plugins-core firewalld
sudo systemctl enable --now firewalld
sudo dnf config-manager --add-repo=https://download.docker.com/linux/centos/docker-ce.repo
sudo dnf install -y docker-ce
sudo systemctl enable --now docker

sudo rpm --import https://product-repository.ssh.com/info.fi-ssh.com-pubkey.asc
sudo curl https://product-repository.ssh.com/rhel9/ssh-products.repo -o /etc/yum.repos.d/ssh-products.repo
sudo dnf --showduplicates list PrivX-Carrier
sudo dnf install -y 'PrivX-Carrier-46.0*'
```

If the repo exposes a different NEVRA, use the exact 46.0 version. Alternatively, install verified offline 46.0 RPMs.

Copy the file downloaded from the UI:

```bash
sudo cp carrier-config.toml /opt/privx/etc/carrier-config.toml
sudo chown root:root /opt/privx/etc/carrier-config.toml
sudo chmod 600 /opt/privx/etc/carrier-config.toml
```

Finalize:

```bash
sudo /opt/privx/scripts/carrier-postinstall.sh
sudo systemctl enable --now privx-carrier
```

## 6. Web Access firewall

In production, do not put a Load Balancer in front of the Web Proxies and do not expose the Web Proxy ports to users. The correct flow is:

```text
Dedicated Carriers  ->  PrivX Load Balancer 443/tcp
Dedicated Web Proxies -> PrivX Load Balancer 443/tcp
Dedicated Carriers  ->  dedicated Web Proxies 18080/tcp, 18443/tcp, 18444/tcp
Dedicated Web Proxies -> web targets 80/443/custom
```

Practical rules:

| Host where the rule applies | Direction | Source | Destination | Ports | Note |
|-----------------------------|-----------|--------|-------------|-------|------|
| Carrier | Egress | Carrier | PrivX Load Balancer | 443/tcp | Registration and control towards PrivX |
| Carrier | Egress | Carrier | dedicated Web Proxies | 18080, 18443, 18444/tcp | Only to authorized Web Proxies |
| Web Proxy | Ingress | authorized Carriers | Web Proxy | 18080, 18443, 18444/tcp | Do not open to users, LB, Cores or the Internet |
| Web Proxy | Egress | Web Proxy | PrivX Load Balancer | 443/tcp | Registration and control towards PrivX |
| Web Proxy | Egress | Web Proxy | web targets | 80/443/custom | Only targets published in PrivX |

If your firewall policy filters ingress only, the blocking rule to configure is on the Web Proxy: accept `18080`, `18443`, `18444` only from the Carrier IPs. If you filter egress too, also add the outbound Carrier/Web Proxy rules shown in the table.

firewalld example **on the Web Proxy hosts**:

```bash
CARRIER_A="192.0.2.184"
CARRIER_B="192.0.2.185"
for SRC in "$CARRIER_A" "$CARRIER_B"; do
  for PORT in 18080 18443 18444; do
    sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${SRC}/32' port protocol='tcp' port='${PORT}' accept"
  done
done
sudo firewall-cmd --reload
```

Minimal test:

```bash
# From each Carrier to each Web Proxy: must succeed.
nc -vz privx-web-proxy-01 18080
nc -vz privx-web-proxy-01 18443
nc -vz privx-web-proxy-01 18444

# From a user/unauthorized subnet: must fail.
nc -vz privx-web-proxy-01 18080
```

## 7. Web Proxy 46.0 installation

With the script (recommended):

```bash
sudo scripts/00-prepare-node.sh --hostname privx-web-proxy-01
sudo scripts/41-install-web-proxy.sh /root/web-proxy-config.toml
```

By hand, on each Web Proxy host:

```bash
sudo dnf update -y
sudo dnf install -y https://dl.fedoraproject.org/pub/epel/epel-release-latest-9.noarch.rpm
sudo dnf install -y firewalld
sudo systemctl enable --now firewalld

sudo rpm --import https://product-repository.ssh.com/info.fi-ssh.com-pubkey.asc
sudo curl https://product-repository.ssh.com/rhel9/ssh-products.repo -o /etc/yum.repos.d/ssh-products.repo
sudo dnf --showduplicates list PrivX-Web-Proxy
sudo dnf install -y 'PrivX-Web-Proxy-46.0*'
```

Copy the file downloaded from the UI:

```bash
sudo cp web-proxy-config.toml /opt/privx/etc/web-proxy-config.toml
sudo chown root:root /opt/privx/etc/web-proxy-config.toml
sudo chmod 600 /opt/privx/etc/web-proxy-config.toml
```

Finalize:

```bash
sudo /opt/privx/scripts/web-proxy-postinstall.sh
sudo systemctl enable --now privx-web-proxy
```

## 8. Load Balancer and cookie affinity

The Carrier/Web Proxy components must reach PrivX through the Load Balancer's HTTPS endpoint, for example:

```text
https://privx-lab.local
```

If you use the HAProxy in this repo, the affinity cookie is called `route`. If you use a custom Load Balancer with a different cookie name, add it to `known_lb_cookies` in:

- `/opt/privx/etc/carrier-config.toml`
- `/opt/privx/etc/web-proxy-config.toml`

Then restart:

```bash
sudo systemctl restart privx-carrier
sudo systemctl restart privx-web-proxy
```

## 9. Verification

In the UI:

1. Go to `Monitoring > Status`.
2. Check that the Carrier and Web Proxy are registered.
3. Create an HTTP/HTTPS target.
4. Open a Web Access session and check that it is recorded.

From a shell:

```bash
systemctl status privx-carrier --no-pager
systemctl status privx-web-proxy --no-pager
journalctl -u privx-carrier -n 100 --no-pager
journalctl -u privx-web-proxy -n 100 --no-pager
rpm -qa | sort | egrep 'PrivX-Carrier|PrivX-Web-Proxy|privx'
```

## 10. Operational notes

- Do not install the Carrier and the Web Proxy on the same host in production. The same host is for lab/evaluation only.
- Do not install a Carrier or a Web Proxy on the PrivX Cores.
- Do not use an external Load Balancer in front of the Web Proxies just to balance Web Access: logical balancing happens through the Routing Prefix in PrivX.
- The Load Balancer in front of the Cores remains mandatory in HA.
- For PrivX components in HA, HTTPS traffic towards the Cores must use the affinity cookie.
- If a Web Access Gateway goes down, active sessions on that pair may be interrupted; new sessions move to the available pairs.
- Monitor the Carrier's container/runtime, the Web Proxy status, disk space and certificates.
- After a change of the LB/Core certificate (`scripts/60-core-tls-cert.sh`) the components must be redeployed with new configs (official docs, "Redeploy Components").
- Logs: `/var/log/privx/privx-carrier.log`, `/var/log/privx/privx-web-proxy.log`.

## 11. Notes specific to PrivX 46.0

**Upgrade Carriers and Web Proxies together**, after the Cores. Before upgrading a Carrier, check that the host has enough free disk space (typically under `/var`) for the package and the browser image: web sessions do not start if the image does not fit.

**Sizing**: PrivX 45 raised the CPU, memory and audit-storage requirements for RDP and Web connections; see [Resource requirements for RDP and Web connections](https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components/resource-requirements-for-rdp-and-web-connections).

**Known issue — Carrier/Web Proxy configs are not migrated during an upgrade (PX-1835)**: the Extender, Carrier and Web Proxy configurations are not migrated automatically during an upgrade. After upgrading, check the config files and update them by hand if needed. See the official guide: [Merging changes on Extender/Carrier/WebProxy upgrade](https://privx.docs.ssh.com/v46/docs/knowledge-base/merging-changes-on-extendercarrierwebproxy-upgrade).
