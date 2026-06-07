#!/usr/bin/env bash
# Print chat IDs from recent bot messages (send the bot a message first).
# Usage: get-telegram-chat-id.sh [/etc/thost/telegram/notify.env]
set -euo pipefail

ENV_FILE="${1:-/etc/thost/telegram/notify.env}"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Create $ENV_FILE with TELEGRAM_BOT_TOKEN=... first." >&2
  echo "  sudo mkdir -p /etc/thost/telegram" >&2
  echo "  sudo cp config/telegram/notify.env.example /etc/thost/telegram/notify.env" >&2
  echo "  sudo nano /etc/thost/telegram/notify.env" >&2
  exit 1
fi

if [[ ! -r "$ENV_FILE" ]]; then
  echo "Cannot read $ENV_FILE (permission denied)." >&2
  echo "  Try: sudo $0 $ENV_FILE" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$ENV_FILE"

if [[ -z "${TELEGRAM_BOT_TOKEN:-}" || "$TELEGRAM_BOT_TOKEN" == "your-bot-token-from-botfather" ]]; then
  echo "TELEGRAM_BOT_TOKEN is not set yet in $ENV_FILE." >&2
  echo "  1. In Telegram, message @BotFather, send /newbot, and copy the token (123456789:AA...)." >&2
  echo "  2. sudo nano $ENV_FILE        # set TELEGRAM_BOT_TOKEN=..." >&2
  echo "  3. Open your bot in Telegram and send it any message." >&2
  echo "  4. Re-run this script to read the chat ID." >&2
  exit 1
fi

if ! response="$(curl -s "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getUpdates")"; then
  echo "Could not reach the Telegram API (network error). Check connectivity and try again." >&2
  exit 1
fi

if [[ -z "$response" ]]; then
  echo "Empty response from the Telegram API. Check your network and try again." >&2
  exit 1
fi

printf '%s' "$response" | python3 -c '
import json, sys

raw = sys.stdin.read()
try:
    data = json.loads(raw)
except json.JSONDecodeError:
    print("Unexpected (non-JSON) response from Telegram:", file=sys.stderr)
    print(raw[:300], file=sys.stderr)
    sys.exit(1)

if not data.get("ok"):
    print("Telegram API error:", data.get("description", data), file=sys.stderr)
    if data.get("error_code") == 401:
        print("  -> The bot token looks invalid. Re-copy it from @BotFather.", file=sys.stderr)
    sys.exit(1)

results = data.get("result") or []
if not results:
    print("No messages yet. Open your bot in Telegram, tap Start / send any message, then re-run this.", file=sys.stderr)
    sys.exit(1)

chat = None
for upd in reversed(results):
    msg = upd.get("message") or upd.get("edited_message") or upd.get("channel_post")
    if msg and "chat" in msg:
        chat = msg["chat"]
        break
if not chat:
    print("Got updates but none contained a chat. Send your bot a direct message and re-run this.", file=sys.stderr)
    sys.exit(1)

print("chat:", json.dumps(chat, indent=2))
print()
print("Add to env file: TELEGRAM_CHAT_ID=" + str(chat["id"]))
'
