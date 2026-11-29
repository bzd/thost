# Domain → app mapping

A hostname is associated with an existing (domain-mode) app by listing it in
**`config/domains/<slug>.hosts`**. This file is the source of truth for Nginx
`server_name` entries and thost's hostname-to-app lookup.

Each public hostname also needs tunnel **ingress** and **DNS** / **WAF** per zone
(manual or CLI — see cookbook).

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
- Host files (`*.hosts`) are **gitignored** because they contain local deployment configuration.
- A domain-mode app created with `install-app.sh <slug> <domain> [domain ...]` already has a
  `config/domains/<slug>.hosts` file, so `attach-domain.sh` works out of the box.
- LAN-only apps (no domain) have no `.hosts` file; give them a domain to publish them.
