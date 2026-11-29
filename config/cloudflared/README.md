# /etc/cloudflared

System configuration for **Cloudflare Tunnel** on this host. This directory is used by the `cloudflared` daemon (systemd service) to connect outbound to Cloudflare and forward Internet traffic to nginx.

Cloudflare Tunnel is **optional** — only needed for apps that should be reachable from the Internet. LAN-only apps do not use it.

**No home-router port forward is required.** Traffic path:

```
Internet -> Cloudflare -> cloudflared (this host) -> nginx (loopback :80) -> FastAPI apps
```

Cookbook: `docs/new-domain-cookbook.md` · Repo templates: `config/cloudflared/`

---

## One shared tunnel

This host uses **one** Cloudflare Tunnel for every public site. Create it once:

```bash
cloudflared tunnel create <tunnel-name>
```

**Naming convention:** name the tunnel after the **host machine**, not a domain — e.g.
`<hostname>-01-cftunnel`. The tunnel name is only a CLI label; it does not appear in public DNS.
Locally managed tunnels **cannot be renamed**; create a new tunnel and migrate if the name is wrong.

Every public app uses the **same** tunnel by adding `ingress` hostnames and DNS routes.

- **CLI** uses the name (or UUID) in `tunnel route dns`, `tunnel info`, etc.
- **Service** (`config.yml`) uses the **tunnel UUID** in `tunnel:` and `credentials-file:`.
- **Dashboard** (Zero Trust) shows the connector for locally managed tunnels but does not offer rename/edit.

---

## Files in this directory

- `config.yml` (required) - tunnel ID, credentials path, and ingress rules (which hostnames go to which local service).
- `<TUNNEL_ID>.json` (required) - runtime credentials for one tunnel, created by `cloudflared tunnel create`. Referenced as `credentials-file` in `config.yml`.
- `README.md` (optional) - this note, installed from the repo for reference.

**Not stored here:** `~/.cloudflared/cert.pem` (under the admin user) - account login certificate for **CLI management only** (create tunnel, route DNS). The running service does not use `cert.pem`.

---

## How `config.yml` is created

1. `install.sh` creates this directory and, if missing, copies the template `config/cloudflared/config.yml.example` to `/etc/cloudflared/config.yml`.
2. You create the tunnel and fill in real values:

```bash
# 1. Link the CLI to your Cloudflare account (writes ~/.cloudflared/cert.pem)
cloudflared tunnel login

# 2. Create the tunnel (writes ~/.cloudflared/<TUNNEL_ID>.json)
cloudflared tunnel create <tunnel-name>

# 3. Install runtime credentials + config for the systemd service
sudo mkdir -p /etc/cloudflared
sudo cp ~/.cloudflared/<TUNNEL_ID>.json /etc/cloudflared/
sudo nano /etc/cloudflared/config.yml      # set tunnel: and credentials-file:

# 4. Create Cloudflare DNS CNAMEs to the tunnel (per hostname; use -f to replace existing records)
cloudflared tunnel route dns -f <tunnel-name> example.com
cloudflared tunnel route dns -f <tunnel-name> www.example.com

# 5. Install and start the system service
sudo cloudflared service install
sudo systemctl enable --now cloudflared
```

After step 5, `cloudflared` reads **only** `config.yml` and `<TUNNEL_ID>.json` from this directory.

### Field reference (`config.yml`)

- `tunnel` - the **Tunnel UUID** from `cloudflared tunnel create`.
- `credentials-file` - path to `<TUNNEL_ID>.json` in this directory; must match `tunnel`.
- `ingress[].hostname` - each public hostname; must match a DNS route and nginx `server_name`.
- `ingress[].service` - local target, always `http://127.0.0.1:80` (nginx, not uvicorn).
- final `ingress` rule - `http_status:404` catch-all; must be last.

---

## DNS routing (`cloudflared tunnel route dns`)

For each hostname, Cloudflare adds/updates a **CNAME** in that domain's zone pointing at the tunnel:

```
example.com      -> CNAME -> <TUNNEL_ID>.cfargotunnel.com
www.example.com  -> CNAME -> <TUNNEL_ID>.cfargotunnel.com
```

These commands do **not** start `cloudflared`, edit `config.yml`, or open router ports. The daemon
must be running and `config.yml` must list **every** hostname under `ingress`.

Requirements: `cloudflared tunnel login` done, the domain's zone is in the same Cloudflare account
as `~/.cloudflared/cert.pem`, and the tunnel exists.

```bash
cloudflared tunnel route dns --overwrite-dns <tunnel-name> example.com
cloudflared tunnel route dns --overwrite-dns <tunnel-name> www.example.com
```

### When CLI routing fails

If the zone is **not** in the account tied to `cert.pem`, `tunnel route dns` can create a spurious
record under another zone (e.g. `example.com.other-zone.com`) instead of in `example.com`. Delete the
wrong record and add the CNAME manually in the **correct** zone (Proxied →
`<TUNNEL_ID>.cfargotunnel.com`).

If the CLI reports "record already exists" even with `--overwrite-dns`, delete the old CNAME in the
dashboard and re-run, or edit the target in place.

Verify with `dig +short www.example.com` — NXDOMAIN means the record is missing in that zone even
if the apex resolves.

**Prefer the dashboard** when domains span multiple Cloudflare accounts.

---

## Security

- `<TUNNEL_ID>.json` holds a **tunnel secret** - treat like a password (`root:root`, not world-readable).
- `.gitignore` excludes `config/cloudflared/*.json`; never commit credentials or a `config.yml` containing secrets.
- Revoke access by deleting the tunnel in Cloudflare or removing the JSON and restarting the service.

---

## Useful commands

```bash
sudo systemctl status cloudflared
sudo journalctl -u cloudflared -f
cloudflared tunnel list
cloudflared tunnel info <tunnel-name>
cloudflared tunnel ingress validate
sudo systemctl restart cloudflared   # retry once if stop times out
sudo nginx -t && curl -s -H "Host: example.com" http://127.0.0.1/health
curl -s https://example.com/health
sudo ./scripts/verify-fail2ban.sh    # (from repo root) confirm fail2ban -> Telegram alerts
```
