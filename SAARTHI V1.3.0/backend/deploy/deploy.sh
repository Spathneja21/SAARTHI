#!/usr/bin/env bash
# Deploy (or update) the backend on the AWS box, from the Mac:
#
#   deploy/deploy.sh ubuntu@<ip-or-domain> [path/to/key.pem]
#
# Copies the code, the Firebase key and deploy/.env.prod, sets the box up the
# first time (bootstrap.sh), builds the image on the box and starts the stack.
# Run it again after any backend change: the database and Caddy's certificates
# live in Docker volumes and survive.
set -euo pipefail
HOST="${1:?usage: deploy/deploy.sh ubuntu@<host> [key.pem]}"
KEY="${2:-}"
cd "$(dirname "$0")/.."            # Aura-backend/
SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30)
[ -n "$KEY" ] && SSH_OPTS+=(-i "$KEY")
ssh_() { ssh "${SSH_OPTS[@]}" "$HOST" "$@"; }

[ -f deploy/.env.prod ] || { echo "deploy/.env.prod missing (copy deploy/.env.prod.example)"; exit 1; }
[ -f secrets/firebase-service-account.json ] || { echo "secrets/firebase-service-account.json missing"; exit 1; }
DOMAIN=$(grep '^DOMAIN=' deploy/.env.prod | cut -d= -f2)

echo "== Copying code to $HOST:~/aura"
rsync -az --delete -e "ssh ${SSH_OPTS[*]}" \
  --exclude '.git/' --exclude 'venv/' --exclude '.venv*/' --exclude '__pycache__/' \
  --exclude 'graphify-out/' --exclude '.env' --exclude '.fake_clock' \
  --exclude 'ml/artifacts/' --exclude 'secrets/' --exclude 'celerybeat-schedule*' \
  ./ "$HOST:aura/"
# Models: copy the pretrained ones, never overwrite what the box retrained.
rsync -az --ignore-existing -e "ssh ${SSH_OPTS[*]}" ml/artifacts/ "$HOST:aura/ml/artifacts/"
ssh_ 'mkdir -p ~/aura/secrets && chmod 700 ~/aura/secrets'
rsync -az --chmod=F600 -e "ssh ${SSH_OPTS[*]}" secrets/firebase-service-account.json "$HOST:aura/secrets/"

echo "== Setting the box up (skips what's already done)"
ssh_ 'bash ~/aura/deploy/bootstrap.sh'

echo "== Building and starting the stack (the first build takes a few minutes)"
ssh_ 'cd ~/aura/deploy && sudo docker compose -f docker-compose.prod.yml --env-file .env.prod up -d --build --remove-orphans && sudo docker image prune -f >/dev/null && sudo docker compose -f docker-compose.prod.yml --env-file .env.prod ps'

echo "== Checking https://$DOMAIN/"
for i in $(seq 1 30); do
  if curl -fsS -m 10 "https://$DOMAIN/" 2>/dev/null; then echo; echo "Live: https://$DOMAIN/"; exit 0; fi
  sleep 5
done
echo "Not answering over HTTPS yet. Check that $DOMAIN points at the box and ports 80/443 are open:"
echo "  ssh $HOST 'cd ~/aura/deploy && sudo docker compose -f docker-compose.prod.yml --env-file .env.prod logs --tail=50 caddy api'"
exit 1
