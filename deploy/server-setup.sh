#!/usr/bin/env bash
# One-time setup of the catalog on a server (Ubuntu/Debian, run as root):
#   - installs Docker and self-hosted Supabase (official release, pinned below) in /opt/noon-catalog/supabase
#   - points it at your domain
#   - creates the "deploy" user that GitHub Actions uses over SSH (deploy + database tunnel)
#   - adds 4 GB of swap if the server has none
# Two modes, chosen automatically:
#   standalone  a server of its own: Caddy on 80/443 with its own HTTPS certificate, firewall 22/80/443 only
#   hestia      a shared server with HestiaCP (found in /usr/local/hestia): Hestia keeps 80/443, its sites,
#               mail and firewall untouched; the script adds the domain in Hestia with a template that passes
#               it to the catalog on 127.0.0.1:8090, and asks Hestia for a Let's Encrypt certificate
# At the end it prints the values to put in GitHub (Settings → Secrets and variables → Actions).
#
# Usage:  sudo bash server-setup.sh system.example.com
# Safe to run again: it keeps existing keys and passwords.
set -euo pipefail

DOMAIN="${1:-}"
SUPABASE_REF="${SUPABASE_REF:-self-hosted/v0.8.6}"
ROOT=/opt/noon-catalog
SB="$ROOT/supabase"
DEPLOY_USER=deploy
HESTIA=/usr/local/hestia
NOON_HTTP_PORT="${NOON_HTTP_PORT:-8090}"
if [ -x "$HESTIA/bin/v-list-users" ]; then MODE=hestia; else MODE=standalone; fi

die() { echo "ERROR: $*" >&2; exit 1; }
log() { echo "===> $*"; }

[ "$(id -u)" = 0 ] || die "run as root (sudo bash $0 <domain>)"
[[ "$DOMAIN" =~ ^[a-z0-9.-]+\.[a-z]{2,}$ ]] || die "usage: sudo bash $0 <domain>   e.g. catalog.example.com"
. /etc/os-release
case "$ID ${ID_LIKE:-}" in *ubuntu*|*debian*) ;; *) die "Ubuntu or Debian only (found: $ID)";; esac

log "Mode: $MODE"
avail_mb=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
[ "$avail_mb" -ge 2000 ] || echo "WARNING: only ${avail_mb} MB RAM available — the catalog needs about 1.5 GB." >&2

# first run only: nothing else on the server may already use our ports or container names
if [ ! -f "$SB/.env" ] && command -v docker >/dev/null 2>&1; then
  if timeout -k 10 30 docker ps -a --format '{{.Names}}' | grep -qE '^(supabase-|noon-caddy$|realtime-dev\.supabase)'; then
    die "this server already has containers named supabase-* / noon-caddy (another project?) — stop, nothing changed"
  fi
fi
if [ ! -f "$SB/.env" ]; then
  ports="54322"; [ "$MODE" = hestia ] && ports="$ports $NOON_HTTP_PORT" || ports="$ports 80 443"
  for p in $ports; do
    if ss -ltnH "sport = :$p" | grep -q .; then
      die "port $p is already in use on this server — nothing changed (hestia mode: run again with NOON_HTTP_PORT=<free port>)"
    fi
  done
fi

log "Base packages"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -qq -y git openssl jq curl rsync ca-certificates >/dev/null

if [ -z "$(swapon --show --noheadings)" ]; then
  log "Adding 4 GB swap (/swapfile) — protects every program on the server when memory runs short"
  fallocate -l 4G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=4096 status=none
  chmod 600 /swapfile && mkswap -q /swapfile && swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  sysctl -q vm.swappiness=10; echo 'vm.swappiness=10' > /etc/sysctl.d/90-noon-swap.conf
fi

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
set_env COMPOSE_FILE "docker-compose.yml:docker-compose.noon.yml:docker-compose.noon-$MODE.yml"
set_env DEPLOY_MODE "$MODE"
if [ "$MODE" = hestia ]; then set_env SITE_ADDRESS ":80"; set_env NOON_HTTP_PORT "$NOON_HTTP_PORT"; else set_env SITE_ADDRESS "$DOMAIN"; fi
set_env FUNCTIONS_MEMORY_LIMIT 512m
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

# Docker publishes ports past any firewall, so the compose files bind the database, Studio and (hestia) Caddy
# to 127.0.0.1 only.
if [ "$MODE" = standalone ]; then
  log "Firewall: SSH, HTTP, HTTPS only"
  DEBIAN_FRONTEND=noninteractive apt-get install -qq -y ufw >/dev/null
  ufw allow OpenSSH >/dev/null; ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null; ufw allow 443/udp >/dev/null
  ufw --force enable >/dev/null
else
  log "HestiaCP: web domain $DOMAIN → 127.0.0.1:$NOON_HTTP_PORT"
  . "$HESTIA/conf/hestia.conf"
  HUSER="${HESTIA_USER:-$("$HESTIA/bin/v-list-users" plain | awk -F'\t' '$1 != "" {print $1; exit}')}"
  if [ -n "${PROXY_SYSTEM:-}" ]; then
    tdir="$HESTIA/data/templates/web/nginx"; port='%proxy_port%'; sport='%proxy_ssl_port%'; tplcmd=v-change-web-domain-proxy-tpl
  else
    tdir="$HESTIA/data/templates/web/nginx/php-fpm"; port='%web_port%'; sport='%web_ssl_port%'; tplcmd=v-change-web-domain-tpl
  fi
  write_tpl() {  # write_tpl <file> <listen line> <include before location> <include at end>
    cat > "$1" <<'TPL'
# Noon Smart Cost Catalog → Docker on 127.0.0.1:NOON_PORT (written by noon-smart-cost-catalog/deploy/server-setup.sh)
server {
	LISTEN_LINE
	server_name %domain_idn% %alias_idn%;
	error_log   /var/log/%web_system%/domains/%domain%.error.log error;
	SSL_LINES
	include %home%/%user%/conf/web/%domain%/FIRST_INCLUDE;

	client_max_body_size 50m;

	location / {
		proxy_pass         http://127.0.0.1:NOON_PORT;
		proxy_http_version 1.1;
		proxy_set_header   Host $host;
		proxy_set_header   X-Real-IP $remote_addr;
		proxy_set_header   X-Forwarded-For $proxy_add_x_forwarded_for;
		proxy_set_header   X-Forwarded-Proto $scheme;
		proxy_set_header   Upgrade $http_upgrade;
		proxy_set_header   Connection "upgrade";
		proxy_read_timeout 300s;
	}

	include %home%/%user%/conf/web/%domain%/LAST_INCLUDE;
}
TPL
    sed -i -e "s|NOON_PORT|$NOON_HTTP_PORT|g" -e "s|LISTEN_LINE|$2|" -e "s|FIRST_INCLUDE|$3|" -e "s|LAST_INCLUDE|$4|" "$1"
    if [ "${5:-}" = ssl ]; then
      sed -i 's|^\tSSL_LINES$|\tssl_certificate     %ssl_pem%;\n\tssl_certificate_key %ssl_key%;|' "$1"
    else
      sed -i '/^\tSSL_LINES$/d' "$1"
    fi
  }
  write_tpl "$tdir/noon-catalog.tpl"  "listen      %ip%:$port;"       "nginx.forcessl.conf*" "nginx.conf_*"
  write_tpl "$tdir/noon-catalog.stpl" "listen      %ip%:$sport ssl;"  "nginx.hsts.conf*"     "nginx.ssl.conf_*" ssl
  if ! "$HESTIA/bin/v-list-web-domain" "$HUSER" "$DOMAIN" >/dev/null 2>&1; then
    "$HESTIA/bin/v-add-web-domain" "$HUSER" "$DOMAIN"
    "$HESTIA/bin/v-delete-web-domain-alias" "$HUSER" "$DOMAIN" "www.$DOMAIN" no >/dev/null 2>&1 || true
  fi
  "$HESTIA/bin/$tplcmd" "$HUSER" "$DOMAIN" noon-catalog
  HESTIA_SSL=ok
  if ! "$HESTIA/bin/v-list-web-domain" "$HUSER" "$DOMAIN" plain | grep -qi letsencrypt; then
    "$HESTIA/bin/v-add-letsencrypt-domain" "$HUSER" "$DOMAIN" || HESTIA_SSL=failed
  fi
  [ "$HESTIA_SSL" = ok ] && "$HESTIA/bin/v-add-web-domain-ssl-force" "$HUSER" "$DOMAIN" >/dev/null 2>&1 || true
fi
read_env() { grep "^$1=" .env | head -1 | cut -d= -f2-; }
pg_pw=$(read_env POSTGRES_PASSWORD)
host_ip=$(curl -fsS4 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')

ssl_note=""
[ "${HESTIA_SSL:-}" = failed ] && ssl_note="
 ⚠ شهادة HTTPS ماطلعتش (غالبًا الـ DNS لسه ماوصلش). بعد ما يوصل: Hestia → WEB → $DOMAIN → Edit
   → علّم على Enable SSL و Use Lets Encrypt → Save"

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

 الخطوة الجاية: اتأكد إن DNS للدومين $DOMAIN بيشاور على $host_ip ، وبعدين شغّل
 Actions → "Deploy to server" → Run workflow
$ssl_note
==================================================================================
MSG
