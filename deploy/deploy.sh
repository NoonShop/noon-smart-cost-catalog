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
cp "$ROOT"/deploy/docker-compose.noon*.yml "$SB/"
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
# the Caddyfile is a single-file mount: a new copy is a new file the running container can't see,
# so a reload would keep the old routes — recreate Caddy so it reads the new one
docker compose up -d --no-deps --force-recreate caddy

# 5. check: the catalog itself first, then the public address
envv() { grep "^$1=" .env | tail -1 | cut -d= -f2- | tr -d "'"; }
domain=$(envv SITE_DOMAIN); anon=$(envv ANON_KEY); mode=$(envv DEPLOY_MODE)
if [ "$mode" = hestia ]; then
  base="http://127.0.0.1:$(envv NOON_HTTP_PORT)"; host=(-H "Host: $domain")
else
  base="https://$domain"; host=()
fi
ok=no
for i in $(seq 1 30); do
  if curl -fsS -o /dev/null "${host[@]}" "$base/auth/v1/health" -H "apikey: $anon" \
     && curl -fsS -o /dev/null "${host[@]}" "$base/"; then ok=yes; break; fi
  sleep 5
done
if [ "$ok" != yes ]; then
  echo "The catalog did not answer on $base"; docker compose ps; docker compose logs --tail=30 caddy api-gw auth rest
  exit 1
fi
echo "OK: catalog running ($base)"
if [ "$mode" = hestia ]; then
  if curl -fsS -o /dev/null --max-time 15 "https://$domain/auth/v1/health" -H "apikey: $anon"; then
    echo "OK: https://$domain"
  else
    echo "::warning::The catalog runs, but https://$domain does not answer yet — check its DNS and SSL in Hestia (WEB → $domain)"
  fi
fi
