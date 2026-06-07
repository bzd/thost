# Shared Telegram paths (sourced by install scripts).
TELEGRAM_ETC="/etc/thost/telegram"
TELEGRAM_MASTER_ENV="${TELEGRAM_ETC}/notify.env"
TELEGRAM_MASTER_EXAMPLE_NAME="notify.env.example"
TELEGRAM_NOTIFY_BIN="/usr/local/bin/thost-telegram-notify.sh"

# Install/refresh the notify script in /usr/local/bin (used by fail2ban).
# Keeps the runtime binary in sync on every app install so it cannot drift.
install_telegram_notify_bin() {
  local install_root="$1"
  local src="$install_root/scripts/telegram-notify.sh"

  if [[ ! -f "$src" ]]; then
    echo "ERROR: missing $src" >&2
    return 1
  fi
  if [[ -f "$TELEGRAM_NOTIFY_BIN" ]] && cmp -s "$src" "$TELEGRAM_NOTIFY_BIN"; then
    return 0
  fi
  echo "==> Installing notify script to $TELEGRAM_NOTIFY_BIN..."
  sudo install -m 755 "$src" "$TELEGRAM_NOTIFY_BIN"
}

ensure_telegram_master_env() {
  local install_root="$1"
  local example="$install_root/config/telegram/${TELEGRAM_MASTER_EXAMPLE_NAME}"

  sudo mkdir -p "$TELEGRAM_ETC"
  if [[ -f "$TELEGRAM_MASTER_ENV" ]]; then
    return 0
  fi
  if [[ -f "$example" ]]; then
    echo "==> Seeding $TELEGRAM_MASTER_ENV from example..."
    sudo cp "$example" "$TELEGRAM_MASTER_ENV"
  else
    echo "ERROR: missing $example" >&2
    return 1
  fi
  sudo chmod 600 "$TELEGRAM_MASTER_ENV"
  sudo chown root:root "$TELEGRAM_MASTER_ENV"
  echo "WARN: Configure $TELEGRAM_MASTER_ENV (token + chat ID) before relying on Telegram alerts."
}
