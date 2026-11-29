# App registry

Each app is identified by an **app slug** (internal name). The slug is **not** required to match a domain name; domains (if any) are wired in nginx and Cloudflare separately.

Apps are registered as `config/apps/<slug>.meta` files. The repo ships none by default —
`scripts/install-app.sh` creates them on the host. These scaffold files are **gitignored** (see
repo `.gitignore`).

## Slug rules

- Lowercase: `a`-`z`, `0`-`9`, hyphen `-`
- Must start with a letter
- Max **32** characters (Linux username limit)
- Examples: `mysite`, `blog`, `api-staging`

Hyphens in slugs are fine for `useradd`, systemd, and fail2ban.

## Meta fields

```ini
SERVICE_USER=<slug>            # system user the app runs as
APP_PORT=<n>                   # internal uvicorn port on 127.0.0.1
ACCESS_MODE=lan|domain         # lan = IP:port only; domain = public via Cloudflare
LAN_PORT=<n>                   # required when ACCESS_MODE=lan (nginx public port)
NGINX_SITE=<slug>.conf         # nginx site filename
NGINX_ACCESS_LOG=<slug>.access.log
UNIT_DESCRIPTION="..."         # systemd unit description
```

Domain-mode hostnames live in `config/domains/<slug>.hosts` (not in the meta).
New installs choose the lowest free app port starting at `8000`, skipping ports
reserved by app metadata or currently listening TCP/UDP services. Explicit port
choices are checked the same way.

```bash
./scripts/install-app.sh --list
./scripts/attach-domain.sh --list
```

## Add a new app

`install-app.sh` scaffolds everything for a new slug:

```bash
./scripts/install-app.sh mysite                  # LAN-only: http://<machine-ip>:<port>/
./scripts/install-app.sh mysite example.com www.example.com   # public (pass every hostname)
```

It writes `config/apps/<slug>.meta`, `apps/<slug>/` (generic FastAPI from [../templates/](../templates/)), `config/nginx/sites-available/<slug>.conf`, and — for domain apps — `config/domains/<slug>.hosts`, then installs. All of these are gitignored. Edit `apps/<slug>/` for the real app and re-run `./scripts/install-app.sh <slug>` to redeploy. For public apps, finish with the cookbook (tunnel ingress, DNS per zone per hostname, WAF).

## Add a domain to an **existing** app (reuse infrastructure)

Do **not** run `install-app.sh` again. Use [attach-domain.sh](../../scripts/attach-domain.sh):

```bash
./scripts/attach-domain.sh www.newdomain.com <slug>
```

Updates `config/domains/<slug>.hosts` and nginx `server_name`. You still add tunnel ingress + DNS + WAF for that hostname. Details: [domains/README.md](../domains/README.md).

`install-app.sh` generates systemd and fail2ban from templates; no script edits for new slugs.
