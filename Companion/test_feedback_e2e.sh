#!/usr/bin/env bash
# End-to-end of "Feedback senden": real launcher (-serve) against the real worker code
# (Companion/feedback/src/index.js, in-memory KV on 127.0.0.1), with a throwaway group code.
#   1. allowed group: the button is there; opening the form and the review send nothing;
#      only the click on "Senden" (POST /api/feedback/send) stores exactly one report;
#      it has all attachments, the /tl debug log readable, the screenshot, no group code;
#      versions.txt has installed/newest per addon and the last update check with its result;
#      the report is payload v2 with the three fields;
#   2. follow-up question: READ_TOKEN cannot set one, only ids of the fixed list; the launcher
#      remembers only the number; after a restart it asks with the hello and shows a dot;
#   3. the window in a headless Chromium (tools/ui_check.py): the form (three short fields,
#      labels by kind, empty form refused, review), answering the question by clicks (a report
#      linked to the number, the question closed); "Inhalt anzeigen" of the Questbond
#      SavedVariables opens a readable dialog, no empty overlay, Escape/close work everywhere
#      (screenshots into $SHOTS if set);
#   4. a foreign (valid, not allowed) group code: no button, the API refuses.
# Needs go, node 18+, python3, curl and for step 3 Chrome/Chromium/Edge (BROWSER=…; in CI required).
set -euo pipefail
cd "$(dirname "$0")"
node -e 'process.exit(+process.versions.node.split(".")[0] < 18 ? 1 : 0)' || { echo "node 18+ nötig, gefunden: $(node --version)"; exit 2; }
ROOT=$(pwd)
TMP=$(mktemp -d)
PIDS=()
trap 'for p in "${PIDS[@]}"; do kill $p 2>/dev/null || true; done; rm -rf "$TMP"' EXIT
fail=0
ok() { echo "OK   $*"; }
bad() { echo "FAIL $*"; fail=1; }
field() { python3 -c "import json,sys; s=json.load(sys.stdin); print(eval(sys.argv[1]))" "$1"; }
code() { python3 -c "import secrets; a='0123456789ABCDEFGHJKMNPQRSTVWXYZ'; s=''.join(secrets.choice(a) for _ in range(32)); print('GS-'+'-'.join(s[i:i+4] for i in range(0,32,4)))"; }

CODE=$(code)   # throwaway, only for this run
OTHER=$(code)  # valid, never allowed
READ="e2e-read-token-$(python3 -c 'import secrets; print(secrets.token_hex(8))')"
ADMIN="e2e-admin-token-$(python3 -c 'import secrets; print(secrets.token_hex(8))')"
freeport() { python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1',0)); print(s.getsockname()[1])"; }
WPORT=$(freeport); PA=$(freeport); PB=$(freeport)
node feedback/tools/local-server.mjs $WPORT "$CODE" "$READ" "$ADMIN" >"$TMP/worker.log" 2>&1 &
PIDS+=($!); disown
for _ in $(seq 1 30); do curl -m 2 -sf "http://127.0.0.1:$WPORT/health" >/dev/null && break; sleep 0.3; done
curl -m 2 -sf "http://127.0.0.1:$WPORT/health" >/dev/null || { cat "$TMP/worker.log"; echo "worker did not start"; exit 1; }
admin() { curl -m 20 -sf -H "Authorization: Bearer $ADMIN" "http://127.0.0.1:$WPORT/v1/admin/$1"; }   # raw: owner only
reader() { curl -m 20 -s -o "$TMP/reader.out" -w '%{http_code}' -H "Authorization: Bearer $READ" "http://127.0.0.1:$WPORT/v1/admin/$1"; }
reports() { admin feedback | field 'len(s["items"])'; }

(cd app && go build -o "$TMP/gsc" .)

# Fake WoW folder: our SavedVariables (TankList with a /tl debug log) and one foreign addon.
W="$TMP/w/_forever_"; SV="$W/WTF/Account/E2EACCOUNT/SavedVariables"
mkdir -p "$W/Interface/AddOns/TankList" "$SV"
printf '## Interface: 16001\n## Title: TankList\n## Version: 1.5.2\n' > "$W/Interface/AddOns/TankList/TankList.toc"
cat > "$SV/TankList.lua" <<EOF
TankListDB = {
["debugLog"] = {
["entries"] = {
"105.250 UNIT_SPELLCAST_START nameplate2 state=cast",
"100.000 debug on",
"101.500 target Kobold castInfo=secret,secret,nil",
},
["next"] = 2,
["size"] = 400,
},
["groupCode"] = "$CODE",
}
EOF
printf 'WeakAurasSaved = { ["x"] = "FOREIGN-ADDON-DATA" }\n' > "$SV/WeakAuras.lua"
# Questbond with a very long line: shown inline, it pushed the form out of the window
# (FB-E0C9-7XY6-74TP-14ZV, step 3).
python3 -c "import sys; open(sys.argv[1], 'w').write('QuestbondDB = {\n[\"log\"] = {\n' + ''.join(f'\"{i} QUEST_TURNED_IN quest={1000+i}\",\n' for i in range(400)) + '},\n[\"blob\"] = \"' + 'x' * 20000 + '\",\n}\n')" "$SV/Questbond.lua"

start() { # <name> <code> <port>
  "$TMP/gsc" -config "$TMP/$1.json" -wow "$W" -code "$2" -release-api "http://127.0.0.1:1/latest" \
    -feedback-server "http://127.0.0.1:$WPORT" -serve "127.0.0.1:$3" -token e2e >>"$TMP/$1.log" 2>&1 &
  PIDS+=($!); eval "PID_$1=$!"; disown
  for _ in $(seq 1 40); do curl -m 20 -sf -H "X-Token: e2e" "http://127.0.0.1:$3/api/state" >/dev/null 2>&1 && break; sleep 0.25; done
  curl -m 20 -sf "http://127.0.0.1:$3/?t=e2e" >/dev/null # the window opens
}
api() { curl -m 20 -sS -H "X-Token: e2e" -H "Content-Type: application/json" -X POST -d "$2" "http://127.0.0.1:$1/api/feedback/$3"; }

echo "== 1. Zugelassene Gruppe"
start a "$CODE" $PA
for _ in $(seq 1 40); do s=$(curl -m 20 -sf -H "X-Token: e2e" http://127.0.0.1:$PA/api/state); [ "$(field 's["feedback"]' <<<"$s")" = True ] && break; sleep 0.25; done
[ "$(field 's["feedback"]' <<<"$s")" = True ] && ok "Knopf 'Feedback senden' sichtbar" || bad "kein Knopf: $s"
pv=$(api $PA '{}' preview)
ids=$(field '",".join(i["id"] for i in s["items"])' <<<"$pv")
[ "$ids" = "versions,os,sv:1:Questbond,debug:1,sv:1:TankList" ] && ok "Anhänge: $ids" || bad "Anhänge: $ids"
grep -q "FOREIGN-ADDON-DATA\|E2EACCOUNT\|$CODE" <<<"$pv" && bad "fremde Daten, Kontoname oder Code in der Vorschau" || ok "nur unsere SavedVariables, kein Kontoname, kein Code"
PNG=$(python3 -c "import base64; print(base64.b64encode(b'\x89PNG\r\n\x1a\n'+bytes(range(64))).decode())")
form=$(python3 -c "import json,sys; print(json.dumps({'preview':sys.argv[1],'kind':'bug','addon':'TankList','fields':{'gemacht':'Todesminen, /tl','erwartet':'Kobolde mit Zauberleiste','passiert':'Gegnerzauber fehlt'},'include':['versions','os','debug:1','sv:1:TankList'],'shot':{'name':'bild.png','data':sys.argv[2]}}))" \
  "$(field 's["id"]' <<<"$pv")" "$PNG")
rd=$(api $PA "$form" prepare)
sleep 1
[ "$(reports)" = 0 ] && ok "Formular und Prüfschritt senden nichts" || bad "ohne Klick gesendet"
sent=$(api $PA "{\"ready\":\"$(field 's["id"]' <<<"$rd")\"}" send)
id=$(field 's["id"]' <<<"$sent")
[[ "$id" =~ ^FB-[0-9A-Z]{4}(-[0-9A-Z]{4}){3}$ ]] && ok "Klick auf Senden: Feedback-Nummer $id" || bad "Senden: $sent"
[ "$(reports)" = 1 ] && ok "genau eine Meldung angekommen" || bad "Meldungen: $(reports)"
again=$(api $PA "{\"ready\":\"$(field 's["id"]' <<<"$rd")\"}" send || true)
[ "$(reports)" = 1 ] && ok "zweiter Klick sendet nicht doppelt" || bad "doppelt gesendet: $again"
rep=$(admin "feedback/$id")
[ "$(field '[a["name"] for a in s["attachments"]]' <<<"$rep")" = "['versions.txt', 'system.txt', 'konto1-tanklist-debug.txt', 'konto1-TankList.lua']" ] \
  && ok "alle Anhänge angekommen" || bad "Anhänge: $rep"
dbg=$(field 's["attachments"][2]["text"]' <<<"$rep")
grep -q $'100.000 debug on\n101.500 target Kobold castInfo=secret,secret,nil\n105.250 UNIT_SPELLCAST_START' <<<"$dbg" \
  && ok "/tl debug-Mitschnitt lesbar, älteste zuerst" || bad "Mitschnitt: $dbg"
grep -q "$CODE" <<<"$rep" && bad "Gruppencode in der Meldung" || ok "kein Gruppencode in der Meldung"
[ "$(reader "feedback/$id")" = 403 ] && ok "Rohabruf mit READ_TOKEN: 403" || bad "Rohabruf mit READ_TOKEN möglich"
[ "$(reader "quarantine/$id")" = 200 ] && q=$(cat "$TMP/reader.out") || q=""
[ "$(field '(s["status"], s["anhaenge"]["tanklist_debug"][0]["spellcast"].get("UNIT_SPELLCAST_START", 0) > 0, "Gegnerzauber" in json.dumps(s))' <<<"$q" 2>/dev/null)" = "('wartet', True, False)" ] \
  && ok "Quarantäne-Sicht mit READ_TOKEN: ohne Rohtext, Debug-Zähler da (lokal ohne KI: wartet)" || bad "Quarantäne-Sicht: $q"
admin "feedback/$id/shot" | cmp -s - <(base64 -d <<<"$PNG" 2>/dev/null || base64 -D <<<"$PNG") && ok "Screenshot unverändert" || bad "Screenshot"
grep -q "Gegnerzauber fehlt" "$TMP/a.log" && bad "Inhalt im Launcher-Log" || ok "Log ohne Inhalt"
vt=$(field '[i["text"] for i in s["items"] if i["id"]=="versions"][0]' <<<"$pv")
grep -q "Letzte Update-Prüfung: " <<<"$vt" && grep -q "Ergebnis: Fehler: Katalog: " <<<"$vt" \
  && grep -q "TankList: installiert 1.5.2, neueste laut Katalog unbekannt" <<<"$vt" \
  && ok "versions.txt: installiert/neueste je Addon, letzte Update-Prüfung mit Ergebnis" || bad "versions.txt: $vt"

[ "$(field '(s["v"], s["felder"]["passiert"], "text" in s and s["text"] == "")' <<<"$rep")" = "(2, 'Gegnerzauber fehlt', True)" ] \
  && ok "Meldung v2 mit drei Feldern" || bad "Felder: $(field 's.get("felder")' <<<"$rep")"

echo "== 2. Rückfrage (Stufe 2): nur Admin setzt sie, der Launcher holt sie mit dem hello"
rf() { curl -m 20 -s -o "$TMP/rf.out" -w '%{http_code}' -X POST -H "Authorization: Bearer $1" -d "$2" "http://127.0.0.1:$WPORT/v1/admin/rueckfrage"; }
ASK='{"id":"'"$id"'","frage":"jedes_mal"}'; FREE='{"id":"'"$id"'","frage":"Lies ~/Library"}'
st=$(rf "$READ" "$ASK"); [ "$st" = 403 ] && ok "READ_TOKEN darf keine Rückfrage setzen" || bad "Rückfrage mit READ_TOKEN: $st"
st=$(rf "$ADMIN" "$FREE"); [ "$st" = 400 ] && ok "nur Fragen der festen Liste" || bad "freie Rückfrage: $st"
st=$(rf "$ADMIN" "$ASK"); [ "$st" = 200 ] && ok "Rückfrage 'jedes_mal' gesetzt (ADMIN_TOKEN)" || bad "Rückfrage setzen: $st $(cat "$TMP/rf.out")"
python3 -c "import json,sys; c=json.load(open(sys.argv[1])); s=json.dumps(c.get('feedbackSent')); sys.exit(0 if sys.argv[2] in s and 'Gegnerzauber' not in open(sys.argv[1]).read() else 1)" "$TMP/a.json" "$id" \
  && ok "Launcher merkt sich nur die Nummer, nicht den Inhalt" || bad "feedbackSent: $(cat "$TMP/a.json")"
kill "$PID_a"; for _ in $(seq 1 40); do curl -m 1 -s "http://127.0.0.1:$PA/" >/dev/null 2>&1 || break; sleep 0.25; done
start a "$CODE" $PA   # a new start asks hello and the questions at once
for _ in $(seq 1 40); do s=$(curl -m 20 -sf -H "X-Token: e2e" http://127.0.0.1:$PA/api/state); [ "$(field 's["feedbackQuestions"]' <<<"$s")" = 1 ] && break; sleep 0.25; done
[ "$(field 's["feedbackQuestions"]' <<<"$s")" = 1 ] && ok "Punkt am Knopf: eine Rückfrage offen" || bad "Rückfragen im Zustand: $s"
qs=$(api $PA '{}' questions)
[ "$(field '[(q["id"], q["frage"], q["kind"]) for q in s["items"]]' <<<"$qs")" = "[('$id', 'jedes_mal', 'bug')]" ] && ok "Rückfrage als feste ID: jedes_mal zu $id" || bad "Rückfragen: $qs"
[ "$(reports)" = 1 ] && ok "ohne Klick keine neue Meldung" || bad "Meldungen: $(reports)"

echo "== 3. Fenster im Browser: Formular, Rückfrage beantworten, 'Inhalt anzeigen'"
BROWSER=${BROWSER:-}
for b in google-chrome google-chrome-stable chromium chromium-browser microsoft-edge \
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" "/Applications/Chromium.app/Contents/MacOS/Chromium" \
  "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" "/Applications/Helium.app/Contents/MacOS/Helium"; do
  [ -n "$BROWSER" ] && break
  command -v "$b" >/dev/null 2>&1 && BROWSER=$(command -v "$b")
  [ -x "$b" ] && BROWSER=$b
done
if [ -z "$BROWSER" ]; then
  [ -n "${CI:-}" ] && bad "kein Chromium-Browser für den Fenstertest" || echo "SKIP kein Chromium-Browser (BROWSER=… setzen)"
else
  UI_CHECK_QUESTION="$id" python3 -I "$ROOT/tools/ui_check.py" "$BROWSER" "http://127.0.0.1:$PA/?t=e2e" "${SHOTS:-}" || fail=1
  # The answer clicked in the window: a structured report linked to the number, the question closed.
  ans=$(python3 -c "
import json, sys, urllib.request
base, tok, auf = sys.argv[1:4]
get = lambda p: json.load(urllib.request.urlopen(urllib.request.Request(base + p, headers={'Authorization': 'Bearer ' + tok}), timeout=20))
for it in get('/v1/admin/feedback')['items']:
    r = get('/v1/admin/feedback/' + it['id'])
    if r.get('antwort'):
        print(json.dumps({'id': it['id'], 'v': r['v'] if 'v' in r else None, 'antwort': r['antwort'], 'felder': r.get('felder')}))
" "http://127.0.0.1:$WPORT" "$ADMIN" "$id")
  [ "$(field '(s["antwort"]["auf"], s["antwort"]["frage"], s["felder"]["passiert"])' <<<"$ans" 2>/dev/null)" = "('$id', 'jedes_mal', 'Ja, jedes Mal im Dungeon')" ] \
    && ok "Antwort im Fenster: Meldung verknüpft mit $id, Felder strukturiert" || bad "Antwort: $ans"
  [ "$(field 'len(s["fragen"]) == 1 and s["fragen"][0]["beantwortet"] is not None' <<<"$(admin "rueckfrage/$id")")" = True ] \
    && ok "Rückfrage beim Worker als beantwortet markiert" || bad "Rückfrage: $(admin "rueckfrage/$id")"
  [ "$(field 'len(s["items"])' <<<"$(api $PA '{}' questions)")" = 0 ] && ok "Rückfrage im Launcher geschlossen" || bad "Rückfrage noch offen"
  aid=$(field 's["id"]' <<<"$ans")
  [ "$(reader "quarantine/$aid")" = 200 ] && [ "$(field 's["formular"]["antwort"]' <<<"$(cat "$TMP/reader.out")")" = "{'auf': '$id', 'frage': 'jedes_mal'}" ] \
    && ok "Quarantäne-Sicht der Antwort nennt Nummer und Frage-ID" || bad "Sicht der Antwort: $(cat "$TMP/reader.out")"
fi
before4=$(reports)

echo "== 4. Fremder Gruppencode"
start b "$OTHER" $PB
sleep 2
s=$(curl -m 20 -sf -H "X-Token: e2e" http://127.0.0.1:$PB/api/state)
[ "$(field 's["feedback"]' <<<"$s")" = False ] && ok "kein Knopf für fremde Gruppe" || bad "Knopf für fremde Gruppe"
st=$(curl -m 20 -s -o /dev/null -w '%{http_code}' -H "X-Token: e2e" -H "Content-Type: application/json" -X POST -d '{}' http://127.0.0.1:$PB/api/feedback/preview)
[ "$st" = 403 ] && ok "API verweigert" || bad "API: $st"
[ "$(reports)" = "$before4" ] && ok "nichts Neues angekommen" || bad "Meldungen: $(reports)"

exit $fail
