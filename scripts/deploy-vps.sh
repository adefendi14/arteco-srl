#!/usr/bin/env bash
# Deploy Arteco su VPS Hostinger (Docker + nginx SNI/Let’s Encrypt su 443).
set -euo pipefail

HOST="${DEPLOY_HOST:-root@187.126.18.71}"
REMOTE_DIR="${DEPLOY_DIR:-/var/www/arteco}"
PUBLIC_IP="${PUBLIC_IP:-187.126.18.71}"
DOMAIN="${DOMAIN:-arteco.${PUBLIC_IP}.sslip.io}"
APP_PORT="${APP_PORT:-3004}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:-a.defendi14@gmail.com}"

SSH=(ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i "${HOME}/.ssh/id_ed25519")
RSYNC_SSH="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i ${HOME}/.ssh/id_ed25519"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ ! -f .env ]]; then
  echo "Manca .env (serve VITE_WEB3FORMS_ACCESS_KEY per il form)."
  exit 1
fi

echo "==> Test SSH (${HOST})"
if ! "${SSH[@]}" "$HOST" 'echo OK'; then
  echo "SSH fallito. Sblocca la chiave: ssh-add --apple-use-keychain ~/.ssh/id_ed25519"
  exit 1
fi

echo "==> Sync file → ${REMOTE_DIR}"
"${SSH[@]}" "$HOST" "mkdir -p ${REMOTE_DIR}"
rsync -az --delete \
  -e "$RSYNC_SSH" \
  --exclude node_modules \
  --exclude dist \
  --exclude .git \
  --exclude .DS_Store \
  --exclude .cursor \
  "$ROOT/" "${HOST}:${REMOTE_DIR}/"

echo "==> Build container + nginx HTTPS (${DOMAIN})"
"${SSH[@]}" "$HOST" \
  DOMAIN="$DOMAIN" APP_PORT="$APP_PORT" REMOTE_DIR="$REMOTE_DIR" CERTBOT_EMAIL="$CERTBOT_EMAIL" \
  bash -s <<'REMOTE'
set -euo pipefail
cd "$REMOTE_DIR"

docker compose up -d --build
sleep 2
docker compose ps
curl -sf -o /dev/null -w "container:%{http_code}\n" "http://127.0.0.1:${APP_PORT}/"

# HTTP vhost for ACME + proxy (certbot will upgrade to HTTPS)
cat > /etc/nginx/sites-available/arteco <<NGINX
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};

    location / {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINX

ln -sfn /etc/nginx/sites-available/arteco /etc/nginx/sites-enabled/arteco
nginx -t
systemctl reload nginx

if [[ ! -d /etc/letsencrypt/live/${DOMAIN} ]]; then
  certbot --nginx -d "${DOMAIN}" \
    --non-interactive --agree-tos -m "${CERTBOT_EMAIL}" --redirect
else
  certbot install --cert-name "${DOMAIN}" --nginx --non-interactive || true
  nginx -t && systemctl reload nginx
fi

curl -sf -o /dev/null -w "https:%{http_code}\n" "https://${DOMAIN}/"
REMOTE

echo ""
echo "Deploy ok"
echo "  HTTP:  http://${PUBLIC_IP}:${APP_PORT}/"
echo "  HTTPS: https://${DOMAIN}/"
echo "  Nota:  Altobergante resta su :3005; Arteco su :${APP_PORT}"
