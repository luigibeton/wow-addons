# questbond-feedback (Cloudflare Worker)

Nimmt die Meldungen aus „Feedback senden“ im Questbond Launcher an. Nur Mitglieder einer
zugelassenen Gruppe können senden. Keine KI, keine Auswertung: Meldungen werden nur als Daten
gespeichert. Design: [Questbond/DESIGN.md](../../Questbond/DESIGN.md), Abschnitt 19.

## Was gespeichert wird (KV-Namespace `FEEDBACK`)

| Schlüssel | Inhalt | Lebensdauer |
| --- | --- | --- |
| `f:<FB-XXXXXX>` | Meldung: Art, Addon, Text, Launcher-Version, Betriebssystem, Textanhänge, Gruppen- und Gerätekennung | 1 Jahr |
| `s:<FB-XXXXXX>` | Screenshot (Bytes) | 1 Jahr |
| `allow:<gruppe>` | `{key}`: HMAC-Schlüssel der zugelassenen Gruppe (aus dem Code abgeleitet, nicht der Code) | bis gelöscht |
| `block:g:<gruppe>`, `block:d:<gerät>` | Sperre | bis gelöscht |
| `n:<gruppe>:<nonce>` | benutzte Nonce (Schutz vor Wiederholung) | 15 Minuten |
| `r:<gruppe>:[<gerät>:]<tag>` | Zähler je Tag | 2 Tage |

Grenzen (`LIMITS` in `src/index.js`): 8 MB je Anfrage, 8000 Zeichen Text, 16 Anhänge zu je
höchstens 1 MB Text und zusammen 3 MB, Screenshot 5 MB (PNG, JPEG, WebP, GIF), 10 Meldungen je
Gerät und Tag, 60 je Gruppe und Tag, Uhrzeit ±5 Minuten. Was nicht signiert, nicht zugelassen,
gesperrt, zu alt, wiederholt oder größer als 8 MB ist, bekommt ein leeres 403 ohne Erklärung.

## Erstes Deploy (Owner)

```sh
cd Companion/feedback
npx wrangler kv namespace create FEEDBACK      # die ausgegebene id in wrangler.toml eintragen
npx wrangler deploy
openssl rand -hex 24 | tee /dev/tty | npx wrangler secret put READ_TOKEN   # Token notieren (Passwortmanager)
```

Danach die eigene Gruppe zulassen. Der Code bleibt auf dem Rechner, zum Worker gehen nur
Gruppenkennung und Schlüssel:

```sh
QB_FEEDBACK_TOKEN=<Lese-Token> node tools/allow-group.mjs --config "<Pfad zur Launcher-config.json>"
# ohne --config fragt das Werkzeug den Code verdeckt ab
```

Pfad der Launcher-Konfiguration: Windows `%AppData%\Questbond\config.json`, macOS
`~/Library/Application Support/Questbond/config.json`. Ab dann zeigt der Launcher den Knopf
(beim nächsten Öffnen des Fensters, spätestens nach 10 Minuten).

## Meldungen lesen (nur mit Lese-Token)

```sh
T=<Lese-Token>; U=https://questbond-feedback.baeblade.workers.dev
curl -s -H "Authorization: Bearer $T" $U/v1/admin/feedback                  # Liste, neueste zuerst
curl -s -H "Authorization: Bearer $T" $U/v1/admin/feedback/FB-XXXXXX        # eine Meldung (JSON)
curl -s -H "Authorization: Bearer $T" $U/v1/admin/feedback/FB-XXXXXX/shot -o shot.png
```

Den Token nie in Dateien im Repo, Tickets oder Chat-Logs schreiben; in Befehlen über eine
Umgebungsvariable übergeben.

## Sperren (ohne neues Release)

```sh
curl -s -X POST -H "Authorization: Bearer $T" -d '{"kind":"device","id":"<gerät>","on":true}' $U/v1/admin/block
curl -s -X POST -H "Authorization: Bearer $T" -d '{"kind":"group","id":"<gruppe>","on":true}' $U/v1/admin/block
# "on":false hebt die Sperre auf
```

Gruppen- und Gerätekennung stehen in jeder Meldung (`group`, `device`).

## Code geleakt: Code wechseln

1. Im Launcher „Gruppencode → Ändern …“ und einen neuen Code erzeugen, nur an die Freunde schicken;
   alle tragen ihn im Launcher ein (der Quest-Abgleich zieht damit ebenfalls um).
2. Neue Gruppe zulassen: `node tools/allow-group.mjs --config …` (wie oben, mit dem neuen Code).
3. Alte Gruppe entfernen: `node tools/allow-group.mjs --remove` und den alten Code eingeben, oder
   `curl -X DELETE -H "Authorization: Bearer $T" $U/v1/admin/allow/<alte gruppe>`.
4. Lese-Token geleakt: `npx wrangler secret put READ_TOKEN` mit einem neuen Wert.

## Tests

`node --test test/` (Node 18+): Signatur, fremde Gruppe, ohne Code, Wiederholung, Zeitfenster,
übergroße Meldungen, Ratenlimit, Sperren, Code-Wechsel, Lese-Token, gleiche Ableitung wie der
Launcher. Ende-zu-Ende mit dem echten Launcher: `Companion/test_feedback_e2e.sh`.
