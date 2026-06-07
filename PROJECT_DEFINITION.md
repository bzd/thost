# PROJECT DEFINITION — thost

Tunneled local web hosting.

## Purpose

`thost` turns a single Linux box (such as a Raspberry Pi or any small server) into a
safe host for lightweight web apps. Each app is an independent FastAPI service behind nginx,
running as its own unprivileged system user. Apps may be:

- **LAN-only** - served on the local network at `http://<machine-ip>:<port>/`, or
- **Public** - exposed to the Internet only through a Cloudflare Tunnel (`cloudflared`), with no
  home-router port forwards and Cloudflare WAF at the edge.

Continuous monitoring (nginx logs + fail2ban) detects suspicious traffic, optionally notifies the
operator via Telegram, and automatically blocks offending clients on the host.

## Goals

1. Serve HTTP traffic from a locally controlled Linux host; the host is the web server.
2. For public apps, inbound traffic reaches the host **only** through Cloudflare Tunnel - no
   direct exposure of the home IP and no router port forwards.
3. Make a domain optional: an app can be reachable on the LAN by IP alone.
4. Continuous monitoring of inbound traffic:
   - **Detection:** Cloudflare WAF / analytics (public apps); nginx access logs; fail2ban.
   - **Notification:** operator alerted via Telegram when fail2ban bans a client.
5. Automatically block suspicious clients on the host (fail2ban / iptables).
6. Harden the host and app stack against common takeover vectors: bot spam, auth brute force,
   and path scanning.
7. Be reusable: clone, run `install.sh`, then `install-app.sh <slug>` for each app - no
   per-deployment edits to the scripts.

## Non-Goals

- Exposing other LAN devices to the Internet.
- High-traffic or production-scale hosting (this targets light HTTP traffic).
- Coupling to any specific domain, hostname, or operator identity.

## Architecture

```mermaid
flowchart LR
  subgraph public [Public app]
    Internet --> Cloudflare --> Tunnel["cloudflared"] --> Nginx80["nginx :80 server_name"] --> AppA["FastAPI app"]
  end
  subgraph lan [LAN-only app]
    Client["LAN client"] --> NginxLan["nginx :LAN_PORT"] --> AppB["FastAPI app"]
  end
  F2B["fail2ban"] -.reads logs.-> Nginx80
  F2B -.reads logs.-> NginxLan
```

- **Public ingress:** Cloudflare Tunnel makes an outbound connection from the host to Cloudflare;
  no inbound router port is needed. One shared tunnel serves all public apps via hostname routing.
  The tunnel's CLI name is just a label; runtime identity is the tunnel UUID in
  `/etc/cloudflared/config.yml`.
- **On the host:** `cloudflared` (public) or the LAN itself reaches nginx, which routes by
  `server_name` (public) or by dedicated port (LAN) to each app's local uvicorn port. Apps share
  no code or data.
- **At Cloudflare:** WAF and firewall rules are the first line of defense for public apps.
- **On the LAN (optional):** a LAN firewall can isolate the host on its own segment.

## Decisions

- App stack: Python / FastAPI via uvicorn (one app, user, and venv per slug).
- Reverse proxy: nginx (rate limiting, access logs, real-IP restoration).
- Public ingress: Cloudflare Tunnel (`cloudflared`); edge security via Cloudflare WAF.
- Auto-block: fail2ban / iptables on the host as the second line.
- Alerts: Telegram bot (one shared `notify.env`; messages include the app slug).
- App identity: dedicated unprivileged system user per app (`useradd -r`, no login shell).
- Runtime install path: `/usr/local/thost` (override with `INSTALL_ROOT`).
- Admin/deploy: an admin user runs the install scripts with `sudo`; apps never run as that user.
- Secrets are never committed to the repository.

## Deployment layout

- `/usr/local/thost/` - runtime install (FastAPI apps, venvs, repo configs). App
  subdirectories are owned by each service user.
- `/etc/thost/telegram/notify.env` - master Telegram bot token + chat ID (all apps).
- `/usr/local/bin/thost-telegram-notify.sh` - fail2ban notify helper.
- `/etc/nginx/`, `/etc/systemd/`, `/etc/fail2ban/`, `/etc/cloudflared/` - system configs rendered
  from repo templates by the install scripts.

### Service identities

Each app runs as its own unprivileged system user; nginx proxies to localhost ports. Infrastructure
daemons keep their own identities: nginx (`www-data`), `cloudflared` (package user), fail2ban (root).
The admin/login user is for SSH, git, and deploy scripts only - never the runtime owner of an app.

### Telegram alerting (shared)

One file on the host: `/etc/thost/telegram/notify.env` (`TELEGRAM_BOT_TOKEN`,
`TELEGRAM_CHAT_ID`); template `config/telegram/notify.env.example`. All fail2ban jails use it, and
alert messages include the app slug so you know which site triggered the ban. `thost-telegram-notify.sh`
defaults to this file; set `TELEGRAM_ENV_FILE` only to override.

## Host requirements

- A Debian/Ubuntu-based Linux host (e.g. Raspberry Pi OS) with `apt`.
- `sudo` access for the admin user; outbound Internet for package and `cloudflared` installs.
- `install.sh` installs the rest (nginx, fail2ban, `cloudflared`, Python venv tooling).
- Public apps additionally require a domain whose DNS zone is in your Cloudflare account.

## Monitoring

- **First line (Cloudflare, public apps):** WAF managed rules, custom firewall rules, rate limiting.
- **Reverse proxy:** nginx with structured access logs and `limit_req` rate limiting.
- **Second line (host):** fail2ban with separate jails per offense type:
  - 404 storms (path / exploit scanning)
  - 401/403 bursts (auth probing)
  - rate-limit violations (nginx `limit_req`)
- **Alerting:** fail2ban posts to Telegram via `notify.env`.

**fail2ban defaults (conservative start):**

- Path scanning - nginx 404 storms: maxretry 20, findtime 10m, bantime 1h
- Auth probing - nginx 401/403 bursts: maxretry 5, findtime 10m, bantime 24h
- Rate limit - nginx `limit_req` violations: maxretry 10, findtime 1m, bantime 1h

**Prerequisite:** nginx must restore the real client IP for public apps (`CF-Connecting-IP` /
`real_ip`), or fail2ban may ban Cloudflare edge IPs instead of the offending client.

**Telegram setup:**

1. Install Telegram and message [@BotFather](https://t.me/BotFather); `/newbot`, save the bot token (secret).
2. Start a chat with your bot (or create a group/channel).
3. Get your chat ID with `scripts/get-telegram-chat-id.sh`.
4. Store the token and chat ID once in `/etc/thost/telegram/notify.env`.

## Security / Threat Model

In-scope threats: bot spam and form abuse, authentication brute force, path/exploit scanning
(404 storms, common vulnerability paths), and resource exhaustion via high request volume.

fail2ban triggers map to the jail thresholds above. App-specific jails (e.g. POST floods) are added
when an app defines those endpoints. Secrets are never committed to the repository.

## Success Criteria

- A LAN-only app installs with `install-app.sh <slug>` and responds at `http://<machine-ip>:<port>/`.
- A public app installs with `install-app.sh <slug> <domain>` and, after the Cloudflare steps, is
  reachable over HTTPS via the tunnel with no router port forward.
- fail2ban triggers on a simulated scan/probe and the operator receives a Telegram alert.
- `uninstall.sh --all` returns the host to a pre-install state.

## Deliverables

- `PROJECT_DEFINITION.md` (this file) and `docs/new-domain-cookbook.md`.
- `config/` - nginx, fail2ban, cloudflared, systemd, and scaffold templates; app registry
  `config/apps/*.meta`; domain-mode `config/domains/*.hosts` (created by `install-app.sh`).
- `scripts/` - `install.sh`, `install-app.sh`, `uninstall.sh`, `attach-domain.sh`, Telegram helpers.
- FastAPI apps under `apps/<slug>/`, scaffolded by `install-app.sh`.
