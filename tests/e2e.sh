#!/bin/bash
# End-to-end test inside a throwaway debian:trixie container with a fake Telegram API.
# Run from the repo root:  docker run --rm -v "$PWD:/repo:ro" debian:trixie bash /repo/tests/e2e.sh
set -u
pass=0; fail=0
ok()  { echo "PASS  $1"; pass=$((pass+1)); }
bad() { echo "FAIL  $1"; fail=$((fail+1)); }

apt-get update -qq >/dev/null && apt-get install -y -qq python3 openssl ca-certificates procps >/dev/null 2>&1
ln -sf /usr/share/zoneinfo/America/New_York /etc/localtime; echo America/New_York > /etc/timezone

# fake api.telegram.org with a locally trusted cert
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=api.telegram.org" \
  -addext "subjectAltName=DNS:api.telegram.org" -keyout /tmp/tg.key -out /tmp/tg.crt 2>/dev/null
cp /tmp/tg.crt /usr/local/share/ca-certificates/tg-test.crt && update-ca-certificates >/dev/null 2>&1
echo "127.0.0.1 api.telegram.org" >> /etc/hosts
python3 /repo/tests/mock_telegram.py & sleep 1

cp -R /repo /tmp/tg-remind && cd /tmp/tg-remind || exit 1

# 1. wrong token is rejected, nothing written
out=$(TELEGRAM_TOKEN=123:bad REMIND_TZ=Europe/Berlin ./install.sh 2>&1)
[[ $out == *"HTTP 401"* && ! -f /etc/remind.env ]] && ok "bad token rejected with 401, no config written" || bad "bad token: $out"

# 2. interactive install: token via hidden prompt, chat id via polling, tz via prompt
out=$(printf '123:good\nEurope/Berlin\n' | ./install.sh 2>&1)
[[ $out == *"Token OK: @test_bot"* && $out == *"Found chat id 42"* ]] && ok "interactive install: token checked, chat id found by polling" || bad "install: $out"
[ "$(stat -c %a /etc/remind.env)" = 600 ] && grep -q '^REMIND_TZ=Europe/Berlin$' /etc/remind.env && grep -q '^TELEGRAM_CHAT_ID=42$' /etc/remind.env \
  && ok "config written, mode 600, tz + chat id" || bad "config: $(cat /etc/remind.env)"
grep -q "tg-remind is installed" /tmp/sent.log && ok "install sent test message" || bad "no test message"
command -v at >/dev/null && pgrep -x atd >/dev/null && ok "at installed and atd running" || bad "atd"

# 3. re-run keeps config (upgrade path)
before=$(md5sum /etc/remind.env); ./install.sh >/dev/null 2>&1
[ "$before" = "$(md5sum /etc/remind.env)" ] && ok "re-run keeps existing config" || bad "config changed on re-run"

# 4. immediate send with awkward text
remind now 'multi
line $HOME "q" '"'"'s'"'"' *.txt' >/dev/null
tail -1 /tmp/sent.log | grep -qF '"text": "⏰ multi\nline $HOME \"q\" '"'"'s'"'"' *.txt"' && ok "remind now: text delivered literally (newline, \$, quotes, glob)" || bad "now: $(tail -1 /tmp/sent.log)"

# 5. validation
remind "2020-01-01 10:00" x 2>&1 | grep -q "in the past" && ok "past time rejected" || bad "past"
remind "sunday 25:00" x 2>&1 | grep -q "can't parse" && ok "invalid time rejected" || bad "invalid"
remind -r abc 2>&1 | grep -q usage && ok "remind -r validates id" || bad "-r abc"
remind 2>&1 | grep -q "remind -l" && ok "help shows usage" || bad "help"

# 6. list + cancel
out=$(remind "tomorrow 09:00" "cancel me"); id=$(atq | sort -n | tail -1 | cut -f1)
remind -l | grep -q "09:00  ⏰ cancel me" && ok "listed in REMIND_TZ: $out" || bad "list: $(remind -l)"
remind -r "$id" >/dev/null; [ -z "$(atq)" ] && [ -z "$(ls /var/lib/remind)" ] && ok "cancel removes job and text file" || bad "cancel"

# 7. scheduled delivery with REMIND_TZ (Berlin) != system tz (New York): absolute Berlin time
target=$(TZ=Europe/Berlin date -d "now + 2 minutes" "+%Y-%m-%d %H:%M")
remind "$target" "berlin-time test" >/dev/null
echo "      waiting for $target Europe/Berlin (system clock is New York)..."
for _ in $(seq 40); do grep -q "berlin-time test" /tmp/sent.log && break; sleep 5; done
grep -q "berlin-time test" /tmp/sent.log && [ -z "$(ls /var/lib/remind)" ] && ok "scheduled reminder fired on time across time zones, text file cleaned up" || bad "scheduled: atq=$(atq)"

echo "---- $pass passed, $fail failed"
[ $fail -eq 0 ]
