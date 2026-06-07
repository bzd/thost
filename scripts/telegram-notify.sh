#!/usr/bin/env bash
# Send a message via Telegram bot.
# Default env file: /etc/thost/telegram/notify.env (master config for all apps)
set -euo pipefail

DEFAULT_ENV="/etc/thost/telegram/notify.env"
ENV_FILE="${TELEGRAM_ENV_FILE:-$DEFAULT_ENV}"
MESSAGE="${1:?usage: telegram-notify.sh \"message\"  (optional: TELEGRAM_ENV_FILE=/path/to.env)}"

if [[ ! -r "$ENV_FILE" ]]; then
  echo "telegram-notify: missing $ENV_FILE" >&2
  echo "  Create from: config/telegram/notify.env.example" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$ENV_FILE"

: "${TELEGRAM_BOT_TOKEN:?TELEGRAM_BOT_TOKEN not set in $ENV_FILE}"
: "${TELEGRAM_CHAT_ID:?TELEGRAM_CHAT_ID not set in $ENV_FILE}"

curl -sf -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
  -d "chat_id=${TELEGRAM_CHAT_ID}" \
  --data-urlencode "text=${MESSAGE}" \
  -d "disable_web_page_preview=true" \
  >/dev/null
