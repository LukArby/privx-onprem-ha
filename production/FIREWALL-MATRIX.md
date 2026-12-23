# PrivX 46.0 - Firewall matrix for test and production

This matrix replaces the lab model of "open the port and move on". The same document is used for test/pre-production and production: in test it validates the end-to-end flows; in production it is the basis for restrictive firewall changes with owner, source, destination, port, positive test and negative test.

Operating assumption: default-deny firewall. Ingress rules always apply on the destination. Egress rules are mandatory only if the environment filters outbound traffic too.

## Official PrivX v46 sources used

This matrix was checked against the official PrivX v46 documentation. The PrivX application ports come from these pages:

| Area | Official source | Use in the matrix |
|------|-----------------|-------------------|
| HA, access through the Load Balancer, sticky sessions, no direct access to the Cores | https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/privx-high-availability-deployment | Sections 1, 2, 6, 7 |
| Official HAProxy example and LB/Core ports | https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/example-haproxy-configuration | `80`, `443`, `1080`, `2222`, `2322`, `3389`, `8443`, `20080` |
| Native SSH/RDP | https://privx.docs.ssh.com/v46/docs/deployment/native-clients | `2222`, `3389` |
| Carrier and Web Proxy | https://privx.docs.ssh.com/v46/docs/deployment/setting-up-privx-components/ | Carrier/Web Proxy separation, Carrier -> PrivX `443`, Web Proxy -> PrivX `443`, Carrier -> Web Proxy `18080`, `18443`, `18444` |

Infrastructure ports not specific to PrivX, such as DNS, NTP, SMTP, LDAP, RADIUS, SIEM, backup repository and custom target ports, are included to make the runbook operational in real environments. Validate them with the owners of the respective platforms.

## 0. Usage profiles

| Profile | Goal | Practical rule | Allowed for go-live |
|---------|------|----------------|---------------------|
| Controlled test | Validate the PrivX installation and flows | You may use wider test subnets, but keep source/destination explicit and record the exceptions | No |
| Pre-production | Simulate production | Must use the same ports as production and sources as close to identical as possible | No, but it must anticipate the prod change |
| Production | Deliver the real service | Default deny, minimal sources, no direct access to the Cores from clients, Web Proxies open only to the Carriers | Yes |

Rule: if a port is "Conditional", open it only if the feature is actually enabled. Do not open every port in the matrix "to be safe".

## 1. Ingress to the Load Balancer

| Source | Destination | Port | Use | Status | Note |
|--------|-------------|------|-----|--------|------|
| Authorized user/admin subnets | Load Balancer | 443/tcp | UI, API, Web Access control plane | Mandatory | HTTPS with cookie affinity |
| Authorized users/components | Load Balancer | 80/tcp | HTTPS redirect and Windows CRL | Conditional | No blind redirect without a CRL test |
| Authorized user subnets | Load Balancer | 2222/tcp | SSH Bastion native client | Conditional | Only if native SSH is enabled |
| Authorized user subnets | Load Balancer | 1080/tcp | SSH ProxyCommand/native SSH proxy | Conditional | Only if used |
| Authorized user subnets | Load Balancer | 3389/tcp | Native RDP | Conditional | Restrict to approved subnets |
| Authorized user subnets | Load Balancer | 8443/tcp | Client certificate authentication | Conditional | Only if enabled |
| Authorized Extenders | Load Balancer | 2322/tcp | Extender service SSH listener | Conditional | Only if PrivX Extender is used |
| Authorized components/APIs | Load Balancer | 20080/tcp | API Proxy relay | Conditional | PROXY protocol towards the Cores |

## 2. Load Balancer to the PrivX Cores

| Source | Destination | Port | Use | Status |
|--------|-------------|------|-----|--------|
| Load Balancer | PrivX Core | 80/tcp | HTTP backend, redirect/CRL | Mandatory if port 80 is published |
| Load Balancer | PrivX Core | 443/tcp | UI/API backend | Mandatory |
| Load Balancer | PrivX Core | 2222/tcp | SSH Bastion | Conditional |
| Load Balancer | PrivX Core | 1080/tcp | SSH native proxy | Conditional |
| Load Balancer | PrivX Core | 2322/tcp | Extender service SSH listener | Conditional |
| Load Balancer | PrivX Core | 3389/tcp | RDP Bastion | Conditional |
| Load Balancer | PrivX Core | 8443/tcp | Client certificate authentication | Conditional |
| Load Balancer | PrivX Core | 20080/tcp | API Proxy relay | Conditional |

Blocking rule: end clients, Carriers, Web Proxies and Extenders must not reach the Core ports directly if they go through the Load Balancer.

## 3. PrivX Cores to infrastructure

| Source | Destination | Port | Use | Status | Basis |
|--------|-------------|------|-----|--------|-------|
| PrivX Core | PostgreSQL | 5432/tcp | External database with SSL | Mandatory | PrivX requires an external PostgreSQL in HA; standard PostgreSQL port |
| PrivX Core | DNS resolver | 53/tcp/udp | Name resolution | Mandatory | Environment |
| PrivX Core | NTP | 123/udp | Time synchronization | Mandatory | Environment |
| PrivX Core | SMTP relay | 25/tcp, 465/tcp or 587/tcp | Email notifications | Conditional | Environment |
| PrivX Core | License endpoint or corporate proxy | 443/tcp | Online license | Conditional if not offline | Environment/operational |
| PrivX Core | RPM repository/corporate proxy | 443/tcp | Online installation/upgrade | Conditional if not offline | Environment/operational |

## 4. PrivX Cores to identity providers and directories

Open only the ports for the integrations that are actually enabled.

| Source | Destination | Port | Use | Status | Basis |
|--------|-------------|------|-----|--------|-------|
| PrivX Core | OIDC/SAML IdP | 443/tcp | Federated login, metadata, token endpoint | Conditional | Environment integration |
| PrivX Core | LDAP directory | 389/tcp | Unencrypted LDAP or StartTLS | Conditional | Environment integration |
| PrivX Core | LDAP directory | 636/tcp | LDAPS | Conditional | Environment integration |
| PrivX Core | Active Directory Global Catalog | 3268/tcp or 3269/tcp | Multi-domain lookups | Conditional | Environment integration |
| PrivX Core | RADIUS server | 1812/udp, 1813/udp | RADIUS authentication/accounting | Conditional | Environment integration |
| PrivX Core | SCIM endpoint | 443/tcp | User/host provisioning via SCIM | Conditional | Environment integration |

## 5. PrivX Cores to direct targets

These rules are needed when the Cores reach the targets directly, without an Extender.

| Source | Destination | Port | Use | Status | Basis |
|--------|-------------|------|-----|--------|-------|
| PrivX Core | SSH target | 22/tcp or custom | SSH sessions | Conditional | Target environment |
| PrivX Core | RDP target | 3389/tcp or custom | RDP sessions | Conditional | Target environment |
| PrivX Core | Web target | 80/tcp, 443/tcp or custom | Direct HTTP/HTTPS access | Conditional | Target environment |
| PrivX Core | Database target | DB-specific port | Native database access, if used | Conditional | Target environment |
| PrivX Core | Host onboarding/cloud API/CMDB | 443/tcp or custom | Host import and integrations | Conditional | Environment integration |

## 6. PrivX Extender

Open this section only if Extenders are deployed. Extenders must be dedicated hosts and must expose/reach only what the target subnet they serve requires.

| Source | Destination | Port | Use | Where to apply it |
|--------|-------------|------|-----|-------------------|
| Authorized Extenders | Load Balancer | 443/tcp | Registration and control towards PrivX | Extender egress, if filtered |
| Authorized Extenders | Load Balancer | 2322/tcp | Extender service SSH listener | Extender egress and Load Balancer ingress |
| Authorized Extenders | SSH targets | 22/tcp or custom | SSH sessions through the Extender | Extender egress |
| Authorized Extenders | RDP targets | 3389/tcp or custom | RDP sessions through the Extender | Extender egress |
| Authorized Extenders | Web/API targets | 80/tcp, 443/tcp or custom | Targets reached through the Extender | Extender egress |

Rule: if a target is reached through an Extender, do not also open the PrivX Cores towards that target unless there is an explicit requirement.

## 7. Carriers and Web Proxies

In production, Carriers and Web Proxies must sit on separate, dedicated hosts. Do not install them on the same server and do not install them on the PrivX Cores.

| Source | Destination | Port | Use | Where to apply it |
|--------|-------------|------|-----|-------------------|
| Dedicated Carriers | Load Balancer | 443/tcp | Registration and control towards PrivX | Carrier egress, if filtered |
| Dedicated Web Proxies | Load Balancer | 443/tcp | Registration and control towards PrivX | Web Proxy egress, if filtered |
| Dedicated Carriers | Dedicated Web Proxies | 18080/tcp | Web Proxy service | Web Proxy ingress, Carrier egress if filtered |
| Dedicated Carriers | Dedicated Web Proxies | 18443/tcp | Web Proxy service | Web Proxy ingress, Carrier egress if filtered |
| Dedicated Carriers | Dedicated Web Proxies | 18444/tcp | Web Proxy service | Web Proxy ingress, Carrier egress if filtered |
| Dedicated Web Proxies | Web targets | 80/tcp, 443/tcp or custom | Access to the web targets | Web Proxy egress |

Blocking rule: ports `18080`, `18443`, `18444` on the Web Proxy must be open only from the authorized Carriers. Do not expose them to users, the Load Balancer, the PrivX Cores or the Internet.

## 8. Audit storage, logs and backups

| Source | Destination | Port | Use | Status | Basis |
|--------|-------------|------|-----|--------|-------|
| PrivX Core | Audit NFS/NAS | 2049/tcp or vendor-specific | Shared `/var/privx/audit` | Mandatory if the audit storage is shared over NFS/NAS | PrivX HA requires shared audit storage; the port depends on the storage chosen |
| PrivX Core | Syslog/SIEM | 514/udp, 514/tcp or 6514/tcp | Centralized logs | Conditional | Environment |
| Load Balancer | Syslog/SIEM | 514/udp, 514/tcp or 6514/tcp | Centralized HAProxy logs | Conditional | Environment |
| PrivX Core | Backup repository | 22/tcp, 443/tcp or vendor-specific | Off-node PrivX backup | Mandatory in production | Operational |
| PostgreSQL | Backup repository | 22/tcp, 443/tcp or vendor-specific | Off-node DB backup | Mandatory in production | Operational |
| Monitoring system | PrivX Core / Load Balancer / DB / components | 443/tcp or exporter-specific | Health checks and metrics | Conditional, per tool | Environment/tooling |

Rule: the audit export is restricted to the Cores, with permissions consistent with the `privx` UID/GID; backups and logs must not stay only on the local node.

## 9. firewalld rule templates for production

The scripts `scripts/10-install-db.sh`, `20-install-core.sh`, `30-install-lb.sh` and `41-install-web-proxy.sh` already apply rules 9.2-9.5, reading IPs and subnets from `privx.env`. The templates below are for verification, for external network firewalls, or for hosts managed by hand.

These commands are templates for RHEL/Rocky hosts with `firewalld`. Before using them, replace all variables with the IPs/FQDN of your environment and remove the conditional ports you do not use.

### 9.1 Example variables

```bash
LB_IP="192.0.2.183"
CORE_01_IP="192.0.2.181"
CORE_02_IP="192.0.2.182"
DB_IP="192.0.2.180"
CARRIER_01_IP="192.0.2.184"
CARRIER_02_IP="192.0.2.185"
WEB_PROXY_01_IP="192.0.2.186"
WEB_PROXY_02_IP="192.0.2.187"
EXTENDER_01_IP="192.0.2.190"
ADMIN_SUBNET="198.51.100.0/24"
USER_SUBNET="203.0.113.0/24"
```

### 9.2 Load Balancer - ingress from clients/components

Use this profile on the Load Balancer. In test you may temporarily use wider test subnets; in production use specific subnets.

```bash
# UI/API/Web Access control plane
sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${ADMIN_SUBNET}' port protocol='tcp' port='443' accept"
sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${USER_SUBNET}' port protocol='tcp' port='443' accept"

# Port 80 only if redirect/CRL Windows are needed.
sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${USER_SUBNET}' port protocol='tcp' port='80' accept"

# Native SSH/RDP and client certificate auth: open only if enabled.
for PORT in 1080 2222 3389 8443; do
  sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${USER_SUBNET}' port protocol='tcp' port='${PORT}' accept"
done

# Extender and API Proxy: open only if used.
sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${EXTENDER_01_IP}/32' port protocol='tcp' port='2322' accept"
sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${ADMIN_SUBNET}' port protocol='tcp' port='20080' accept"

sudo firewall-cmd --reload
```

### 9.3 PrivX Core - ingress from the Load Balancer only

Use this profile on every Core. Do not open these ports to end clients.

```bash
for PORT in 80 443 1080 2222 2322 3389 8443 20080; do
  sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${LB_IP}/32' port protocol='tcp' port='${PORT}' accept"
done

sudo firewall-cmd --reload
```

### 9.4 PostgreSQL - ingress from the Cores only

Use this profile on the PostgreSQL database if the host firewall is managed with `firewalld`. Keep `pg_hba.conf` consistent as well.

```bash
for SRC in "$CORE_01_IP" "$CORE_02_IP"; do
  sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${SRC}/32' port protocol='tcp' port='5432' accept"
done

sudo firewall-cmd --reload
```

### 9.5 Web Proxy - ingress from the Carriers only

Use this profile on every Web Proxy. This is a blocking rule for production.

```bash
for SRC in "$CARRIER_01_IP" "$CARRIER_02_IP"; do
  for PORT in 18080 18443 18444; do
    sudo firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${SRC}/32' port protocol='tcp' port='${PORT}' accept"
  done
done

sudo firewall-cmd --reload
```

### 9.6 Carrier and Web Proxy - egress, if filtered

If the environment also filters outbound traffic, allow:

```text
Carrier -> Load Balancer: 443/tcp
Carrier -> Web Proxy: 18080/tcp, 18443/tcp, 18444/tcp
Web Proxy -> Load Balancer: 443/tcp
Web Proxy -> Web targets: 80/tcp, 443/tcp or the published custom ports
```

### 9.7 Extender - if used

If you use a PrivX Extender, allow the Extender to reach the Load Balancer and the targets on its own network.

```text
Extender -> Load Balancer: 443/tcp, 2322/tcp
Extender -> SSH targets: 22/tcp or custom
Extender -> RDP targets: 3389/tcp or custom
Extender -> Web/API targets: 80/tcp, 443/tcp or custom
```

Rule: if a target is reached through an Extender, do not also open the PrivX Cores towards that target unless there is an explicit requirement.

## 10. Tests required for each rule

```text
[ ] Owner of the rule.
[ ] Evidence of source/destination/port.
[ ] Positive test from an authorized source.
[ ] Negative test from an unauthorized source.
[ ] Evidence that the Cores are not directly reachable from end clients.
[ ] Next review date.
```
