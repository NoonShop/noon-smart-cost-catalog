#!/usr/bin/env bash
# Runs ON THE SERVER as the deploy user, started by .github/workflows/deploy-server.yml after it copied:
#   /opt/noon-catalog/site/           the built web app
#   /opt/noon-catalog/functions-src/  supabase/functions from the repo
#   /opt/noon-catalog/deploy/         this folder
#   /opt/noon-catalog/runtime.env     values from GitHub secrets (SMTP, GitHub token), deleted at the end
set -euo pipefail
ROOT=/opt/noon-catalog
SB="$ROOT/supabase"
cd "$SB"
[ -f .env ] || { echo "Supabase is not set up — run deploy/server-setup.sh first"; exit 1; }

# 1. values from GitHub secrets → .env (only the keys sent; empty values are skipped so nothing is wiped)
if [ -f "$ROOT/runtime.env" ]; then
  while IFS='=' read -r k v; do
    [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    [ -n "$v" ] || continue
    case "$v" in *"'"*|*$'\n'*) echo "skip $k: unsupported character"; continue;; esac
    grep -v "^$k=" .env > .env.tmp || true
    printf "%s='%s'\n" "$k" "$v" >> .env.tmp
    mv .env.tmp .env
  done < "$ROOT/runtime.env"
  rm -f "$ROOT/runtime.env"
  chmod 600 .env
fi

# 2. our compose layer + Caddy config
cp "$ROOT/deploy/docker-compose.noon.yml" "$SB/docker-compose.noon.yml"
install -D -m 644 "$ROOT/deploy/Caddyfile" "$SB/volumes/noon/Caddyfile"

# 3. edge functions (keep the official router "main"; replace ours)
for dir in "$ROOT"/functions-src/*/; do
  name=$(basename "$dir")
  [ "$name" = main ] && continue
  rm -rf "$SB/volumes/functions/$name"
  cp -r "$dir" "$SB/volumes/functions/$name"
done

# 4. start / update
docker compose pull --quiet caddy || true
docker compose up -d --remove-orphans
docker compose restart functions
docker compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile || docker compose restart caddy

# 5. check
domain=$(grep '^SITE_DOMAIN=' .env | cut -d= -f2- | tr -d "'")
anon=$(grep '^ANON_KEY=' .env | cut -d= -f2- | tr -d "'")
for i in $(seq 1 30); do
  if curl -fsS -o /dev/null "https://$domain/auth/v1/health" -H "apikey: $anon"; then
    curl -fsS -o /dev/null "https://$domain/" && { echo "OK: https://$domain"; exit 0; }
  fi
  sleep 5
done
echo "Site did not answer on https://$domain — check DNS and: docker compose ps / docker compose logs caddy"
docker compose ps
exit 1
