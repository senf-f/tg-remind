# tg-remind

Schedule reminders from a Linux shell and get them as Telegram messages.

```bash
remind "tomorrow 9:00" "Check the backups"
remind "friday 17:30" "Send the invoices"
remind -l
```

At the given time your own Telegram bot sends you `⏰ Check the backups`.
Reminders are kept on disk by `at`, so they survive reboots and don't need anything
running in the foreground.

It is two small scripts: `remind` (Bash, ~70 lines) and `remind-send` (Python, standard
library only). No pip packages, no daemons of its own.

## Requirements

- Debian or Ubuntu server (the installer uses `apt`), root access
- `at`, `python3` (the installer installs them)
- Outbound HTTPS to `api.telegram.org`
- A Telegram account

## 1. Create a Telegram bot

1. In Telegram, open **@BotFather** (the one with the blue verified tick).
2. Send `/newbot`, choose a display name (e.g. `My Reminders`) and a username ending in
   `bot` (e.g. `my_reminders_bot`).
3. BotFather replies with a **token** like `1234567890:AAH...`. Keep it secret: anyone
   with it can send messages as your bot.
4. Open your new bot (BotFather links it) and press **Start**. A bot can't message you
   until you have written to it first.

Want reminders in a group instead? Create the group, add the bot, and send one message
in the group before running the installer.

If the installer says `HTTP 401`, the token is wrong or was revoked. Get the current one
with `/mybots` → your bot → **API Token** (copy it; don't press "Revoke" afterwards).

## 2. Install

```bash
git clone https://github.com/senf-f/tg-remind.git
cd tg-remind
sudo ./install.sh
```

The installer:

1. installs `at` and `python3` if missing, enables `atd`
2. copies `remind` and `remind-send` to `/usr/local/bin`
3. asks for the bot token (hidden input) and checks it with Telegram
4. waits for you to press **Start** in your bot and picks up your chat id
5. asks for your time zone (default: the server's)
6. writes `/etc/remind.env` (mode 600, root only) and sends a test message

Non-interactive install (e.g. from a provisioning script):

```bash
sudo TELEGRAM_TOKEN=123:abc TELEGRAM_CHAT_ID=987654321 REMIND_TZ=Europe/Berlin ./install.sh
```

Upgrade: `git pull && sudo ./install.sh` (your `/etc/remind.env` is kept).

## 3. Use

Run as root (only root can read the token):

```bash
remind "tomorrow 9:00" "Check the backups"
remind "sunday 20:00" "Renew the car registration"
remind "2026-12-24 18:00" "Buy a Christmas tree"
remind "now + 2 hours" "Take the laundry out"
remind now "Sent immediately"

remind -l        # list pending reminders with their ids
remind -r 6      # cancel reminder 6
remind           # help
```

- **Times** are anything GNU `date -d` understands, in English: `tomorrow`, `monday`…
  `sunday`, `now + 30 minutes`, `2026-12-24 18:00`. They are read in `REMIND_TZ`, even if
  the server runs on UTC. Unparseable or past times are rejected, nothing is scheduled.
- **Text**: put it in double quotes. Multi-line messages work (press Enter inside the
  quotes). Text with `$` or `!` is safest in single quotes.
- Messages are prefixed with ⏰ and cut at 4000 characters (Telegram's limit is 4096).

## How it works

```
remind "<when>" "text"
  ├─ date -d  "<when>" in REMIND_TZ  → epoch (rejects past/invalid times)
  ├─ text  → /var/lib/remind/<epoch>-<random>.txt   (mode 600)
  └─ at -t <time>  job:  remind-send < that file   (5 tries, 2 min apart), then delete it

remind-send
  └─ POST https://api.telegram.org/bot<TOKEN>/sendMessage  {chat_id, text}
```

Configuration lives in `/etc/remind.env`:

```
TELEGRAM_TOKEN=1234567890:AAH...
TELEGRAM_CHAT_ID=987654321
REMIND_TZ=Europe/Zagreb
```

Optional environment overrides: `REMIND_ENV` (config path), `REMIND_SPOOL`
(text directory), `REMIND_SEND` (sender command).

Security notes: the token is only read from the root-only config file, passed to Python
via the environment (never on a command line, so it doesn't show in `ps`), and never
printed, even in error messages. Back up `/etc/remind.env` like any other secret.

## Uninstall

```bash
for id in $(atq | cut -f1); do at -c "$id" | grep -q '^# remind-file:' && atrm "$id"; done
sudo rm -rf /usr/local/bin/remind /usr/local/bin/remind-send /var/lib/remind /etc/remind.env
```

`at` is left installed, as other software may use it. Remove it with `apt remove at` if
not.

## Name

Not related to [Remind](https://dianne.skoll.ca/projects/remind/), the classic Unix
calendar program. If both are installed, this one wins because `/usr/local/bin` comes
first in `PATH`.

## Development

End-to-end test in a throwaway Debian 13 container, against a fake Telegram API (no real
token needed): install, sending, validation, list/cancel, and a scheduled reminder that
must fire on time while the system clock and `REMIND_TZ` differ.

```bash
docker run --rm -v "$PWD:/repo:ro" debian:trixie bash /repo/tests/e2e.sh
shellcheck -S warning remind install.sh tests/e2e.sh
```

GitHub Actions runs both on every push.

## License

MIT, see [LICENSE](LICENSE).
