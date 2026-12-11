#!/usr/bin/env bash
# One-time setup of the catalog's own server (Ubuntu/Debian, run as root):
#   - installs Docker and self-hosted Supabase (official release, pinned below) in /opt/noon-catalog/supabase
#   - points it at your domain (HTTPS certificate from Let's Encrypt, automatic)
#   - creates the "deploy" user that GitHub Actions uses over SSH (deploy + database tunnel)
#   - opens only ports 22, 80, 443 in the firewall; the database is reachable only through SSH
# At the end it prints the values to put in GitHub (Settings → Secrets and variables → Actions).
#
# Usage:  sudo bash server-setup.sh catalog.example.com
# Safe to run again: it keeps existing keys and passwords.
set -euo pipefail

DOMAIN="${1:-}"
SUPABASE_REF="${SUPABASE_REF:-self-hosted/v0.8.6}"
ROOT=/opt/noon-catalog
SB="$ROOT/supabase"
DEPLOY_USER=deploy

die() { echo "ERROR: $*" >&2; exit 1; }
log() { echo "===> $*"; }

[ "$(id -u)" = 0 ] || die "run as root (sudo bash $0 <domain>)"
[[ "$DOMAIN" =~ ^[a-z0-9.-]+\.[a-z]{2,}$ ]] || die "usage: sudo bash $0 <domain>   e.g. catalog.example.com"
. /etc/os-release
case "$ID ${ID_LIKE:-}" in *ubuntu*|*debian*) ;; *) die "Ubuntu or Debian only (found: $ID)";; esac

mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
[ "$mem_mb" -ge 3500 ] || echo "WARNING: ${mem_mb} MB RAM — self-hosted Supabase needs 4 GB or more to run comfortably." >&2

log "Base packages"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -qq -y git openssl jq curl rsync ufw ca-certificates >/dev/null

mkdir -p "$ROOT/site" "$ROOT/functions-src" "$ROOT/deploy"

if [ ! -f "$SB/.env" ]; then
  log "Self-hosted Supabase ($SUPABASE_REF)"
  cd "$ROOT"
  curl -fsSL "https://raw.githubusercontent.com/supabase/supabase/${SUPABASE_REF}/docker/setup.sh" -o /tmp/supabase-setup.sh
  sh /tmp/supabase-setup.sh -y --ref "$SUPABASE_REF" --project-dir supabase
  rm -f /tmp/supabase-setup.sh
else
  log "Supabase already set up in $SB — keeping its keys"
fi

cd "$SB"
set_env() {  # set_env KEY VALUE  — replaces or adds one line in .env
  local k="$1" v="$2"
  if grep -q "^$k=" .env; then
    awk -v k="$k" -v v="$v" 'BEGIN{FS=OFS="="} $1==k {print k"="v; next} {print}' .env > .env.tmp && mv .env.tmp .env
  else
    printf '%s=%s\n' "$k" "$v" >> .env
  fi
}
log "Configuring for https://$DOMAIN"
set_env COMPOSE_FILE "docker-compose.yml:docker-compose.noon.yml"
set_env SUPABASE_PUBLIC_URL "https://$DOMAIN"
set_env API_EXTERNAL_URL "https://$DOMAIN/auth/v1"
set_env SITE_URL "https://$DOMAIN"
set_env ADDITIONAL_REDIRECT_URLS "https://$DOMAIN/**"
set_env SITE_DOMAIN "$DOMAIN"
set_env PROXY_DOMAIN "$DOMAIN"
set_env ENABLE_PHONE_SIGNUP false
set_env ENABLE_PHONE_AUTOCONFIRM false
set_env FUNCTIONS_VERIFY_JWT false
set_env POOLER_TENANT_ID noon
set_env STUDIO_DEFAULT_ORGANIZATION "Noon"
set_env STUDIO_DEFAULT_PROJECT "Noon Smart Cost Catalog"
chmod 600 .env

log "Deploy user for GitHub Actions"
id "$DEPLOY_USER" >/dev/null 2>&1 || useradd --create-home --shell /bin/bash "$DEPLOY_USER"
usermod -aG docker "$DEPLOY_USER"
home=$(getent passwd "$DEPLOY_USER" | cut -d: -f6)
install -d -m 700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "$home/.ssh"
if [ ! -f "$ROOT/github-deploy-key" ]; then
  ssh-keygen -q -t ed25519 -N "" -C "github-actions@noon-catalog" -f "$ROOT/github-deploy-key"
fi
touch "$home/.ssh/authorized_keys"
grep -qF "$(cut -d' ' -f2 "$ROOT/github-deploy-key.pub")" "$home/.ssh/authorized_keys" \
  || cat "$ROOT/github-deploy-key.pub" >> "$home/.ssh/authorized_keys"
chown "$DEPLOY_USER:$DEPLOY_USER" "$home/.ssh/authorized_keys"; chmod 600 "$home/.ssh/authorized_keys"
chown -R "$DEPLOY_USER:$DEPLOY_USER" "$ROOT"
chmod 600 "$ROOT/github-deploy-key"

log "Firewall: SSH, HTTP, HTTPS only"
ufw allow OpenSSH >/dev/null; ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null; ufw allow 443/udp >/dev/null
ufw --force enable >/dev/null

# Docker publishes ports past ufw, so docker-compose.noon.yml binds the database and Studio to 127.0.0.1 only.
read_env() { grep "^$1=" .env | head -1 | cut -d= -f2-; }
pg_pw=$(read_env POSTGRES_PASSWORD)
host_ip=$(curl -fsS4 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')

cat <<MSG

==================================================================================
 الإعداد خلص. حط القيم دي في GitHub → Settings → Secrets and variables → Actions
==================================================================================

 Variables (تبويب Variables):
   SITE_DOMAIN        = $DOMAIN
   SERVER_ANON_KEY    = $(read_env ANON_KEY)

 Secrets (تبويب Secrets):
   SERVER_HOST        = $host_ip
   SERVER_USER        = $DEPLOY_USER
   SERVER_SSH_KEY     = (محتوى الملف $ROOT/github-deploy-key — اطبعه بـ: sudo cat $ROOT/github-deploy-key)
   SERVER_KNOWN_HOSTS = $(ssh-keyscan -t ed25519 localhost 2>/dev/null | sed "s/^localhost/$host_ip/")
   SERVER_DATABASE_URL= postgresql://postgres:${pg_pw}@127.0.0.1:15432/postgres

   OLD_DATABASE_URL   = (قيمة DATABASE_URL الحالية بتاعة Supabase Cloud)
   FUNCTIONS_GITHUB_TOKEN = (توكن GitHub — راجع deploy/README.md)

 كلمة سر قاعدة البيانات ومفاتيح Supabase كلها في: $SB/.env  (ما تتنشرش)

 الخطوة الجاية: DNS للدومين $DOMAIN → $host_ip ، وبعدين شغّل
 Actions → "Deploy to server" → Run workflow
==================================================================================
MSG
