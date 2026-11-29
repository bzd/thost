#!/usr/bin/env bash
# Install one FastAPI app into the thost framework. Run as an admin/sudo user.
# Run the base framework first: ./scripts/install.sh
#
# Usage:
#   install-app.sh <slug>                 # LAN-only app — reachable at http://<machine-ip>:<port>/
#   install-app.sh <slug> <domain> [...]  # public app — nginx server_name + Cloudflare (see cookbook)
#   install-app.sh <slug>                 # (re)install an already-registered app
#   install-app.sh --list
#   install-app.sh -h | --help
#
# A new slug is scaffolded (app code + .meta + nginx site [+ .hosts for domains]) then
# installed. Registered apps live in config/apps/<slug>.meta (see config/apps/README.md).
#
# Non-interactive overrides (when stdin is not a TTY):
#   APP_PORT=<n> LAN_PORT=<n> DOMAINS="d1 d2" install-app.sh <slug>
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL_ROOT="${INSTALL_ROOT:-/usr/local/thost}"
# shellcheck source=scripts/lib/app-registry.sh
source "$REPO_ROOT/scripts/lib/app-registry.sh"

usage() {
  awk '/^#!/{next} /^#/{sub(/^# ?/,"");print;next} {exit}' "$0"
  exit "${1:-0}"
}

render_template() {
  local infile="$1" outfile="$2"
  sed \
    -e "s|@APP_SLUG@|${APP_SLUG}|g" \
    -e "s|@SERVICE_USER@|${SERVICE_USER}|g" \
    -e "s|@APP_PORT@|${APP_PORT}|g" \
    -e "s|@LAN_PORT@|${LAN_PORT}|g" \
    -e "s|@NGINX_ACCESS_LOG@|${NGINX_ACCESS_LOG}|g" \
    -e "s|@UNIT_DESCRIPTION@|${UNIT_DESCRIPTION}|g" \
    -e "s|@INSTALL_ROOT@|${INSTALL_ROOT}|g" \
    "$infile" >"$outfile"
}

# Scaffold a brand-new app. Args: <slug> [domain ...]. Writes repo files.
# No domains => LAN-only mode; one or more domains => domain mode.
scaffold_new_app() {
  local slug="$1"; shift
  local domains=("$@")
  local mode app_port lan_port ans access_log h

  app_port="$(next_free_port 8000)"
  access_log="${slug}.access.log"
  if [[ ${#domains[@]} -gt 0 ]]; then mode="domain"; else mode="lan"; fi

  if [[ -t 0 ]]; then
    echo "==> New app '$slug' — scaffolding."
    if [[ "$mode" == "lan" ]]; then
      read -r -p "  Public domain(s) for Internet access (space-separated, blank = LAN-only): " ans
      if [[ -n "$ans" ]]; then read -r -a domains <<<"$ans"; mode="domain"; fi
    fi
  elif [[ "$mode" == "lan" && -n "${DOMAINS:-}" ]]; then
    read -r -a domains <<<"$DOMAINS"; mode="domain"
  fi

  if [[ "$mode" == "lan" ]]; then
    lan_port="$(next_free_port 8080)"
    if ((10#$lan_port == 10#$app_port)); then
      lan_port="$(next_free_port "$((10#$lan_port + 1))")"
    fi
    if [[ -t 0 ]]; then
      read -r -p "  LAN port (open in a browser as http://<ip>:PORT) [$lan_port]: " ans
      [[ -n "$ans" ]] && lan_port="$ans"
    else
      app_port="${APP_PORT:-$app_port}"
      lan_port="${LAN_PORT:-$lan_port}"
    fi
    if [[ ! "$app_port" =~ ^[0-9]+$ || ! "$lan_port" =~ ^[0-9]+$ ]]; then
      echo "ERROR: ports must be numeric (app=$app_port lan=$lan_port)." >&2; exit 1
    fi
    validate_port_available "$app_port"
    validate_port_available "$lan_port"
    if ((10#$app_port == 10#$lan_port)); then
      echo "ERROR: app and LAN ports must be different (port $app_port)." >&2
      exit 1
    fi
    echo "==> Scaffolding LAN app '$slug' (internal 127.0.0.1:$app_port, LAN :$lan_port)..."

    cat >"$REPO_ROOT/config/apps/${slug}.meta" <<EOF
# App registry — sourced by scripts/install-app.sh
SERVICE_USER=${slug}
APP_PORT=${app_port}
LAN_PORT=${lan_port}
ACCESS_MODE=lan
NGINX_SITE=${slug}.conf
NGINX_ACCESS_LOG=${access_log}
UNIT_DESCRIPTION="${slug} FastAPI application (LAN-only)"
EOF

    sed \
      -e "s|@APP_SLUG@|${slug}|g" \
      -e "s|@APP_PORT@|${app_port}|g" \
      -e "s|@LAN_PORT@|${lan_port}|g" \
      -e "s|@NGINX_ACCESS_LOG@|${access_log}|g" \
      "$REPO_ROOT/config/templates/nginx-site-lan.conf.template" \
      >"$REPO_ROOT/config/nginx/sites-available/${slug}.conf"
  else
    if [[ -t 0 ]]; then
      read -r -p "  Internal app port [$app_port]: " ans; [[ -n "$ans" ]] && app_port="$ans"
    else
      app_port="${APP_PORT:-$app_port}"
    fi
    if [[ ! "$app_port" =~ ^[0-9]+$ ]]; then echo "ERROR: port '$app_port' is not numeric." >&2; exit 1; fi
    validate_port_available "$app_port"
    echo "==> Scaffolding domain app '$slug' (port $app_port; domains: ${domains[*]})..."

    mkdir -p "$REPO_ROOT/config/domains"
    {
      echo "# One hostname per line — served by app slug ${slug} (same nginx / systemd / port)."
      echo "# Add more with: ./scripts/attach-domain.sh <hostname> ${slug}"
      for h in "${domains[@]}"; do echo "$h"; done
    } >"$REPO_ROOT/config/domains/${slug}.hosts"

    cat >"$REPO_ROOT/config/apps/${slug}.meta" <<EOF
# App registry — sourced by scripts/install-app.sh
SERVICE_USER=${slug}
APP_PORT=${app_port}
ACCESS_MODE=domain
NGINX_SITE=${slug}.conf
NGINX_ACCESS_LOG=${access_log}
UNIT_DESCRIPTION="${slug} FastAPI application"
EOF

    sed \
      -e "s|@APP_SLUG@|${slug}|g" \
      -e "s|@APP_PORT@|${app_port}|g" \
      -e "s|@NGINX_ACCESS_LOG@|${access_log}|g" \
      "$REPO_ROOT/config/templates/nginx-site-domain.conf.template" \
      >"$REPO_ROOT/config/nginx/sites-available/${slug}.conf"
  fi

  # app code (shared by both modes)
  mkdir -p "$REPO_ROOT/apps/${slug}/app"
  sed -e "s|@APP_SLUG@|${slug}|g" \
    "$REPO_ROOT/config/templates/app/main.py" >"$REPO_ROOT/apps/${slug}/app/main.py"
  cp "$REPO_ROOT/config/templates/app/requirements.txt" "$REPO_ROOT/apps/${slug}/requirements.txt"

  echo "    Wrote config/apps/${slug}.meta, config/nginx/sites-available/${slug}.conf, apps/${slug}/app/main.py"
  [[ "$mode" == "domain" ]] && echo "          config/domains/${slug}.hosts"
  return 0
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage 0
fi

if [[ "${1:-}" == "--list" || "${1:-}" == "-l" ]]; then
  echo "Registered app slugs:"
  list_app_slugs | sed 's/^/  /'
  exit 0
fi

if [[ $# -lt 1 ]]; then
  echo "usage: install-app.sh <slug> [domain ...] | install-app.sh --list | -h" >&2
  exit 2
fi

SLUG="$1"; shift
DOMAINS=("$@")

# Resolve SLUG: re-install if registered, otherwise scaffold a new app.
if slug_meta_exists "$SLUG"; then
  if [[ ${#DOMAINS[@]} -gt 0 ]]; then
    echo "NOTE: '$SLUG' is already registered; ignoring extra domain args." >&2
    echo "      Add hostnames to an existing app with: ./scripts/attach-domain.sh <host> $SLUG" >&2
  fi
  echo "==> Re-installing registered app: $SLUG"
else
  if ! validate_app_slug "$SLUG"; then
    if [[ "$SLUG" == *.* ]]; then
      echo "ERROR: '$SLUG' looks like a domain, not a slug." >&2
      echo "       Usage: install-app.sh <slug> [domain ...]   e.g. install-app.sh mysite $SLUG" >&2
    else
      echo "ERROR: invalid slug '$SLUG' (lowercase [a-z0-9-], start with a letter, max 32 chars)." >&2
    fi
    exit 1
  fi
  if [[ ${#DOMAINS[@]} -gt 0 ]]; then
    scaffold_new_app "$SLUG" "${DOMAINS[@]}"
  else
    scaffold_new_app "$SLUG"
  fi
fi

APP="$SLUG"
load_app_meta "$APP"

APP_DIR="$INSTALL_ROOT/apps/$APP"
APP_SOURCE_DIR="$REPO_ROOT/apps/$APP"

echo "==> Install app: $APP (source: $REPO_ROOT → runtime: $INSTALL_ROOT)"

if [[ ! -f "$APP_SOURCE_DIR/app/main.py" ]]; then
  echo "ERROR: missing app entrypoint: $APP_SOURCE_DIR/app/main.py" >&2
  exit 1
fi
if [[ ! -f "$APP_SOURCE_DIR/requirements.txt" ]]; then
  echo "ERROR: missing app requirements: $APP_SOURCE_DIR/requirements.txt" >&2
  exit 1
fi

if [[ ! -d "$INSTALL_ROOT" ]] || [[ "$(realpath "$REPO_ROOT")" != "$(realpath "$INSTALL_ROOT")" ]]; then
  echo "==> Syncing repo to $INSTALL_ROOT..."
  sudo mkdir -p "$INSTALL_ROOT"
  sudo rsync -a --delete \
    --exclude 'PERSONAL_NOTES/' \
    --exclude '/apps/' \
    --exclude '__pycache__' \
    --exclude '.git' \
    "$REPO_ROOT/" "$INSTALL_ROOT/"
fi

if [[ "$(realpath "$REPO_ROOT")" != "$(realpath "$INSTALL_ROOT")" ]]; then
  echo "==> Syncing app source to $APP_DIR..."
  sudo mkdir -p "$APP_DIR"
  sudo rsync -a --checksum --delete \
    --exclude '/.venv/' \
    --exclude '__pycache__/' \
    "$APP_SOURCE_DIR/" "$APP_DIR/"
fi

# --- service user ---
echo "==> Ensuring system user $SERVICE_USER..."
if ! id "$SERVICE_USER" &>/dev/null; then
  sudo useradd -r -s /usr/sbin/nologin -d "$APP_DIR" "$SERVICE_USER"
fi
sudo mkdir -p "$APP_DIR"
sudo chown -R "$SERVICE_USER:$SERVICE_USER" "$APP_DIR"

# --- Python venv ---
echo "==> Python venv for $APP (user $SERVICE_USER)..."
sudo -u "$SERVICE_USER" python3 -m venv "$APP_DIR/.venv"
sudo -u "$SERVICE_USER" "$APP_DIR/.venv/bin/pip" install -U pip
sudo -u "$SERVICE_USER" "$APP_DIR/.venv/bin/pip" install -r "$APP_DIR/requirements.txt"

# --- nginx site (domain apps render a server_name include from <slug>.hosts) ---
if [[ -f "$INSTALL_ROOT/config/domains/${APP}.hosts" ]]; then
  echo "==> nginx server_name list for $APP..."
  bash "$INSTALL_ROOT/scripts/render-nginx-server-names.sh" "$APP" "$INSTALL_ROOT"
  sudo mkdir -p /etc/nginx/domains
  sudo cp "$INSTALL_ROOT/config/nginx/domains/${APP}.server_names.inc" "/etc/nginx/domains/${APP}.server_names.inc"
fi
echo "==> nginx site for $APP..."
sudo cp "$INSTALL_ROOT/config/nginx/sites-available/$NGINX_SITE" "/etc/nginx/sites-available/$NGINX_SITE"
sudo ln -sf "/etc/nginx/sites-available/$NGINX_SITE" "/etc/nginx/sites-enabled/$NGINX_SITE"
sudo nginx -t
sudo systemctl reload nginx

# --- systemd (from template) ---
UNIT_PATH="/etc/systemd/system/${APP}.service"
TMP_UNIT="$(mktemp)"
render_template "$INSTALL_ROOT/config/systemd/app.service.template" "$TMP_UNIT"
echo "==> systemd unit ${APP}.service..."
sudo cp "$TMP_UNIT" "$UNIT_PATH"
rm -f "$TMP_UNIT"
sudo systemctl daemon-reload
sudo systemctl enable --now "${APP}.service"

echo "==> Checking $APP health endpoint..."
healthy=0
for ((attempt = 1; attempt <= 10; attempt++)); do
  if curl --fail --silent --max-time 2 "http://127.0.0.1:${APP_PORT}/health" >/dev/null; then
    healthy=1
    break
  fi
  sleep 1
done
if [[ "$healthy" -ne 1 ]]; then
  echo "ERROR: $APP did not become healthy at http://127.0.0.1:${APP_PORT}/health" >&2
  sudo systemctl status "${APP}.service" --no-pager || true
  sudo journalctl -u "${APP}.service" -n 30 --no-pager || true
  exit 1
fi

# --- fail2ban jails (from template) ---
JAIL_PATH="/etc/fail2ban/jail.d/thost-${APP}.conf"
TMP_JAIL="$(mktemp)"
render_template "$INSTALL_ROOT/config/fail2ban/jail.d/thost-app.conf.template" "$TMP_JAIL"
echo "==> fail2ban jails for $APP..."
sudo cp "$TMP_JAIL" "$JAIL_PATH"
rm -f "$TMP_JAIL"
sudo fail2ban-client reload

# --- telegram master env + notify binary (keep /usr/local/bin in sync) ---
# shellcheck source=scripts/lib/telegram-paths.sh
source "$REPO_ROOT/scripts/lib/telegram-paths.sh"
ensure_telegram_master_env "$INSTALL_ROOT"
install_telegram_notify_bin "$INSTALL_ROOT"

echo ""
echo "==> App $APP installed."
if [[ "$ACCESS_MODE" == "lan" ]]; then
  echo "    User: $SERVICE_USER  internal 127.0.0.1:$APP_PORT  LAN :$LAN_PORT"
  echo "    Verify:"
  echo "      curl -s http://127.0.0.1:${LAN_PORT}/health"
  echo "      curl -s http://<machine-ip>:${LAN_PORT}/health   # from another device on the LAN"
  echo "    LAN-only: no Internet exposure. Re-run with a domain later to publish it."
else
  PRIMARY="$(grep -v '^[[:space:]]*#' "$INSTALL_ROOT/config/domains/${APP}.hosts" 2>/dev/null | grep -v '^[[:space:]]*$' | head -n1)"
  echo "    User: $SERVICE_USER  port $APP_PORT  domains: see config/domains/${APP}.hosts"
  echo "    Verify:"
  echo "      curl -s http://127.0.0.1:${APP_PORT}/health"
  echo "      curl -s -H \"Host: ${PRIMARY}\" http://127.0.0.1/health"
  echo "    Next: docs/new-domain-cookbook.md — tunnel ingress, DNS, WAF"
fi
echo "    Registry: config/apps/README.md"
