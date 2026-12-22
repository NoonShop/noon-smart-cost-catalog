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
