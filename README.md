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

## Contents

- [What you get](#what-you-get)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Adding a stack](#adding-a-stack)
- [How it works](#how-it-works)
- [What this protects, and what it does not](#what-this-protects-and-what-it-does-not)
- [Without a TPM](#without-a-tpm)
- [Recovery](#recovery)
- [Troubleshooting](#troubleshooting)
- [Status](#status)
- [Repository layout](#repository-layout)
- [Validating the repository](#validating-the-repository)
- [License](#license)

## What you get

| | |
| --- | --- |
| **No `.env` files on disk** | Env files live in `/run/privx`, a root-only tmpfs. They are gone at power-off. |
| **TPM-sealed bootstrap credential** | The client secret is encrypted with a key that never leaves the machine's TPM. A copy of the disk cannot open it. |
| **One file per stack** | Adding a stack is a short config file and one `systemctl enable`. No script to copy or edit. |
| **Fails safe** | No TPM, no API, a refused login or an empty export: the previous env file is left as it was and the stack is not recreated. |
| **Nothing in the process list** | The client secret and the access token reach the PrivX CLI through the environment, never as arguments. |

## Requirements

- Linux with systemd 250 or newer (encrypted credentials)
- A TPM 2.0, physical or virtual, with the TPM libraries systemd uses (`libtss2`). A VM that boots with legacy BIOS is fine. See [Without a TPM](#without-a-tpm) if you have none
- [PrivX CLI](https://github.com/SSHcom/privx-cli) in root's `PATH`
- Docker with the Compose v2 plugin
- `curl`
- In PrivX: a machine identity with **Universal Auth** and read-only access to the project

## Quick start

**1. Install**

```bash
git clone https://github.com/LukArby/privx-onprem-ha.git
cd privx-onprem-ha
sudo ./install.sh
```

The installer asks systemd whether a TPM 2.0 is usable (`systemd-creds has-tpm2`) and says which mode it chose. Force the choice with `--tpm` or `--no-tpm`.

**2. Point it at your PrivX**

```bash
sudo nano /etc/privx-env/privx-env.conf
```

Set `PRIVX_API_URL`, `CLIENT_ID` and `PROJECT_ID`. None of the three is a secret.

**3. Seal the client secret**

```bash
sudo privx-env-seal
```

Paste the client secret at the hidden prompt. It is encrypted straight into `/etc/credstore.encrypted/privx-client-secret.cred` and never written in plaintext.

**4. Describe your stack**

```bash
sudo install -m 600 examples/myapp.conf /etc/privx-env/myapp.conf
sudo nano /etc/privx-env/myapp.conf
```

**5. Use the env file in your compose file**

```yaml
services:
  app:
    image: ghcr.io/example/myapp:1.0.0
    env_file:
      - /run/privx/myapp.env
```

**6. Enable it**

```bash
sudo systemctl enable --now privx-env@myapp.service
journalctl -u privx-env@myapp.service -n 20
```

You should see `myapp: wrote /run/privx/myapp.env (N variables)` followed by `myapp: stack started`.

Reboot once to confirm the stack comes back by itself.

## Adding a stack

Create a folder in PrivX, for example `/paperless`, then:

```bash
echo 'COMPOSE_DIR=/opt/stacks/paperless' | sudo tee /etc/privx-env/paperless.conf
sudo chmod 600 /etc/privx-env/paperless.conf
sudo systemctl enable --now privx-env@paperless.service
```

The file name is the stack name, and the PrivX folder defaults to `/<stack>`.

## How it works

<p align="center">
<picture>
<source media="(prefers-color-scheme: dark)" srcset="assets/flow-dark.svg">
<img src="assets/flow-light.svg" alt="Flow: at boot the systemd unit gets the client secret from the TPM, privx-env logs in to PrivX and exports the secrets to a tmpfs env file, then docker compose starts the stack." width="100%">
</picture>
</p>

1. `systemd` hands `privx-env` the client secret through `LoadCredentialEncrypted=`, which the host's TPM decrypts. Hosts without a TPM read a root-only file instead.
2. `privx-env` logs in to PrivX with Universal Auth, passing the credentials through environment variables.
3. It exports the secrets of the configured path as a `dotenv` file to `/run/privx/<stack>.env`. The file is written to a temporary name first and renamed only if the export succeeds and is not empty, so a failed fetch never destroys the previous file.
4. Unless `--no-up` is given, it runs `docker compose up -d --force-recreate` in the stack directory.

Exit codes: `0` success, `1` runtime failure (the unit retries), `2` configuration error (no retry).

## What this protects, and what it does not

**Protects against**

- Secrets in Git history, in backups of the compose directory, or readable by a non-root user on the host.
- A stolen disk or disk image: the sealed credential is useless without that machine's TPM.

**Does not protect against**

- Someone with root on the running host. They can read `/run/privx/` and inspect the containers.
- The containers themselves: Docker stores their environment in its own state, readable through `docker inspect` by root or members of the `docker` group.
- Swap. `/run` is RAM-backed; if the host swaps, pages may reach the swap device. Use encrypted swap or none.
- A compromised PrivX server or machine identity.

Full details: [`production/CHANGELOG-PRODUCTION-HARDENING.md`](production/CHANGELOG-PRODUCTION-HARDENING.md), section "Limitations".

## Without a TPM

```bash
sudo ./install.sh --no-tpm
sudo nano /etc/privx-env/privx-client-secret   # paste the client secret, save
sudo privx-env-seal --no-tpm                   # checks the file and fixes its permissions
```

The plaintext file must be owned by root with mode `600`. The installer verifies both, and the script refuses the file otherwise. This mode is for labs only.

## Recovery

- **Unit failed**: `systemctl status privx-env@myapp.service` and `journalctl -u privx-env@myapp.service -n 30`. The unit retries with a pause up to a limit, then stays failed.
- **After fixing the cause**: `sudo systemctl reset-failed privx-env@myapp.service && sudo systemctl start privx-env@myapp.service`.
- **Rotating the client secret**: generate a new one in PrivX, run `sudo privx-env-seal` again, then restart the stack units.
- **TPM replaced or cleared** (new motherboard, firmware reset): the sealed credential can no longer be decrypted. Seal it again with `sudo privx-env-seal`.

## Troubleshooting

| Symptom | Where to look |
|---------|---------------|
| `login failed` | Wrong `PRIVX_API_URL`, `CLIENT_ID` or client secret; or the host cannot reach PrivX |
| `export failed ... existing file left untouched` | Wrong `PROJECT_ID`, `PRIVX_ENVIRONMENT` or `PRIVX_SECRET_PATH`; or the identity lacks read access |
| `exported no variables` | The path exists but is empty. The previous file was kept |
| `Refusing to source ...` | The configuration file is a symlink, world or group writable, or owned by another user |
| Service never starts | The unit depends on `docker.service` and `network-online.target`; check both |

## Repository layout

```text
bin/privx-env                 fetch secrets, write the env file, start the stack
bin/privx-env-seal            seal the client secret (TPM or plaintext)
systemd/privx-env@.service    template unit, one instance per stack
systemd/privx-env@.service.d/ drop-in that loads the TPM-sealed credential
examples/                     sample configuration and compose file
install.sh, uninstall.sh      install and remove the kit
tests/                        test suite and stubs (no PrivX, Docker or TPM needed)
```

## Validating the repository

```bash
tests/run.sh
```

The CI workflow (`.github/workflows/ci.yml`) runs ShellCheck and the same test suite on every push.

## License

[MIT](LICENSE)
