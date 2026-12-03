# Deploying Saarthi (launch day)

Everything here was built and tested on the Mac first, so the AWS box only
runs from launch day on (student credits). The box is a t3.small (2 vCPU,
2 GB RAM, Ubuntu) in Sydney.

## What's in this folder

| File | What it does |
|---|---|
| `docker-compose.prod.yml` | The production stack: Postgres, Redis, API, Celery worker and beat, Caddy. Only Caddy is published (80/443). |
| `Caddyfile` | HTTPS (Let's Encrypt, automatic) and routing: `/download/`, `/privacy/`, `/terms/`, `/app/` are the site; everything else goes to the API. `/docs`, `/openapi.json` and `/debug/*` answer 404. |
| `bootstrap.sh` | One-time box setup, safe to re-run: 2 GB swap, Docker, firewall (22/80/443), DuckDNS updater, nightly database backup. |
| `deploy.sh` | Run from the Mac: copies the code, Firebase key and `.env.prod`, runs `bootstrap.sh`, builds and starts the stack, checks HTTPS. |
| `.env.prod` | Production settings and secrets (gitignored). Template: `.env.prod.example`. |
| `site/` | The public pages, built by `saarthi/tool/build_site.py`. |

Tested on the Mac (1 Dec 2026): the full stack behind Caddy, `api_sweep.sh`
74/74 over HTTPS, about 335 MB of RAM in use, docs and debug routes hidden.
`bootstrap.sh` itself needs a real Ubuntu box and runs for the first time on
launch day.

## Before launch day (no cost)

1. Make a free DuckDNS name at https://www.duckdns.org (sign in with Google
   or GitHub). Put the name and token in `.env.prod`:
   `DOMAIN=<name>.duckdns.org`, `DUCKDNS_DOMAIN=<name>`, `DUCKDNS_TOKEN=…`.
2. Bump `version:` in `saarthi/pubspec.yaml` if needed, then build the APK and
   the site: `cd saarthi && tool/release_android.sh "First release"`.
3. Commit both repos.

## Launch day

1. Start the instance (EC2 → Instances → Start). Note its **Public IPv4**.
   No Elastic IP: DuckDNS follows the IP instead.
2. Make sure SSH works: `ssh -i <key.pem> ubuntu@<ip>` (or with our key in
   `~ubuntu/.ssh/authorized_keys`).
3. Before the first deploy, point DuckDNS at the IP once by hand (duckdns.org
   → your name → "update ip"), so Caddy can get its certificate. After that
   the box keeps it current itself.
4. From `Aura-backend/`: `deploy/deploy.sh ubuntu@<ip> <key.pem>`.
   The first run takes 10–20 minutes (Docker install, image build). It ends
   with "Live: https://<domain>/".
5. Check on a phone: open `https://<domain>/download/`, install, sign up,
   add a task, plan.

## Later

- **Update the backend or the site:** run `deploy/deploy.sh` again. The
  database and certificates live in Docker volumes and survive.
- **New app version:** bump `version:` (the number after `+` must go up),
  `tool/release_android.sh "What's new"`, then `deploy/deploy.sh`. Installed
  apps offer the update on their next launch.
- **Logs:** `ssh ubuntu@<host> 'cd ~/aura/deploy && sudo docker compose -f docker-compose.prod.yml --env-file .env.prod logs --tail=100 api'`
- **Backups:** `~/backups/aura-<weekday>.sql.gz` on the box, the last 7 days.
  Copy one off the box now and then: `scp ubuntu@<host>:backups/*.gz .`
- **Stopping to save credits:** stopping the instance keeps the disk and the
  data; on start, DuckDNS picks up the new IP within 5 minutes and everything
  restarts by itself.

## Signing key

The Android signing key is in `~/.saarthi-release/` on Shabd's Mac (not in
any repo). Back it up. Without it, installed copies can never be updated.
