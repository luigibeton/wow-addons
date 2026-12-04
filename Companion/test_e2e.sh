#!/usr/bin/env bash
# End-to-end: real worker (wrangler dev, local KV) or a given SERVER URL, real app, real
# addon code in a fake client. Anna and Bert are never online at the same time and still
# see each other.
#   Companion/test_e2e.sh                 # local wrangler dev
#   SERVER=https://… Companion/test_e2e.sh  # against a deployed worker
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(pwd)
TMP=$(mktemp -d)
trap '[ -n "${DEV_PID:-}" ] && kill $DEV_PID 2>/dev/null; rm -rf "$TMP"' EXIT

if [ -z "${SERVER:-}" ]; then
  PORT=8799
  (cd server && npx --yes wrangler@3.114.0 dev --port $PORT --persist-to "$TMP/kv" >"$TMP/dev.log" 2>&1) &
  DEV_PID=$!
  for _ in $(seq 1 60); do curl -sf "http://127.0.0.1:$PORT/health" >/dev/null && break; sleep 1; done
  SERVER="http://127.0.0.1:$PORT"
fi
echo "server: $SERVER"

(cd app && go build -o "$TMP/gsc" .)
mkwow() { mkdir -p "$1/Interface/AddOns/GruppenStand" "$1/WTF/Account"; cp "$ROOT/../GruppenStand/GruppenStand.toc" "$1/Interface/AddOns/GruppenStand/"; }
A="$TMP/pcA/World of Warcraft/_forever_"; B="$TMP/pcB/World of Warcraft/_forever_"
mkwow "$A"; mkwow "$B"
CODE=$("$TMP/gsc" -config "$TMP/a.json" -server "$SERVER" -wow "$A" -newcode -once | sed -n 's/^Neuer Gruppencode (new group code): //p')
echo "Gruppencode: $CODE"
app() { "$TMP/gsc" -config "$TMP/$1.json" -server "$SERVER" -code "$CODE" -wow "$2" -once; }
play() { (cd "$ROOT/../GruppenStand" && lua tests/e2e_play.lua "$@"); }

echo "== 1. Anna spielt (Bert offline), loggt aus; App A lädt hoch"
play "$A" ANNA Anna Realm 1 300 Bert-Realm | tee "$TMP/a1.txt"
app a "$A"
echo "== 2. Bert spielt (Anna offline), loggt aus; App B lädt hoch und holt Anna"
play "$B" BERT Bert Realm 100 180 Anna-Realm | tee "$TMP/b1.txt"
app b "$B"
echo "== 3. Bert loggt wieder ein: sieht Anna"
play "$B" BERT Bert Realm 100 180 | tee "$TMP/b2.txt"
echo "== 4. App A holt Bert; Anna loggt ein: sieht Bert"
app a "$A"
play "$A" ANNA Anna Realm 1 300 | tee "$TMP/a2.txt"

fail=0
annaOwn=$(grep '^HAVE Anna-Realm' "$TMP/a1.txt")
bertOwn=$(grep '^HAVE Bert-Realm' "$TMP/b1.txt")
grep -qxF "$annaOwn" "$TMP/b2.txt" && echo "OK Bert sieht Anna: $annaOwn" || { echo "FAIL Bert sieht Anna nicht"; fail=1; }
grep -qxF "$bertOwn" "$TMP/a2.txt" && echo "OK Anna sieht Bert: $bertOwn" || { echo "FAIL Anna sieht Bert nicht"; fail=1; }
grep -q "n=300" <<<"$annaOwn" && grep -q "n=81" <<<"$bertOwn" || { echo "FAIL Questzahl"; fail=1; }
exit $fail
