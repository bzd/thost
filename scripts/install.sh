#!/usr/bin/env bash
# Install the thost base framework on a host (run as an admin/sudo user).
#
# App-agnostic and idempotent: system packages, cloudflared, shared nginx + fail2ban,
# and Telegram plumbing. It installs NO sites — add those afterward with:
#   ./scripts/install-app.sh <slug>
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL_ROOT="${INSTALL_ROOT:-/usr/local/thost}"

echo "==> thost base install (source: $REPO_ROOT → runtime: $INSTALL_ROOT)"

# --- sync repo to runtime path ---
if [[ ! -d "$INSTALL_ROOT" ]] || [[ "$(realpath "$REPO_ROOT")" != "$(realpath "$INSTALL_ROOT")" ]]; then
  echo "==> Syncing repo to $INSTALL_ROOT..."
  sudo mkdir -p "$INSTALL_ROOT"
  sudo rsync -a --delete \
    --exclude 'PERSONAL_NOTES/' \
    --exclude 'apps/*/.venv' \
    --exclude '__pycache__' \
    --exclude '.git' \
    "$REPO_ROOT/" "$INSTALL_ROOT/"
fi

# --- system packages ---
echo "==> Installing packages..."
sudo apt-get update
sudo apt-get install -y nginx python3-venv python3-pip fail2ban curl rsync

# --- cloudflared ---
if ! command -v cloudflared >/dev/null 2>&1; then
  echo "==> Installing cloudflared..."
  ARCH="$(dpkg --print-architecture)"
  case "$ARCH" in
    arm64|aarch64) CF_ARCH=arm64 ;;
    armhf) CF_ARCH=arm ;;
    amd64) CF_ARCH=amd64 ;;
    *) echo "Unsupported arch: $ARCH"; exit 1 ;;
  esac
  TMP="$(mktemp)"
  curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${CF_ARCH}.deb" -o "$TMP"
  sudo dpkg -i "$TMP"
  rm -f "$TMP"
fi

# --- shared nginx config (snippets + rate limit; no sites) ---
echo "==> Installing shared nginx config..."
sudo cp "$INSTALL_ROOT/config/nginx/snippets/cloudflare-real-ip.conf" /etc/nginx/snippets/
sudo cp "$INSTALL_ROOT/config/nginx/conf.d/thost-rate-limit.conf" /etc/nginx/conf.d/
sudo nginx -t
sudo systemctl reload nginx

# --- shared fail2ban config (filters + action + base jail; no per-app jails) ---
echo "==> Installing shared fail2ban config..."
sudo cp "$INSTALL_ROOT/config/fail2ban/filter.d/nginx-404.conf" /etc/fail2ban/filter.d/
sudo cp "$INSTALL_ROOT/config/fail2ban/filter.d/nginx-auth.conf" /etc/fail2ban/filter.d/
sudo cp "$INSTALL_ROOT/config/fail2ban/filter.d/nginx-ratelimit.conf" /etc/fail2ban/filter.d/
sudo cp "$INSTALL_ROOT/config/fail2ban/action.d/telegram-app.conf" /etc/fail2ban/action.d/
sudo cp "$INSTALL_ROOT/config/fail2ban/jail.d/thost.conf" /etc/fail2ban/jail.d/

# --- Telegram plumbing (notify binary + master env) ---
# shellcheck source=scripts/lib/telegram-paths.sh
source "$INSTALL_ROOT/scripts/lib/telegram-paths.sh"
install_telegram_notify_bin "$INSTALL_ROOT"
ensure_telegram_master_env "$INSTALL_ROOT"

# Offer to fill in token + chat ID now (only when run interactively and still unset).
if [[ -t 0 ]] && sudo grep -q 'your-bot-token-from-botfather' "$TELEGRAM_MASTER_ENV" 2>/dev/null; then
  read -r -p "Configure Telegram alerts now? [y/N]: " ans
  if [[ "$ans" =~ ^[Yy] ]]; then
    read -r -p "  TELEGRAM_BOT_TOKEN: " tg_token
    read -r -p "  TELEGRAM_CHAT_ID:   " tg_chat
    if [[ -n "$tg_token" && -n "$tg_chat" ]]; then
      printf 'TELEGRAM_BOT_TOKEN=%s\nTELEGRAM_CHAT_ID=%s\n' "$tg_token" "$tg_chat" \
        | sudo tee "$TELEGRAM_MASTER_ENV" >/dev/null
      sudo chmod 600 "$TELEGRAM_MASTER_ENV"
      sudo chown root:root "$TELEGRAM_MASTER_ENV"
      echo "    Wrote $TELEGRAM_MASTER_ENV. Test: sudo $TELEGRAM_NOTIFY_BIN \"base install test\""
    else
      echo "    Skipped (empty value). Edit $TELEGRAM_MASTER_ENV later."
    fi
  fi
fi

sudo systemctl enable --now fail2ban
sudo fail2ban-client reload

# Offer to verify the fail2ban -> Telegram alert pipeline (only when configured).
if [[ -t 0 ]] && ! sudo grep -q 'your-bot-token-from-botfather' "$TELEGRAM_MASTER_ENV" 2>/dev/null; then
  read -r -p "Send a test fail2ban Telegram alert now? [y/N]: " ans
  if [[ "$ans" =~ ^[Yy] ]]; then
    "$INSTALL_ROOT/scripts/verify-fail2ban.sh" || echo "WARN: verification failed — see output above."
  fi
fi

# --- cloudflared config directory (tunnel itself is created manually) ---
echo "==> Cloudflared config directory..."
sudo mkdir -p /etc/cloudflared
sudo install -m 644 "$INSTALL_ROOT/config/cloudflared/README.md" /etc/cloudflared/README.md
if [[ ! -f /etc/cloudflared/config.yml ]]; then
  sudo cp "$INSTALL_ROOT/config/cloudflared/config.yml.example" /etc/cloudflared/config.yml
  echo "WARN: Edit /etc/cloudflared/config.yml after creating the tunnel (see config/cloudflared/README.md)."
fi

echo ""
echo "==> Base framework installed (runtime: $INSTALL_ROOT)."
echo "    Add a site:  ./scripts/install-app.sh <slug> [domain ...]   e.g. ./scripts/install-app.sh mysite"
echo "    Then wire Cloudflare tunnel ingress + DNS + WAF — docs/new-domain-cookbook.md"
