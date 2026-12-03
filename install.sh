#!/bin/bash
# Install tg-remind on Debian/Ubuntu. Run as root from the repo directory:
#   sudo ./install.sh
# Non-interactive: pre-set TELEGRAM_TOKEN, TELEGRAM_CHAT_ID and (optionally) REMIND_TZ
# in the environment. An existing /etc/remind.env is kept (re-running = upgrade).
set -euo pipefail

ENV_FILE=/etc/remind.env
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "Please run as root (sudo ./install.sh)." >&2; exit 1; }
command -v apt-get >/dev/null || { echo "This installer supports Debian/Ubuntu (apt) only." >&2; exit 1; }

echo "== installing at, python3"
missing=()
command -v at >/dev/null || missing+=(at)
command -v python3 >/dev/null || missing+=(python3)
if [ ${#missing[@]} -gt 0 ]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${missing[@]}" >/dev/null
fi
systemctl enable --now atd >/dev/null 2>&1 || service atd start >/dev/null 2>&1 || true

echo "== installing scripts to /usr/local/bin"
install -m 755 remind remind-send /usr/local/bin/
install -d -m 700 /var/lib/remind

# Telegram API helper: token comes via the environment, never on the command line
tg() {  # tg <method>  -> prints JSON, exit 1 on HTTP error
  TOKEN=$1 METHOD=$2 python3 - <<'PY'
import json, os, sys, urllib.request, urllib.error
url = f"https://api.telegram.org/bot{os.environ['TOKEN']}/{os.environ['METHOD']}"
try:
    print(json.dumps(json.load(urllib.request.urlopen(url, timeout=15))))
except urllib.error.HTTPError as e:
    sys.exit(f"Telegram said HTTP {e.code} (401 = wrong or revoked token)")
PY
}

if [ -f "$ENV_FILE" ]; then
  echo "== keeping existing $ENV_FILE"
else
  token=${TELEGRAM_TOKEN:-}
  if [ -z "$token" ]; then
    echo "Paste your bot token from @BotFather (input is hidden):"
    read -rs token; echo
  fi
  token=$(printf '%s' "$token" | tr -d "[:space:]\"'")
  me=$(tg "$token" getMe)
  bot=$(printf '%s' "$me" | python3 -c 'import json,sys; print("@" + json.load(sys.stdin)["result"]["username"])')
  echo "Token OK: $bot"

  chat=${TELEGRAM_CHAT_ID:-}
  if [ -z "$chat" ]; then
    echo "Now open $bot in Telegram and press Start (or send it any message). Waiting up to 3 minutes..."
    for _ in $(seq 36); do
      chat=$(tg "$token" getUpdates | python3 -c '
import json, sys
chats = [c for u in json.load(sys.stdin)["result"]
         for k in ("message", "my_chat_member", "edited_message")
         for c in [(u.get(k) or {}).get("chat")] if c]
print(chats[-1]["id"] if chats else "")')
      [ -n "$chat" ] && break
      sleep 5
    done
    [ -n "$chat" ] || { echo "No message received. Message the bot, then run ./install.sh again." >&2; exit 1; }
    echo "Found chat id $chat"
  fi

  tz=${REMIND_TZ:-}
  if [ -z "$tz" ]; then
    sys_tz=$(timedatectl show -p Timezone --value 2>/dev/null || echo UTC)
    read -rp "Time zone for reminders [$sys_tz]: " tz || true
    tz=${tz:-$sys_tz}
  fi
  [ -e "/usr/share/zoneinfo/$tz" ] || { echo "Unknown time zone: $tz (e.g. Europe/Zagreb)" >&2; exit 1; }

  umask 077
  printf 'TELEGRAM_TOKEN=%s\nTELEGRAM_CHAT_ID=%s\nREMIND_TZ=%s\n' "$token" "$chat" "$tz" > "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  echo "== wrote $ENV_FILE (mode 600)"
fi

echo "== sending a test message"
/usr/local/bin/remind now "tg-remind is installed on $(hostname) ✅"
echo "Done. Try:  remind \"now + 1 minute\" \"hello\"   and   remind -l"
