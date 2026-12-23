# Contributing

## Rules

1. **Never commit secrets**: certificates, private keys, passwords and `.env` files must not end up in the repo. `.gitignore` covers the most common patterns, but always check with `git diff --staged` before committing.

2. **Branches and pull requests**: work on a dedicated branch and open a pull request. Do not push directly to `main`.

3. **Documentation format**: use standard Markdown. Keep the lab/production structure separate.

4. **HAProxy config**: edit only `haproxy-production.cfg.template`, then regenerate the example `haproxy-production.cfg` (command in `load-balancer/setup-load-balancer.md`, section 4, with the lab values). `validate-docs.sh` checks that the two files match. `haproxy-lab-original.cfg` is kept for reference and must not be edited.

5. **Validation**: before pushing, run `scripts/validate-docs.sh` (it needs `shellcheck` for the full check) and make sure the CI pipeline passes.

6. **Example IPs**: always use the `192.0.2.18x` documentation IPs and the `privx-lab.local` FQDN as placeholders. Do not put real production IPs in the repo.

7. **Scripts**: every script reads only `privx.env` through `scripts/lib/common.sh`; no hard-coded values, no interactive prompts, idempotent (safe to re-run), `set -euo pipefail`, shellcheck clean at warning level.

## Repository layout

```text
README.md                              # Overview, version status, layout
QUICKSTART.md                          # Step-by-step guide for newcomers
privx.env.example                      # The only variables file (copy to privx.env)
scripts/                               # Per-role install scripts + validation
scripts/lib/common.sh                  # Shared functions
core/                                  # PrivX Core HA guide
database/                              # PostgreSQL guide
load-balancer/                         # HAProxy template, rendered example, LB guide
web-access/                            # Web Access module (Carrier + Web Proxy)
extender/                              # Extender module
production/                            # Checklist, firewall, backup/DR, pinning, monitoring, changelog
docs/images/                           # Architecture diagrams
```

## Contact

For questions, open an issue on this repository.
