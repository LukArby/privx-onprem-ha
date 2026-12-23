# HAProxy Load Balancer setup for PrivX 46.0

What `scripts/30-install-lb.sh` does and how to complete Load Balancer HA. Operational path: `QUICKSTART.md`, step 6.

Official reference: [Example HAProxy configuration](https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/example-haproxy-configuration) (tested by SSH.COM on Rocky 9.5 + HAProxy 3.4; the template only uses directives that also work on the HAProxy 2.4/2.8 packaged by RHEL/Rocky 9) and [HA deployment](https://privx.docs.ssh.com/v46/docs/deployment/high-availability-deployment/privx-high-availability-deployment): HTTPS termination, sticky sessions mandatory for Extender/Carrier/Web Proxy, round-robin (not least-connections), health check on `https://<lb>/monitor-service/api/v1/instance/status`, TCP load balancing for native SSH/RDP.

## 1. Files

| File | Use |
|------|-----|
| `haproxy-production.cfg.template` | **source**: placeholders `__PRIVX_FQDN__`, `__CORE_01_HOST__`, `__CORE_02_HOST__`, `__LB_CERT_PEM__`, `__CORE_CA_PEM__` |
| `haproxy-production.cfg` | example already rendered with the lab values (for reading/CI; do not copy it to prod) |
| `haproxy-lab-original.cfg` | historical official example with `verify none`, reference only |

Differences from the official example (all towards "production"): 443 backend with `verify required` + CA and `verifyhost` = public FQDN; 1h timeout on native TCP and `timeout tunnel 1h` for the UI websockets (the official example uses 1m: an idle web terminal or native RDP session would be closed after 1 min); TCP keepalive; TLS ≥ 1.2 on the frontend (the official example enforces TLS 1.3: raise it if all clients and components support it); stats socket `/var/lib/haproxy/stats` with `level admin`; logging through the rsyslog socket in the chroot (`/etc/rsyslog.d/99-haproxy.conf` written by the script).

The 20080 bind does **not** use `accept-proxy` (as in the official example): PROXY protocol v2 is only sent towards the Cores with `send-proxy-v2`.

## 2. What `30-install-lb.sh` does

| Step | Action |
|-------|--------|
| 1 | `haproxy`, `policycoreutils-python-utils`, baseline |
| 2 | frontend PEM `LB_CERT_PEM` = cert + chain + key (`--lb-cert/--lb-key/--lb-chain`); self-signed for `PRIVX_FQDN` in a lab |
| 3 | Core trust `CORE_CA_PEM`: `--core-ca` (corporate CA), or pinning of the Cores' current nginx certs (`--pin-core-certs` / `CORE_TLS_TRUST_MODE=pin`, lab); checks that the Cores' SAN contains `PRIVX_FQDN` |
| 4 | template render → `/etc/haproxy/haproxy.cfg` (previous one backed up), `haproxy -c` |
| 5 | SELinux `http_port_t` on 1080/2222/2322/3389/8443/20080, `haproxy_connect_any`; firewalld by source from `ADMIN_SUBNETS`/`USER_SUBNETS`/`LB_EXTRA_PORTS`, 443+2322 from the Extenders, 443 from Carriers/Web Proxies |
| 6 | enable/reload, local health check |

## 3. Certificates

Frontend: a certificate for the public FQDN issued by a CA the clients trust (browsers, Carriers, Web Proxies, Extenders). Do not use `.local` in production.

Backend: `verify required` needs the Cores' nginx certs to be signed by a CA the LB knows **and** to contain `PRIVX_FQDN` in the SAN (`postinstall.sh` sets it through `PRIVX_DNS_NAMES`). Procedure: `scripts/60-core-tls-cert.sh` on each Core, then `30-install-lb.sh --core-ca ca-chain.pem`.

If the Cores have self-signed certs (lab), pinning puts both `nginx.crt` files into `privx-core-ca.pem`: it works with `verify required` but must be redone whenever a Core regenerates its certificate (`30-install-lb.sh --pin-core-certs`).

## 4. Manual installation (without the script)

```bash
sudo dnf install -y haproxy policycoreutils-python-utils
sudo mkdir -p /etc/haproxy/certs && sudo chmod 700 /etc/haproxy/certs
sudo cp privx-lb.pem /etc/haproxy/certs/ && sudo chmod 600 /etc/haproxy/certs/privx-lb.pem
sudo cp privx-core-ca.pem /etc/haproxy/certs/
sed -e 's|__PRIVX_VERSION__|46.0|g' -e 's|__PRIVX_FQDN__|privx.example.com|g' \
    -e 's|__CORE_01_HOST__|privx-core-01|g' -e 's|__CORE_02_HOST__|privx-core-02|g' \
    -e 's|__LB_CERT_PEM__|/etc/haproxy/certs/privx-lb.pem|g' -e 's|__CORE_CA_PEM__|/etc/haproxy/certs/privx-core-ca.pem|g' \
    haproxy-production.cfg.template | sudo tee /etc/haproxy/haproxy.cfg >/dev/null
for P in 1080 2222 2322 3389 8443 20080; do sudo semanage port -a -t http_port_t -p tcp $P || true; done
sudo haproxy -c -f /etc/haproxy/haproxy.cfg && sudo systemctl enable --now haproxy
```

## 5. Firewall

Production: restrict by source (`production/FIREWALL-MATRIX.md`). 443 from users/admins/components; 2222/1080/3389 only from the authorized client subnets; 2322 only from the Extenders; 20080 only where the API Proxy is needed; 8443 only if client-certificate auth is enabled; 80 only if redirects or the Windows CRL are needed.

## 6. Tests

```bash
scripts/smoke-test.sh
curl -sk https://<PRIVX_FQDN>/monitor-service/api/v1/instance/status
curl -skI https://<PRIVX_FQDN>/ | grep -i set-cookie      # route cookie
echo 'show stat' | sudo socat /var/lib/haproxy/stats - | cut -d, -f1,2,18 | column -s, -t
```

Minimal failover test: isolate Core 01, verify login and an SSH/RDP session, restore it, then repeat with Core 02.

## 7. Logs

Send the HAProxy logs to syslog/SIEM. On RHEL/Rocky: `/etc/rsyslog.d/99-haproxy.conf` with `$AddUnixListenSocket /var/lib/haproxy/dev/log` and the rule `:programname, startswith, "haproxy"` (example in the official config).

## 8. Second Load Balancer and VIP (production)

Install the second LB with the same script (same `privx.env`, same certificates). Then keepalived on both:

```bash
sudo dnf install -y keepalived
sudo tee /etc/keepalived/keepalived.conf >/dev/null <<'EOF'
vrrp_script chk_haproxy {
    script "/usr/bin/systemctl is-active --quiet haproxy"
    interval 2
    weight -20
}
vrrp_instance PRIVX_VIP {
    state MASTER            # BACKUP on the second node
    interface eth0          # the real interface
    virtual_router_id 51
    priority 150            # 100 on the second node
    advert_int 1
    authentication { auth_type PASS  auth_pass <share-over-a-secure-channel> }
    virtual_ipaddress { 192.0.2.190/24 }   # = LB_VIP in privx.env
    track_script { chk_haproxy }
}
EOF
sudo setsebool -P haproxy_connect_any 1
sudo sysctl -w net.ipv4.ip_nonlocal_bind=1 && echo 'net.ipv4.ip_nonlocal_bind=1' | sudo tee /etc/sysctl.d/90-keepalived.conf
sudo firewall-cmd --permanent --add-rich-rule='rule protocol value="vrrp" accept' && sudo firewall-cmd --reload
sudo systemctl enable --now keepalived
```

`PRIVX_FQDN` must resolve to the VIP; `PRIVX_NUM_TRUSTED_LB` stays `1` (only one LB is active at a time). Test: power off the MASTER, the VIP moves to the BACKUP within a few seconds, and sessions carried by the `route` cookie continue on the same Core. Alternatively: an enterprise LB (F5/NetScaler) with the same rules (HTTP mode + cookie + round-robin on 443, TCP passthrough on the native ports).

## 9. Production notes

- Keep the cookie name `route`: Carriers, Web Proxies and Extenders recognize it without `known_lb_cookies`.
- Never use `verify none` towards the Cores in production without a formal exception.
- Never blindly redirect port 80 without testing the Windows CRL.
- Monitor the health check, `scur` vs `maxconn`, 4xx/5xx and `rtime` (`production/MONITORING.md`).
- Official limitation: with native SSH/RDP clients the PrivX audit records the LB's IP, not the client's.
