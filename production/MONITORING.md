# PrivX 46.0 - Production monitoring and alerting

This guide defines the minimum endpoints, metrics and alerts to configure before go-live.

> Adapt it to your SIEM, Prometheus, Zabbix, Datadog or whatever tool you use.

## 1. Health check endpoints

| Component | Endpoint / check | Method | Suggested interval |
|-----------|------------------|--------|--------------------|
| PrivX Core through the LB | `https://<LB_FQDN>/monitor-service/api/v1/instance/status` | HTTP GET, expect 200 | 30s |
| PrivX Core direct (from the LB/monitoring, not from clients) | `https://<CORE_IP>/status.html` | HTTP GET | 60s |
| Core preflight | `scripts/preflight-check.sh` (exit 0 = OK) | CLI | daily |
| Smoke test through the LB | `scripts/smoke-test.sh` | CLI | after every change |
| HAProxy stats | `/var/lib/haproxy/stats`, or the stats page if enabled | Socket / HTTP | 30s |
| PostgreSQL | `pg_isready -h <DB_HOST> -p 5432` | CLI | 30s |
| Audit NFS/NAS | `df /var/privx/audit` + write test | CLI | 60s |
| Carrier | `systemctl is-active privx-carrier` | CLI | 30s |
| Web Proxy | `systemctl is-active privx-web-proxy` | CLI | 30s |

## 2. Key metrics

### PrivX Core

```text
- Failed services:           systemctl list-units --type=service --state=failed | grep privx
- Running microservices:     systemctl list-units --type=service | grep privx | grep running | wc -l
- Resources:                 CPU %, memory %, disk %
- Concurrent sessions:       from the PrivX API /monitor-service if available
```

### PostgreSQL

```text
- Active connections:        SELECT count(*) FROM pg_stat_activity;
- Connections vs max:        SELECT count(*) FROM pg_stat_activity; vs SHOW max_connections;
- Database size:             SELECT pg_database_size('privx');
- Replica lag (if HA):       SELECT EXTRACT(EPOCH FROM replay_lag) FROM pg_stat_replication;
- Slow queries:              pg_stat_statements or log_min_duration_statement
- Last backup:               timestamp of the most recent dump/snapshot
- Core backup:               most recent file in /var/backups/privx/*.tar.gz (scripts/90-backup-core.sh)
```

### HAProxy

```text
- Backend health:            haproxy stats per backend (UP/DOWN)
- Active sessions:           scur (current sessions) per frontend
- Connection saturation:     scur vs maxconn
- 4xx/5xx errors:            hrsp_4xx, hrsp_5xx per backend
- Response time:             rtime (response time) per backend
```

### Audit storage

```text
- Used space:                du -sh /var/privx/audit
- Available space:           df -BG /var/privx/audit
- Daily growth:              daily du delta
- Oldest file:               find /var/privx/audit -type f -printf '%T+ %p\n' | sort | head
```

### Certificates

```text
- LB cert expiry:            openssl x509 -enddate -noout -in /etc/haproxy/certs/privx-lb.pem
- Core cert expiry:          openssl x509 -enddate -noout -in /etc/nginx/ssl/nginx.crt   # official path
- DB CA expiry:              openssl x509 -enddate -noout -in /opt/privx/etc/privx-db-trust-anchor.pem
- DB cert expiry:            openssl x509 -enddate -noout -in /var/lib/pgsql/16/data/server.crt
```

## 3. Minimum alerts

| Severity | Condition | Action |
|----------|-----------|--------|
| **CRITICAL** | PrivX health check not returning 200 for > 2 minutes | Immediate escalation |
| **CRITICAL** | PostgreSQL unreachable | Immediate escalation |
| **CRITICAL** | A PrivX service in failed state | Investigate and restart |
| **CRITICAL** | Root/audit disk space < 5% | Immediate action |
| **HIGH** | Certificate expiring in < 14 days | Plan an urgent renewal |
| **HIGH** | DB backup not run for > 25 hours | Check the backup job |
| **HIGH** | DB replica lag > 60 seconds | Investigate DB HA |
| **HIGH** | HAProxy backend DOWN | Check the Core or the network |
| **MEDIUM** | Certificate expiring in < 30 days | Plan the renewal |
| **MEDIUM** | DB connections > 80% of max_connections | Consider raising the limit, or look for a connection leak |
| **MEDIUM** | Audit space > 80% | Review retention/cleanup |
| **MEDIUM** | HAProxy 5xx errors > 10/min | Investigate the backend |
| **LOW** | NTP not synchronized | Check chronyd |
| **LOW** | Firewalld not active | Check the policy |

## 4. Prometheus example (pseudocode)

If you use Prometheus + node_exporter + blackbox_exporter:

```yaml
# blackbox.yml - PrivX health probe
modules:
  privx_health:
    prober: http
    timeout: 10s
    http:
      valid_http_versions: ["HTTP/1.1", "HTTP/2.0"]
      valid_status_codes: [200]
      tls_config:
        insecure_skip_verify: false

# prometheus.yml - scrape config
scrape_configs:
  - job_name: 'privx-health'
    metrics_path: /probe
    params:
      module: [privx_health]
      target: ['https://privx.example.local/monitor-service/api/v1/instance/status']
    static_configs:
      - targets: ['blackbox-exporter:9115']

# alert rule
groups:
  - name: privx
    rules:
      - alert: PrivXHealthCheckDown
        expr: probe_success{job="privx-health"} == 0
        for: 2m
        labels:
          severity: critical
        annotations:
          summary: "PrivX health check failed"

      - alert: PrivXCertExpiringSoon
        expr: probe_ssl_earliest_cert_expiry - time() < 86400 * 14
        for: 1h
        labels:
          severity: high
        annotations:
          summary: "PrivX certificate expires in less than 14 days"
```

## 5. Alert runbook

For every critical alert, document:

```text
Alert:              <name>
Component:          <Core / DB / LB / Carrier / Web Proxy>
First check:        <command or URL>
Owner:              <team/person>
Escalation:         <contact>
Expected recovery:  <time>
Procedure:          <runbook link or steps>
```

## 6. Suggested dashboards

| Dashboard | Contents |
|-----------|----------|
| PrivX overview | Health check, active sessions, errors, uptime |
| PostgreSQL | Connections, DB size, replica lag, slow queries |
| HAProxy | Frontend/backend status, sessions, errors, response times |
| Infrastructure | CPU, memory, disk, network per node |
| Certificates | Expiry of every certificate with a countdown |
