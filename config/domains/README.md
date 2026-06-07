# Domain → app slug mapping

A **hostname** is routed to an existing (domain-mode) app by:

1. Listing it in **`config/domains/<slug>.hosts`** (nginx `server_name`, shared access log / fail2ban).
2. Recording reuse in **`config/domain-aliases/<hostname>`** (one line = app slug, for operators).
3. Adding tunnel **ingress** and **DNS** / **WAF** per zone (manual or CLI — see cookbook).

No second `install-app.sh`, no duplicate `apps/` tree, no extra systemd unit.

## Add a hostname to an existing app

```bash
./scripts/attach-domain.sh www.example.com <slug>
```

Then on the host (after sync): tunnel `config.yml` ingress, DNS in the **correct zone** for that
hostname (see cookbook — verify `www` separately with `dig`), WAF in that zone.

## List

```bash
./scripts/attach-domain.sh --list
```

## Notes

- Pass **every** public hostname at install time (`example.com www.example.com`), or add later with
  `attach-domain.sh`. Each hostname needs its own tunnel ingress rule and DNS CNAME.
- Scaffold files (`*.hosts`, `domain-aliases/*`) are **gitignored**.
- A domain-mode app created with `install-app.sh <slug> <domain> [domain ...]` already has a
  `config/domains/<slug>.hosts` file, so `attach-domain.sh` works out of the box.
- LAN-only apps (no domain) have no `.hosts` file; give them a domain to publish them.
