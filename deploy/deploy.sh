#!/usr/bin/env bash
# Runs ON THE SERVER as the deploy user, started by .github/workflows/deploy-server.yml after it copied:
#   /opt/noon-catalog/site/           the built web app
#   /opt/noon-catalog/functions-src/  supabase/functions from the repo
#   /opt/noon-catalog/deploy/         this folder
#   /opt/noon-catalog/runtime.env     values from GitHub secrets (SMTP, GitHub token), deleted at the end
#
# Every docker command here has a time limit: the server is shared with other systems, and a docker command
# that hangs (seen 2026-12-19: two `docker logs` ran for 3 days and kept dockerd at full CPU) must never outlive
# the deploy. The workflow also wraps this whole script in `timeout`, and step 7 checks nothing is left behind.
set -euo pipefail
ROOT=/opt/noon-catalog
SB="$ROOT/supabase"
cd "$SB"
[ -f .env ] || { echo "Supabase is not set up — run deploy/server-setup.sh first"; exit 1; }

# dc <seconds> <docker compose args…>  /  dk <seconds> <docker args…>   — never wait longer than that
dc() { local t="$1"; shift; timeout -k 15 "$t" docker compose "$@"; }
dk() { local t="$1"; shift; timeout -k 15 "$t" docker "$@"; }

# 0. backup of the settings this script changes (kept: the last 10 deploys)
bk="$ROOT/backups/config-$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$bk"
cp -p .env "$bk/supabase.env" 2>/dev/null || true
cp -p docker-compose.noon*.yml "$bk/" 2>/dev/null || true
cp -p volumes/noon/Caddyfile "$bk/" 2>/dev/null || true
[ -f "$ROOT/runner/docker-compose.yml" ] && cp -p "$ROOT/runner/docker-compose.yml" "$bk/runner-docker-compose.yml"
chmod -R go-rwx "$ROOT/backups"
ls -1dt "$ROOT"/backups/config-* 2>/dev/null | tail -n +11 | xargs -r rm -rf
echo "settings backed up to $bk"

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
dc 300 pull --quiet caddy || true
dc 600 up -d --remove-orphans
dc 120 restart functions
# the Caddyfile is a single-file mount: a new copy is a new file the running container can't see,
# so a reload would keep the old routes — recreate Caddy so it reads the new one
dc 120 up -d --no-deps --force-recreate caddy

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
  if curl -fsS -o /dev/null --max-time 10 "${host[@]}" "$base/auth/v1/health" -H "apikey: $anon" \
     && curl -fsS -o /dev/null --max-time 10 "${host[@]}" "$base/"; then ok=yes; break; fi
  sleep 5
done
if [ "$ok" != yes ]; then
  echo "The catalog did not answer on $base"; dc 30 ps || true; dc 30 logs --no-color --tail=30 caddy api-gw auth rest || true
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

# 6. the server's GitHub runner (noon-runner): limits, restart policy and log size from deploy/runner/docker-compose.yml.
#    Applied only when it isn't running a job (a recreate would cut the job off); otherwise at the next deploy.
if [ -f "$ROOT/runner/runner.env" ]; then
  install -D -m 644 "$ROOT/deploy/runner/docker-compose.yml" "$ROOT/runner/docker-compose.yml"
  rc() { timeout -k 15 "$1" docker compose -p noon-runner -f "$ROOT/runner/docker-compose.yml" "${@:2}"; }
  managed=$(dk 15 inspect noon-runner --format '{{index .Config.Labels "com.docker.compose.project"}}' 2>/dev/null || true)
  if dk 15 top noon-runner -eo args 2>/dev/null | grep -q 'Runner.Worker'; then
    echo "::notice::noon-runner is running a job — its new limits apply at the next deploy"
  else
    # first time: the old container was made with `docker run`; compose can only take over a container it made
    [ -n "$managed" ] || dk 60 rm -f noon-runner >/dev/null 2>&1 || true
    rc 300 up -d --remove-orphans
    # it keeps its registration (noon-runner-data); wait until it listens again, so a broken runner is seen now
    listening=no
    for i in $(seq 1 24); do
      if dk 10 logs --since 3m noon-runner 2>&1 | grep -q 'Listening for Jobs'; then listening=yes; break; fi
      sleep 5
    done
    [ "$listening" = yes ] && echo "OK: noon-runner is listening for jobs" \
      || echo "::error::noon-runner did not come back to 'Listening for Jobs' in 2 minutes — run «Server runner (status)»"
    echo "OK: noon-runner $(dk 15 inspect noon-runner --format 'cpus={{.HostConfig.NanoCpus}} mem={{.HostConfig.Memory}} restart={{.HostConfig.RestartPolicy.Name}} log={{index .HostConfig.LogConfig.Config "max-size"}}x{{index .HostConfig.LogConfig.Config "max-file"}}')"
  fi
fi

# 7. nothing of ours may be left running: docker logs / exec / attach started by this user that outlived their command
left=$(pgrep -u "$(id -u)" -af 'docker( compose)? (logs|exec|attach|events|stats|wait)' | grep -v "^$$ " || true)
if [ -n "$left" ]; then
  echo "::warning::leftover docker commands found and stopped:"; echo "$left"
  echo "$left" | awk '{print $1}' | xargs -r kill 2>/dev/null || true
  sleep 2
  echo "$left" | awk '{print $1}' | xargs -r kill -9 2>/dev/null || true
fi
others=$(pgrep -af 'docker( compose)? (logs|exec|attach)' | grep -v "^$$ " || true)
[ -z "$others" ] || { echo "note: docker commands of other users still running (not touched):"; echo "$others" | cut -c1-160; }
echo "OK: no leftover docker commands of ours"
