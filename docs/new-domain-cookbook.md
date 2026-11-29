# App cookbook

Bring a **new app** online with **thost**. Apps are LAN-only by default; add a domain to
publish one to the Internet through Cloudflare.

**Runtime:** `/usr/local/thost` (override with `INSTALL_ROOT`)
**Ingress:** LAN apps via `http://<machine-ip>:<port>/`; public apps via Cloudflare Tunnel -> nginx -> FastAPI.

---

## Model

Each app has a **slug** (its internal name, system user, systemd unit, fail2ban jail) and a mode:

- **LAN mode** (no domain): nginx listens on a dedicated `LAN_PORT` and proxies to the app's
  internal uvicorn port. No Cloudflare. Reachable on the LAN by IP.
- **Domain mode** (one or more domains): nginx listens on loopback `:80` with `server_name`, then Cloudflare
  Tunnel + DNS + WAF publish it.

The security stack is identical in both modes: nginx rate limiting + access logs, fail2ban jails,
and Telegram alerts.

---

## Step 0 - Base framework (once per host)

```bash
./scripts/install.sh
```

Installs system packages, `cloudflared`, shared nginx (snippets + rate limit) and fail2ban
(filters + action + base jail), and the Telegram notify binary + master `notify.env`.

---

## Step 1 - Telegram (optional, once)

`install.sh` seeds `/etc/thost/telegram/notify.env` from the example and can prompt for the
token/chat ID interactively. To do it manually:

```bash
sudo nano /etc/thost/telegram/notify.env       # TELEGRAM_BOT_TOKEN + TELEGRAM_CHAT_ID
sudo chmod 600 /etc/thost/telegram/notify.env
sudo /usr/local/bin/thost-telegram-notify.sh "notify test"
```

Chat ID helper: `./scripts/get-telegram-chat-id.sh`. Details: [config/telegram/README.md](../config/telegram/README.md).

---

## Step 2 - Install the app

```bash
./scripts/install-app.sh <slug>                  # LAN-only
./scripts/install-app.sh <slug> <domain> [...]   # public (one or more domains)
./scripts/install-app.sh --list
```

A new slug is **scaffolded** (generic FastAPI app + `.meta` + nginx site, plus a `.hosts` file for
domain apps), then installed: system user, venv, nginx site, systemd unit, fail2ban jails. Re-running
with an existing slug reinstalls it.

Scaffolded files (`config/apps/*.meta`, `config/domains/*.hosts`, `apps/<slug>/`, nginx site
configs) are **gitignored** — they live on the host only, not in the public repo.

**Slug convention:** for a domain like `example.com`, use the first label as the slug (`example`).
Pass every public hostname at install time (including `www`):

```bash
./scripts/install-app.sh example example.com www.example.com
```

For one app serving multiple apex domains:

```bash
./scripts/install-app.sh myapp site1.com www.site1.com site2.com www.site2.com
```

Edit `apps/<slug>/` afterward to build the real app and re-run `./scripts/install-app.sh <slug>`.

**Verify a LAN app:**

```bash
curl -s http://127.0.0.1:<LAN_PORT>/health
curl -s http://<machine-ip>:<LAN_PORT>/health      # from another LAN device
systemctl status <slug>
```

**Verify a public app locally (before Cloudflare):**

```bash
curl -s http://127.0.0.1:<APP_PORT>/health
curl -s -H "Host: <domain>" http://127.0.0.1/health
```

LAN-only apps are done here. Public apps continue below.

---

## Step 3 - Cloudflare Tunnel ingress (public apps)

Use **one shared tunnel** for all public apps on this host. Name it after the machine, not a domain
(e.g. `<hostname>-01-cftunnel`). Tunnels cannot be renamed — create a new one if the name is wrong.

```bash
cloudflared tunnel create <hostname>-01-cftunnel
```

Edit `/etc/cloudflared/config.yml`: set `tunnel:` and `credentials-file:` to the new tunnel UUID,
then add **one ingress rule per hostname** above the final `http_status:404` catch-all:

```yaml
  - hostname: example.com
    service: http://127.0.0.1:80
  - hostname: www.example.com
    service: http://127.0.0.1:80
```

Every public hostname must appear in **both** `config.yml` ingress and nginx `server_name`
(via `config/domains/<slug>.hosts`). The `:80` target is always nginx — not uvicorn.

Validate and restart:

```bash
cloudflared tunnel ingress validate
sudo systemctl restart cloudflared
sudo journalctl -u cloudflared -n 20 --no-pager
```

If `systemctl restart cloudflared` times out on the first try, wait a few seconds and retry — the
old connector process may still be shutting down.

First-time tunnel setup: [config/cloudflared/README.md](../config/cloudflared/README.md).

---

## Step 4 - DNS (per zone, per hostname)

**CLI** (when the domain's zone is in the same Cloudflare account as `~/.cloudflared/cert.pem`):

```bash
cloudflared tunnel route dns --overwrite-dns <tunnel-name> example.com
cloudflared tunnel route dns --overwrite-dns <tunnel-name> www.example.com
```

(`-f` is a shorthand for `--overwrite-dns`.)

**Dashboard** (recommended when zones span accounts, or when the CLI misbehaves):

In each domain's zone → DNS → add a **Proxied** (orange cloud) CNAME:

| Name | Target |
|------|--------|
| `@` | `<TUNNEL_ID>.cfargotunnel.com` |
| `www` | `<TUNNEL_ID>.cfargotunnel.com` |

Repeat for every hostname and every zone. `--overwrite-dns` may still fail with "record already
exists" — delete the old CNAME in the dashboard and re-run, or edit it in place.

### DNS pitfalls

| Symptom | Cause | Fix |
|---------|-------|-----|
| CLI prints `Added CNAME example.com.<other-zone>` | Zone not in the `cert.pem` account | Delete the spurious record; add CNAME manually in the **correct** zone |
| Public **522**, local `curl -H Host:` works | Wrong/missing DNS or tunnel ingress | Fix CNAME + ingress; confirm proxied |
| Apex works, `www` fails with NXDOMAIN | `www` CNAME missing in that zone | Add `www` CNAME in the domain's zone (not a parent zone) |
| `nginx: conflicting server name` on install | Stale site from a prior install still in `sites-enabled` | `sudo rm /etc/nginx/sites-enabled/<old>.conf && sudo nginx -t && sudo systemctl reload nginx` |

Verify each hostname resolves before testing in a browser:

```bash
dig +short example.com
dig +short www.example.com
curl -s -H "Host: example.com" http://127.0.0.1/health
curl -s -H "Host: www.example.com" http://127.0.0.1/health
```

---

## Step 5 - Cloudflare WAF (per zone)

In the dashboard, in **that domain's zone** -> Security:

1. Enable the managed WAF (Free rulesets).
2. Add custom security rules (block common probe paths, dotfile requests like `/.env` and `/.git`,
   and a zone rate limit).

---

## Step 6 - Verify from the Internet

```bash
curl -s https://<domain>/health
curl -s https://<domain>/
```

---

## Step 7 - fail2ban + Telegram (optional test)

From a disposable IP (VPN recommended):

```bash
for i in $(seq 1 25); do curl -s -o /dev/null "https://<domain>/nonexistent-$i"; done
```

On the host:

```bash
sudo fail2ban-client status nginx-404-<slug>
```

You should receive a Telegram ban alert tagged with the slug.

---

## Add a hostname to an existing app (reuse infrastructure)

When another domain should share an existing app's port, systemd unit, and logs:

```bash
./scripts/attach-domain.sh <hostname> <slug>
```

Requires a `config/domains/<slug>.hosts` file (domain-mode apps have one). Then add tunnel ingress,
DNS, and WAF for the new hostname. Details: [config/domains/README.md](../config/domains/README.md).

---

## Remove an app / reset the host

```bash
./scripts/uninstall.sh --app <slug> [--purge-user] [--purge-files]   # remove one app
./scripts/uninstall.sh --all [--purge-user] [--purge-files]          # full teardown
```

`--purge-files` also deletes scaffolded repo/runtime files (`.meta`, `.hosts`, `apps/<slug>/`, nginx
site config) so the slug is fully gone. `--purge-user` deletes the app's system user.

---

## Checklist - app complete when

- [ ] LAN: `http://<machine-ip>:<port>/health` responds; or public: `https://<domain>/health` responds
- [ ] systemd `<slug>` active; runs as its dedicated user, not the admin user
- [ ] Public: tunnel ingress + DNS CNAMEs correct; WAF rules applied for that zone
- [ ] fail2ban jails active; Telegram test received

## Operations

- Registry and slugs: [config/apps/README.md](../config/apps/README.md)
- Scaffold templates: [config/templates/README.md](../config/templates/README.md)
