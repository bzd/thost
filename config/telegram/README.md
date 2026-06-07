# Telegram alerting

One **master** config on the host:

| Repo | Runtime |
|------|---------|
| [notify.env.example](notify.env.example) | `/etc/thost/telegram/notify.env` |

All apps share the same bot token and chat ID unless you customize individual fail2ban jails.

## Setup (once)

```bash
sudo mkdir -p /etc/thost/telegram
sudo cp config/telegram/notify.env.example /etc/thost/telegram/notify.env
sudo nano /etc/thost/telegram/notify.env
sudo chmod 600 /etc/thost/telegram/notify.env
sudo chown root:root /etc/thost/telegram/notify.env

./scripts/get-telegram-chat-id.sh /etc/thost/telegram/notify.env

/usr/local/bin/thost-telegram-notify.sh "notify test"
```

`install.sh` and `install-app.sh` create `notify.env` from the example if it is missing.

## fail2ban

Jails use `envfile=/etc/thost/telegram/notify.env`. Alert text includes the app slug, e.g. `[mysite] fail2ban [nginx-404]: banned …`.
