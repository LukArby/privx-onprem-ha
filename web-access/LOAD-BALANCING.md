# Load balancing Carriers and Web Proxies (Web Access module)

PrivX does not balance Carriers and Web Proxies by placing a Load Balancer in front of them. Balancing happens through the **Routing Prefix** in the Web Access Gateway configuration.

> Production: a Carrier and a Web Proxy are a logical pair, but they must run on separate hosts. Do not install them on the same server and do not install them on the PrivX Cores. Sharing a host is for labs/evaluation only.

## Rule of thumb

For an HA pair:

```text
Gateway A: Routing Prefix = web1
Gateway B: Routing Prefix = web1
```

PrivX picks among the available pairs that share the same Routing Prefix.

## What the Load Balancer must do

The Load Balancer sits in front of the **PrivX Cores**, not in front of the Web Proxies.

It must provide:

- HTTPS `443` with an affinity cookie towards the Cores;
- round-robin across the HTTPS backends;
- a health check on `/monitor-service/api/v1/instance/status`;
- TCP passthrough for native traffic;
- port `80` handling that is compatible with redirects and the Windows CRL;
- verified backend TLS in production.

With the HAProxy example in this repo, the affinity cookie is called `route`.

## Separate configs and separate hosts

Each Carrier and each Web Proxy must use its own config downloaded from the UI. Do not share one file between different pairs.

Minimal production topology:

```text
privx-carrier-01  ->  privx-web-proxy-01
privx-carrier-02  ->  privx-web-proxy-02
```

Ports `18080`, `18443` and `18444` on the Web Proxies must be open only to the authorized Carriers.

Paths:

```text
/opt/privx/etc/carrier-config.toml
/opt/privx/etc/web-proxy-config.toml
```

## Custom affinity cookie

If your Load Balancer uses a cookie other than `route`, add it to `known_lb_cookies` in the Carrier/Web Proxy configs and restart the services.

## Common mistakes

- Carrier and Web Proxy installed on the same host in production: acceptable for evaluation/lab only.
- Carriers/Web Proxies installed on the PrivX Cores: not allowed.
- A different Routing Prefix on Gateway A and Gateway B: there is no logical HA.
- The same config file copied to several components: duplicated credentials and confused state.
- An HTTPS Load Balancer without an affinity cookie: unstable components in HA.
- A non-round-robin algorithm on 443 when using multi-Core Carriers/Web Proxies.
- A Web Proxy address configured as `https://host:port`: it must be an IP or DNS name only, with no scheme and no port.
- The Web Proxy firewall open to everyone on ports `18080`, `18443` and `18444` instead of to the Carriers only.
- The HAProxy backend towards the Cores left on `verify none` in production.
