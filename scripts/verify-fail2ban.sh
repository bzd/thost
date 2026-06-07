#!/usr/bin/env bash
# Verify the fail2ban -> Telegram alert pipeline end to end.
#
# Installs a TEMPORARY jail that uses the real telegram-app action, manually
# bans a reserved TEST-NET-3 address (RFC 5737, not a real host) to fire the
# ban notification, then unbans and removes the jail. Safe and fully reversible.
#
# Usage: verify-fail2ban.sh [test-ip]   (default 203.0.113.7)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib/telegram-paths.sh
source "$REPO_ROOT/scripts/lib/telegram-paths.sh"

TEST_IP="${1:-203.0.113.7}"
JAIL_NAME="telegram-verify"
JAIL_FILE="/etc/fail2ban/jail.d/zz-${JAIL_NAME}.conf"
LOG_FILE=""

# --- prechecks -------------------------------------------------------------
if ! command -v fail2ban-client >/dev/null 2>&1; then
  echo "fail2ban is not installed. Run ./scripts/install.sh first." >&2
  exit 1
fi
if [[ ! -f "$TELEGRAM_NOTIFY_BIN" ]]; then
  echo "Notify binary missing: $TELEGRAM_NOTIFY_BIN. Run ./scripts/install.sh first." >&2
  exit 1
fi
if [[ ! -f /etc/fail2ban/action.d/telegram-app.conf ]]; then
  echo "fail2ban telegram-app action missing. Run ./scripts/install.sh first." >&2
  exit 1
fi
if ! sudo test -r "$TELEGRAM_MASTER_ENV"; then
  echo "Missing $TELEGRAM_MASTER_ENV. Run ./scripts/install.sh and configure Telegram first." >&2
  exit 1
fi
if sudo grep -q 'your-bot-token-from-botfather' "$TELEGRAM_MASTER_ENV" 2>/dev/null \
   || ! sudo grep -q '^TELEGRAM_CHAT_ID=..*' "$TELEGRAM_MASTER_ENV" 2>/dev/null; then
  echo "Telegram is not fully configured in $TELEGRAM_MASTER_ENV." >&2
  echo "  Set a real TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID, then re-run." >&2
  echo "  Tip: ./scripts/get-telegram-chat-id.sh" >&2
  exit 1
fi

# --- cleanup (runs on any exit) -------------------------------------------
cleanup() {
  sudo fail2ban-client set "$JAIL_NAME" unbanip "$TEST_IP" >/dev/null 2>&1 || true
  if [[ -f "$JAIL_FILE" ]]; then
    sudo rm -f "$JAIL_FILE"
    sudo fail2ban-client reload >/dev/null 2>&1 || true
  fi
  [[ -n "$LOG_FILE" && -f "$LOG_FILE" ]] && sudo rm -f "$LOG_FILE"
}
trap cleanup EXIT

# --- temporary jail --------------------------------------------------------
LOG_FILE="$(sudo mktemp /var/log/thost-f2b-verify.XXXXXX.log)"
echo "==> Installing temporary jail '$JAIL_NAME'..."
sudo tee "$JAIL_FILE" >/dev/null <<EOF
# TEMPORARY verification jail created by verify-fail2ban.sh — safe to delete.
[$JAIL_NAME]
enabled  = true
filter   = nginx-404
logpath  = $LOG_FILE
maxretry = 100000
action   = telegram-app[name=verify, app=verify, envfile=$TELEGRAM_MASTER_ENV]
EOF

sudo fail2ban-client reload

echo "==> Banning test IP $TEST_IP (fires the Telegram ban alert)..."
sudo fail2ban-client set "$JAIL_NAME" banip "$TEST_IP" >/dev/null
sleep 1

if sudo fail2ban-client status "$JAIL_NAME" | grep -q "$TEST_IP"; then
  echo "==> Ban registered. Check Telegram for:"
  echo "      [verify] fail2ban [verify]: banned $TEST_IP (...)"
  echo "    An 'unbanned' message follows during cleanup."
else
  echo "WARN: ban did not register — check 'sudo fail2ban-client status $JAIL_NAME'." >&2
fi

# trap handles unban + jail removal + reload + temp log cleanup
echo "==> Cleaning up temporary jail..."
