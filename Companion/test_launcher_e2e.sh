#!/usr/bin/env bash
# End-to-end of the launcher window (Owner 05.12.: addons only after a click on "Install"):
# real app in -serve mode against a local fake GitHub release built from the repo's addons.
#   1. empty WoW folder: after the start the catalog is loaded and nothing is installed,
#      the group sync is off (Questbond not installed);
#   2. click "Install" on Questbond (POST /api/action): Questbond is there, TankList is not;
#   3. a WoW folder with the old Hearthbound: Questbond is installed by itself (takeover).
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(pwd)
TMP=$(mktemp -d)
PIDS=()
trap 'for p in "${PIDS[@]}"; do kill $p 2>/dev/null || true; done; rm -rf "$TMP"' EXIT

# Fake release: addons.json, Questbond.zip, TankList.zip, SHA256SUMS + a "latest" JSON.
REL="$TMP/rel"; mkdir -p "$REL/dl"
(cd "$ROOT/.." && for a in Questbond TankList; do zip -qr9 "$REL/dl/$a.zip" "$a" -x "$a/tests/*" "$a/DESIGN.md" "$a/README.md"; done)
launcher_version=$(awk -F '"' '/^const Version = / { print $2 }' "$ROOT/app/main.go")
python3 -I "$ROOT/tools/catalog.py" v9.9.9 "$launcher_version" "$REL/dl" "$ROOT/../Questbond" "$ROOT/../TankList" > "$REL/dl/addons.json"
sha=sha256sum; command -v sha256sum >/dev/null || sha="shasum -a 256"
(cd "$REL/dl" && $sha addons.json Questbond.zip TankList.zip > SHA256SUMS)
RPORT=8798
python3 - "$REL" "$RPORT" <<'PY'
import json, os, sys
rel, port = sys.argv[1], sys.argv[2]
assets = [{"name": n, "browser_download_url": f"http://127.0.0.1:{port}/dl/{n}"} for n in sorted(os.listdir(rel + "/dl"))]
json.dump({"tag_name": "v9.9.9", "assets": assets}, open(rel + "/latest", "w"))
PY
python3 -m http.server $RPORT --bind 127.0.0.1 --directory "$REL" >"$TMP/http.log" 2>&1 &
PIDS+=($!); disown
for _ in $(seq 1 30); do curl -sf "http://127.0.0.1:$RPORT/latest" >/dev/null && break; sleep 0.3; done

(cd app && go build -o "$TMP/gsc" .)

fail=0
ok() { echo "OK   $*"; }
bad() { echo "FAIL $*"; fail=1; }
state() { curl -sf -H "X-Token: e2e" "http://127.0.0.1:$1/api/state"; }
field() { python3 -c "import json,sys; s=json.load(sys.stdin); print(eval(sys.argv[1]))" "$1"; }
# start <name> <wow> <port>: launcher with its own config, waits until the catalog is loaded.
start() {
  "$TMP/gsc" -config "$TMP/$1.json" -wow "$2" -code GS-TEST-TEST-TEST -release-api "http://127.0.0.1:$RPORT/latest" \
    -serve "127.0.0.1:$3" -token e2e >"$TMP/$1.log" 2>&1 &
  PIDS+=($!); disown
  for _ in $(seq 1 60); do
    s=$(state "$3" 2>/dev/null || true)
    if [ -n "$s" ] && [ "$(field 's["release"]!="" and s["busy"]==""' <<<"$s")" = True ]; then return; fi
    sleep 0.5
  done
  cat "$TMP/$1.log"; echo "launcher $1 did not load the catalog"; exit 1
}

echo "== 1. Erster Start mit leerem WoW-Ordner"
W1="$TMP/w1/_forever_"; mkdir -p "$W1/Interface/AddOns" "$W1/WTF"
start a "$W1" 8781
s=$(state 8781)
[ -z "$(ls -A "$W1/Interface/AddOns")" ] && ok "nach dem Start nichts installiert" || bad "installiert ohne Klick: $(ls "$W1/Interface/AddOns")"
[ "$(field '[a["state"] for a in s["addons"]]' <<<"$s")" = "['missing', 'missing']" ] && ok "beide Addons 'Nicht installiert'" || bad "$s"
[ "$(field 's["questbond"] or not s["autoUpdate"]' <<<"$s")" = False ] && ok "Abgleich aus, Addon-Auto-Update an" || bad "$s"
grep -q "installiert" "$TMP/a.log" && bad "Log meldet eine Installation: $(cat "$TMP/a.log")" || ok "Log ohne Installation"

echo "== 2. Klick auf 'Installieren' bei Questbond"
curl -sf -X POST -H "X-Token: e2e" -H "Content-Type: application/json" -d '{"action":"install","name":"Questbond"}' \
  "http://127.0.0.1:8781/api/action"
for _ in $(seq 1 40); do s=$(state 8781); [ "$(field 's["busy"]=="" and s["questbond"]' <<<"$s")" = True ] && break; sleep 0.25; done
[ -f "$W1/Interface/AddOns/Questbond/Questbond.toc" ] && ok "Questbond nach dem Klick installiert" || bad "Questbond fehlt"
[ ! -e "$W1/Interface/AddOns/TankList" ] && ok "TankList bleibt aus" || bad "TankList mitinstalliert"
[ "$(field 's["questbond"]' <<<"$s")" = True ] && ok "Abgleich jetzt möglich" || bad "$s"

echo "== 3. WoW-Ordner mit dem alten Hearthbound: Questbond als Ersatz"
W2="$TMP/w2/_forever_"; mkdir -p "$W2/Interface/AddOns/Hearthbound" "$W2/WTF"
printf '## Interface: 11508\n## Title: Hearthbound\n## Author: Bibi\n## Version: 0.5.0\n' > "$W2/Interface/AddOns/Hearthbound/Hearthbound.toc"
start b "$W2" 8782
s=$(state 8782)
[ -f "$W2/Interface/AddOns/Questbond/Questbond.toc" ] && ok "Questbond ersetzt Hearthbound" || bad "keine Übernahme"
[ ! -e "$W2/Interface/AddOns/TankList" ] && ok "TankList nicht installiert" || bad "TankList bei der Übernahme installiert"
[ "$(field 's["takeover"]' <<<"$s")" = Hearthbound ] && ok "Fenster erklärt die Übernahme" || bad "$s"

exit $fail
