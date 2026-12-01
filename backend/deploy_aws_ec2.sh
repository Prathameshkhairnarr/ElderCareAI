#!/usr/bin/env bash
set -euo pipefail

echo "============================================================"
echo "  ElderCareAI — One-Command Render -> AWS EC2 Migration"
echo "  Installs PostgreSQL 17, copies Render DB (read-only),"
echo "  deploys FastAPI backend (systemd + Nginx + optional SSL)"
echo "============================================================"
echo ""

read -rp "1) Paste Render EXTERNAL Database URL: " RENDER_DB_URL
if [[ -z "${RENDER_DB_URL}" ]]; then
  echo "ERROR: Render External Database URL is required."
  exit 1
fi

read -rsp "2) Choose a strong password for local EC2 PostgreSQL: " LOCAL_DB_PASS
echo ""
if [[ -z "${LOCAL_DB_PASS}" ]]; then
  echo "ERROR: Local DB password cannot be empty."
  exit 1
fi

read -rp "3) Paste JWT_SECRET from Render (or press Enter to auto-generate): " JWT_SECRET
if [[ -z "${JWT_SECRET}" ]]; then
  JWT_SECRET=$(openssl rand -hex 32)
  echo "   Generated new JWT_SECRET."
fi

read -rp "4) Domain for HTTPS (e.g. eldercare-api.duckdns.org, or Enter to skip): " DOMAIN_NAME

echo ""
echo ">>> [1/7] Adding 2 GB swap (prevents OOM on 1 GB Free Tier)..."
if [[ ! -f /swapfile ]]; then
  sudo fallocate -l 2G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi

echo ">>> [2/7] Installing PostgreSQL 17 (compatible with PG 14/15/16/17), Python & Nginx..."
sudo apt-get update -y
sudo apt-get install -y curl ca-certificates gnupg lsb-release python3-pip python3-venv git nginx postgresql-common
sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
sudo apt-get update -y
sudo apt-get install -y postgresql-17

echo ">>> [3/7] Creating local PostgreSQL user & database..."
sudo -u postgres psql -v ON_ERROR_STOP=1 <<EOF
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'eldercare_user') THEN
    CREATE USER eldercare_user WITH PASSWORD '${LOCAL_DB_PASS}';
  ELSE
    ALTER USER eldercare_user WITH PASSWORD '${LOCAL_DB_PASS}';
  END IF;
END
\$\$;
SELECT 'CREATE DATABASE eldercare OWNER eldercare_user'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'eldercare')\gexec
EOF

echo ">>> [4/7] Copying Render database (read-only pg_dump -> pg_restore)..."
pg_dump "${RENDER_DB_URL}" --no-owner --no-acl -Fc -f /tmp/eldercare_backup.dump
PGPASSWORD="${LOCAL_DB_PASS}" pg_restore --no-owner --no-acl --clean --if-exists \
  -h localhost -U eldercare_user -d eldercare /tmp/eldercare_backup.dump || true
rm -f /tmp/eldercare_backup.dump

echo ""
echo ">>> Verifying row counts (Render vs EC2):"
echo "--- Render DB ---"
psql "${RENDER_DB_URL}" -c "SELECT 'users' AS table_name, count(*) FROM users UNION ALL SELECT 'medicines', count(*) FROM medicines UNION ALL SELECT 'user_medications', count(*) FROM user_medications;" || true
echo "--- EC2 Local DB ---"
PGPASSWORD="${LOCAL_DB_PASS}" psql -h localhost -U eldercare_user -d eldercare -c "SELECT 'users' AS table_name, count(*) FROM users UNION ALL SELECT 'medicines', count(*) FROM medicines UNION ALL SELECT 'user_medications', count(*) FROM user_medications;" || true

echo ">>> [5/7] Cloning/updating repo & installing Python dependencies..."
APP_DIR="${HOME}/ElderCareAI"
if [[ -d "${APP_DIR}/.git" ]]; then
  git -C "${APP_DIR}" pull origin main
else
  git clone https://github.com/Prathameshkhairnarr/ElderCareAI.git "${APP_DIR}"
fi

cd "${APP_DIR}/backend"
python3 -m venv venv
source venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt

cat > "${APP_DIR}/backend/.env" <<EOF
DATABASE_URL=postgresql://eldercare_user:${LOCAL_DB_PASS}@localhost:5432/eldercare
SECRET_KEY=${JWT_SECRET}
ALGORITHM=HS256
ACCESS_TOKEN_EXPIRE_MINUTES=1440
EOF
chmod 600 "${APP_DIR}/backend/.env"

echo ">>> [6/7] Configuring systemd service (24/7 auto-restart)..."
sudo tee /etc/systemd/system/eldercare.service >/dev/null <<EOF
[Unit]
Description=ElderCareAI FastAPI Backend
After=network.target postgresql.service

[Service]
User=${USER}
WorkingDirectory=${APP_DIR}/backend
EnvironmentFile=${APP_DIR}/backend/.env
ExecStart=${APP_DIR}/backend/venv/bin/uvicorn main:app --host 127.0.0.1 --port 8000
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now eldercare

echo ">>> [7/7] Configuring Nginx..."
SERVER_NAME="${DOMAIN_NAME:-_}"
sudo tee /etc/nginx/sites-available/eldercare >/dev/null <<EOF
server {
    listen 80;
    server_name ${SERVER_NAME};

    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 60s;
    }
}
EOF

sudo ln -sf /etc/nginx/sites-available/eldercare /etc/nginx/sites-enabled/eldercare
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl restart nginx

if [[ -n "${DOMAIN_NAME}" ]]; then
  echo ">>> Setting up free HTTPS via Let's Encrypt for ${DOMAIN_NAME}..."
  sudo apt-get install -y certbot python3-certbot-nginx
  sudo certbot --nginx -d "${DOMAIN_NAME}" --non-interactive --agree-tos --register-unsafely-without-email --redirect || \
    echo "NOTE: Certbot failed (check DNS points to this EC2 IP). Re-run: sudo certbot --nginx -d ${DOMAIN_NAME}"
fi

sleep 3
echo ""
echo ">>> Quick API health check:"
curl -s "http://127.0.0.1:8000/medicines/search?q=naxdom&limit=1" || true
echo ""
echo "============================================================"
echo "  DONE! Your backend & database are now live on AWS EC2."
if [[ -n "${DOMAIN_NAME}" ]]; then
  echo "  URL: https://${DOMAIN_NAME}"
else
  PUBLIC_IP=$(curl -s http://checkip.amazonaws.com || echo "YOUR_EC2_IP")
  echo "  URL: http://${PUBLIC_IP} (add a domain + certbot for HTTPS)"
fi
echo "============================================================"
