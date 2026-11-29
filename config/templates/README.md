# Scaffold templates

Sources used by `scripts/install-app.sh <slug>` when it scaffolds a **brand-new** app.
Placeholders (`@APP_SLUG@`, `@PRIMARY_HOST@`, `@APP_PORT@`, `@NGINX_ACCESS_LOG@`) are
substituted at scaffold time.

| File | Becomes |
|------|---------|
| `nginx-site-lan.conf.template` | `config/nginx/sites-available/<slug>.conf` (LAN app: `listen <LAN_PORT>`, no `server_name`) |
| `nginx-site-domain.conf.template` | `config/nginx/sites-available/<slug>.conf` (domain app: loopback-only port 80 + `server_name`) |
| `app/main.py` | `apps/<slug>/app/main.py` (generic FastAPI hello + `/health`) |
| `app/requirements.txt` | `apps/<slug>/requirements.txt` |

After scaffolding, edit `apps/<slug>/` to build the real app, then re-run
`./scripts/install-app.sh <slug>` to redeploy.
