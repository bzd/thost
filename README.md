# thost

**Tunneled local web hosting** — self-hosted FastAPI apps on Linux (Raspberry Pi–friendly)
behind nginx, with optional Cloudflare Tunnel ingress (no router port-forwarding).

Each app runs as its own system user, guarded by fail2ban. Apps can be:

- **LAN-only** — reachable on the local network at `http://<machine-ip>:<port>/` (no domain needed), or
- **Public** — exposed to the Internet through a Cloudflare Tunnel, with Cloudflare WAF in front.

## Workflow

```bash
git clone https://github.com/bzd/thost.git thost && cd thost
chmod +x scripts/*.sh

./scripts/install.sh                       # 1. base framework (once per host)
./scripts/install-app.sh mysite            # 2a. a LAN-only app
./scripts/install-app.sh blog example.com  # 2b. a public app (one or more domains)
```

A new slug is **scaffolded** automatically (generic FastAPI app + nginx site + registry entry),
then installed. Edit `apps/<slug>/` to build the real app and re-run `install-app.sh <slug>`.

## Stack

- **App:** Python / FastAPI via uvicorn (one app + system user + venv per slug)
- **Proxy:** nginx (rate limiting, access logs, real-IP)
- **Security:** fail2ban (per-app jails) + optional Telegram alerts; Cloudflare WAF for public apps
- **Ingress (optional):** Cloudflare Tunnel (`cloudflared`) - one shared tunnel serves all public apps

## Repository layout

```
scripts/        install.sh, install-app.sh, uninstall.sh, attach-domain.sh, notify helpers
config/         nginx, fail2ban, cloudflared, systemd + scaffold templates
config/apps/    per-app registry (*.meta) - created by install-app.sh, gitignored
apps/           per-app FastAPI code - created by install-app.sh, gitignored
docs/           new-domain-cookbook.md (publishing a public app)
PROJECT_DEFINITION.md
```

The repo ships **no concrete apps**. `install-app.sh` scaffolds them on the host; per-app files
(`.meta`, `.hosts`, `apps/<slug>/`, nginx site configs) are listed in `.gitignore` and stay local.

## Common commands

```bash
./scripts/install-app.sh --list       # registered apps (local .meta files)
./scripts/install-app.sh -h           # usage
./scripts/uninstall.sh --list         # apps installed on this host
./scripts/uninstall.sh --app <slug> [--purge-user] [--purge-files]
./scripts/uninstall.sh --all          # full teardown back to a fresh host
./scripts/verify-fail2ban.sh          # test fail2ban -> Telegram alert pipeline
```

## Publishing a public app

After `install-app.sh <slug> <domain>`, finish the Cloudflare side (tunnel ingress, DNS, WAF)
following [docs/new-domain-cookbook.md](docs/new-domain-cookbook.md).

## Runtime

Scripts sync the checkout to `/usr/local/thost` (overridable via `INSTALL_ROOT`) and run
apps from there. Framework syncs leave the entire `apps/` directory untouched; installing
an app syncs only that app's source, preserving its virtual environment. `install-app.sh`
requires the app entrypoint and requirements file in the checkout, then checks the app's
`/health` endpoint before reporting success. Apps never run as your admin/login user.

Host config also uses the `thost` name: `/etc/thost/telegram/`, `/usr/local/bin/thost-telegram-notify.sh`,
nginx `thost-rate-limit.conf`, fail2ban `thost.conf` / `thost-<slug>.conf`.
