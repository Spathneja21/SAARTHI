#!/usr/bin/env bash
# One-time setup of a fresh Ubuntu box. Safe to run again: every step checks
# first. Run on the box as the ubuntu user (deploy.sh does this for you):
#   bash ~/aura/deploy/bootstrap.sh
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck disable=SC1091
set -a; source ./.env.prod; set +a

say() { printf '\n== %s\n' "$*"; }

say "Swap: 2 GB (the box has 2 GB of RAM; image builds and the solver need headroom)"
if ! swapon --show | grep -q /swapfile; then
  sudo fallocate -l 2G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
  echo 'vm.swappiness=10' | sudo tee /etc/sysctl.d/99-swappiness.conf
  sudo sysctl -p /etc/sysctl.d/99-swappiness.conf
fi
free -h

say "Docker"
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER"
fi
sudo systemctl enable --now docker
docker --version

say "Firewall: only SSH, HTTP and HTTPS (the security group allows everything)"
sudo ufw allow OpenSSH
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw --force enable
sudo ufw status

if [ -n "${DUCKDNS_DOMAIN:-}" ] && [ -n "${DUCKDNS_TOKEN:-}" ]; then
  say "DuckDNS: point ${DUCKDNS_DOMAIN}.duckdns.org at this box, at boot and every 5 minutes"
  # The public IP changes whenever the instance is stopped and started; this
  # keeps the name right without paying for an Elastic IP.
  sudo tee /usr/local/bin/duckdns-update >/dev/null <<SCRIPT
#!/bin/sh
curl -fsS -m 20 "https://www.duckdns.org/update?domains=${DUCKDNS_DOMAIN}&token=${DUCKDNS_TOKEN}&ip=" -o /var/log/duckdns.last
SCRIPT
  sudo chmod 700 /usr/local/bin/duckdns-update
  printf '@reboot root sleep 20 && /usr/local/bin/duckdns-update\n*/5 * * * * root /usr/local/bin/duckdns-update\n' \
    | sudo tee /etc/cron.d/duckdns >/dev/null
  sudo /usr/local/bin/duckdns-update && echo "DuckDNS says: $(cat /var/log/duckdns.last)"
fi

say "Nightly database backup at 03:00 server time, last 7 kept in ~/backups"
mkdir -p "$HOME/backups"
printf '0 3 * * * %s cd %s && docker compose -f docker-compose.prod.yml --env-file .env.prod exec -T db pg_dump -U aura_user aura_db | gzip > %s/backups/aura-$(date +\\%%a).sql.gz\n' \
  "$USER" "$PWD" "$HOME" | sudo tee /etc/cron.d/aura-backup >/dev/null

say "Bootstrap done"
