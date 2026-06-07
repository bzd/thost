#!/usr/bin/env bash
# Attach a hostname to an existing app slug (shared nginx / systemd / fail2ban).
# Usage: attach-domain.sh <hostname> <slug> | attach-domain.sh --list
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL_ROOT="${INSTALL_ROOT:-/usr/local/thost}"
ROOT="${ATTACH_ROOT:-$REPO_ROOT}"

# shellcheck source=scripts/lib/app-registry.sh
source "$REPO_ROOT/scripts/lib/app-registry.sh"

list_attachments() {
  echo "App slugs:"
  list_app_slugs | sed 's/^/  /'
  echo ""
  echo "Multi-host apps (config/domains/*.hosts):"
  local f slug
  for f in "$ROOT/config/domains/"*.hosts; do
    [[ -f "$f" ]] || continue
    slug="$(basename "$f" .hosts)"
    echo "  $slug:"
    grep -v '^\s*#' "$f" | grep -v '^\s*$' | sed 's/^/    /'
  done
  echo ""
  if [[ -d "$ROOT/config/domain-aliases" ]]; then
    echo "Domain aliases (hostname → slug):"
    local a
    for a in "$ROOT/config/domain-aliases"/*; do
      [[ -f "$a" ]] || continue
      echo "  $(basename "$a") → $(tr -d '[:space:]' <"$a")"
    done
  fi
}

if [[ "${1:-}" == "--list" || "${1:-}" == "-l" ]]; then
  list_attachments
  exit 0
fi

HOST="${1:?usage: attach-domain.sh <hostname> <slug>}"
SLUG="${2:?usage: attach-domain.sh <hostname> <slug>}"
load_app_meta "$SLUG"

HOSTS_FILE="$ROOT/config/domains/${SLUG}.hosts"
ALIAS_DIR="$ROOT/config/domain-aliases"
ALIAS_FILE="$ALIAS_DIR/$HOST"

if [[ ! -f "$HOSTS_FILE" ]]; then
  echo "ERROR: $SLUG has no $HOSTS_FILE" >&2
  echo "       Single-host apps use nginx server_name only; add a .hosts file to enable attach-domain." >&2
  exit 1
fi

if grep -qxF "$HOST" "$HOSTS_FILE" 2>/dev/null; then
  echo "NOTE: $HOST already listed in $HOSTS_FILE"
else
  echo "$HOST" >>"$HOSTS_FILE"
  echo "Added $HOST to $HOSTS_FILE"
fi

mkdir -p "$ALIAS_DIR"
echo "$SLUG" >"$ALIAS_FILE"
echo "Recorded $ALIAS_FILE → $SLUG"

bash "$REPO_ROOT/scripts/render-nginx-server-names.sh" "$SLUG" "$ROOT"

if [[ "$(realpath "$ROOT")" == "$(realpath "$INSTALL_ROOT")" ]] || [[ -d /etc/nginx ]]; then
  INC="$ROOT/config/nginx/domains/${SLUG}.server_names.inc"
  if [[ -f /etc/nginx/sites-enabled/${NGINX_SITE} || -f /etc/nginx/sites-enabled/${SLUG}.conf ]]; then
    echo "==> Installing server_name include on Pi..."
    sudo mkdir -p /etc/nginx/domains
    sudo cp "$INC" "/etc/nginx/domains/${SLUG}.server_names.inc"
    sudo nginx -t
    sudo systemctl reload nginx
  else
    echo "NOTE: nginx site not enabled yet — run ./scripts/install-app.sh $SLUG first, or copy $INC to /etc/nginx/domains/ and reload nginx."
  fi
fi

echo ""
echo "==> Still required for public HTTPS (cookbook):"
echo "    1. /etc/cloudflared/config.yml — ingress hostname: $HOST"
echo "    2. Cloudflare DNS in zone for $HOST → tunnel CNAME (verify correct zone)"
echo "    3. WAF rules in that zone"
echo "    Test: curl -s -H \"Host: $HOST\" http://127.0.0.1/health"
echo "          curl -s https://$HOST/health"
