#!/usr/bin/env bash
# Tear down thost apps and/or the base framework. Run as an admin/sudo user.
#
# Usage:
#   uninstall.sh --list                          # show apps managed by thost
#   uninstall.sh --app <slug> [--purge-user] [--purge-files] [--yes]
#   uninstall.sh --all [--purge-user] [--purge-files] [--yes]   # remove every app + shared framework + runtime
#
# Apps are discovered by scanning systemd units whose WorkingDirectory is under
# INSTALL_ROOT/apps, so this works even after the repo registry files are removed.
#
# --purge-files also deletes the scaffolded source/registry files (the app's
# .meta, nginx site, app dir, and any .hosts/server_names) from BOTH the repo
# and the runtime, so the slug is no longer registered.
#
# This does NOT apt-remove nginx / fail2ban / cloudflared, and does NOT touch
# cloudflared tunnel credentials (/etc/cloudflared/*.json) or the cloudflared service.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL_ROOT="${INSTALL_ROOT:-/usr/local/thost}"
TELEGRAM_ETC="/etc/thost"
NOTIFY_BIN="/usr/local/bin/thost-telegram-notify.sh"

MODE=""
TARGET=""
PURGE_USER=0
PURGE_FILES=0
ASSUME_YES=0

usage() {
  awk '/^#!/{next} /^#/{sub(/^# ?/,"");print;next} {exit}' "$0"
  exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --list|-l) MODE="list" ;;
    --all) MODE="all" ;;
    --app) MODE="app"; TARGET="${2:-}"; shift ;;
    --purge-user) PURGE_USER=1 ;;
    --purge-files) PURGE_FILES=1 ;;
    --yes|-y) ASSUME_YES=1 ;;
    -h|--help) usage 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage 2 ;;
  esac
  shift
done

[[ -n "$MODE" ]] || usage 2

confirm() {
  [[ "$ASSUME_YES" == 1 ]] && return 0
  local a
  read -r -p "$1 [y/N]: " a
  [[ "$a" =~ ^[Yy] ]]
}

# Print "slug user" for each systemd unit under INSTALL_ROOT/apps.
discover_apps() {
  local unit wd user slug
  shopt -s nullglob
  for unit in /etc/systemd/system/*.service; do
    wd="$(grep -E '^WorkingDirectory=' "$unit" | head -n1 | cut -d= -f2- || true)"
    case "$wd" in
      "$INSTALL_ROOT"/apps/*) ;;
      *) continue ;;
    esac
    slug="${wd#"$INSTALL_ROOT"/apps/}"
    slug="${slug%%/*}"
    user="$(grep -E '^User=' "$unit" | head -n1 | cut -d= -f2- || true)"
    echo "$slug ${user:-$slug}"
  done
  shopt -u nullglob
}

remove_app() {
  local slug="$1" user="$2"
  echo "==> Removing app: $slug (user ${user:-$slug})"
  sudo systemctl disable --now "${slug}.service" 2>/dev/null || true
  sudo rm -f "/etc/systemd/system/${slug}.service"
  sudo rm -f "/etc/nginx/sites-enabled/${slug}.conf" "/etc/nginx/sites-available/${slug}.conf"
  sudo rm -f "/etc/nginx/domains/${slug}.server_names.inc"
  sudo rm -f "/etc/fail2ban/jail.d/thost-${slug}.conf"
  sudo rm -rf "${INSTALL_ROOT:?}/apps/${slug}"
  sudo rm -f /var/log/nginx/"${slug}".access.log* /var/log/nginx/"${slug}".error.log*
  if [[ "$PURGE_USER" == 1 && -n "$user" ]] && id "$user" &>/dev/null; then
    echo "    Deleting system user $user..."
    sudo userdel "$user" 2>/dev/null || true
  fi
}

# Delete scaffolded source/registry files for a slug from repo + runtime roots.
purge_app_files() {
  local slug="$1" root
  [[ -n "$slug" ]] || return 0
  echo "==> Purging scaffolded files for: $slug"
  for root in "$REPO_ROOT" "$INSTALL_ROOT"; do
    [[ -d "$root" ]] || continue
    sudo rm -f "$root/config/apps/${slug}.meta"
    sudo rm -f "$root/config/nginx/sites-available/${slug}.conf"
    sudo rm -f "$root/config/domains/${slug}.hosts"
    sudo rm -f "$root/config/nginx/domains/${slug}.server_names.inc"
    sudo rm -rf "${root:?}/apps/${slug}"
  done
}

reload_services() {
  sudo systemctl daemon-reload || true
  if sudo nginx -t 2>/dev/null; then
    sudo systemctl reload nginx 2>/dev/null || true
  fi
  sudo fail2ban-client reload 2>/dev/null || true
}

remove_base() {
  echo "==> Removing shared framework config..."
  sudo rm -f /etc/nginx/snippets/cloudflare-real-ip.conf
  sudo rm -f /etc/nginx/conf.d/thost-rate-limit.conf
  sudo rm -f /etc/fail2ban/filter.d/nginx-404.conf \
             /etc/fail2ban/filter.d/nginx-auth.conf \
             /etc/fail2ban/filter.d/nginx-ratelimit.conf
  sudo rm -f /etc/fail2ban/action.d/telegram-app.conf
  sudo rm -f /etc/fail2ban/jail.d/thost.conf
  sudo rm -f "$NOTIFY_BIN"
  sudo rm -rf "$TELEGRAM_ETC"
  sudo rm -f /etc/cloudflared/config.yml /etc/cloudflared/README.md
  echo "    Left intact: nginx/fail2ban/cloudflared packages, cloudflared credentials (*.json), the cloudflared service."
}

case "$MODE" in
  list)
    apps="$(discover_apps)"
    if [[ -z "$apps" ]]; then
      echo "No thost apps found (no systemd units under $INSTALL_ROOT/apps)."
    else
      echo "thost apps (slug — system user):"
      echo "$apps" | awk '{printf "  %s — %s\n", $1, $2}'
    fi
    ;;

  app)
    [[ -n "$TARGET" ]] || { echo "ERROR: --app needs a <slug>" >&2; exit 2; }
    user="$(discover_apps | awk -v s="$TARGET" '$1==s {print $2; exit}')"
    [[ -n "$user" ]] || user="$TARGET"
    confirm "Remove app '$TARGET' (unit, nginx site, fail2ban jail, $INSTALL_ROOT/apps/$TARGET$( [[ $PURGE_USER == 1 ]] && echo ", user $user" )$( [[ $PURGE_FILES == 1 ]] && echo ", scaffolded source files" ))?" || { echo "Aborted."; exit 0; }
    remove_app "$TARGET" "$user"
    [[ "$PURGE_FILES" == 1 ]] && purge_app_files "$TARGET"
    reload_services
    echo "==> Done."
    ;;

  all)
    mapfile -t rows < <(discover_apps)
    echo "This will remove the ENTIRE thost install:"
    if [[ ${#rows[@]} -gt 0 ]]; then
      echo "  Apps:"; printf '    %s\n' "${rows[@]}"
    else
      echo "  Apps: (none discovered)"
    fi
    echo "  Shared nginx/fail2ban/telegram config, cloudflared config.yml, and $INSTALL_ROOT"
    [[ "$PURGE_USER" == 1 ]] && echo "  Plus the per-app system users."
    [[ "$PURGE_FILES" == 1 ]] && echo "  Plus the scaffolded source files in $REPO_ROOT."
    confirm "Proceed with full teardown?" || { echo "Aborted."; exit 0; }

    for row in "${rows[@]}"; do
      read -r slug user <<<"$row"
      remove_app "$slug" "$user"
      [[ "$PURGE_FILES" == 1 ]] && purge_app_files "$slug"
    done
    remove_base
    sudo rm -rf "${INSTALL_ROOT:?}"
    reload_services
    echo "==> Full teardown complete. Host is back to a pre-install state."
    ;;
esac
