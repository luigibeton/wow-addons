# questbond-feedback (Cloudflare Worker)

Nimmt die Meldungen aus „Feedback senden“ im Questbond Launcher an. Nur Mitglieder einer
zugelassenen Gruppe können senden. Keine KI, keine Auswertung: Meldungen werden nur als Daten
gespeichert. Design: [Questbond/DESIGN.md](../../Questbond/DESIGN.md), Abschnitt 19.

## Was gespeichert wird

KV-Namespace `FEEDBACK`:

| Schlüssel | Inhalt | Lebensdauer |
| --- | --- | --- |
| `f:<FB-XXXX-XXXX-XXXX-XXXX>` | Meldung: Art, Addon, Text, Launcher-Version, Betriebssystem, Textanhänge, Gruppen- und Gerätekennung, `rid` | 1 Jahr |
| `s:<FB-XXXX-XXXX-XXXX-XXXX>` | Screenshot (Bytes) | 1 Jahr |
| `allow:<gruppe>` | `{key}`: HMAC-Schlüssel der zugelassenen Gruppe (aus dem Code abgeleitet, nicht der Code) | bis gelöscht |
| `block:g:<gruppe>`, `block:d:<gerät>` | Sperre | bis gelöscht |

Die Feedback-Nummer `FB-XXXX-XXXX-XXXX-XXXX` hat 80 Zufallsbits und ist global eindeutig: Der
Worker nimmt nur eine Nummer, unter der noch keine Meldung liegt, und überschreibt nie eine
bestehende (Test „feedback numbers“ mit erzwungener Kollision zweier Gruppen).

Durable Object `Guard` (SQLite, Free-Plan), eines je Gruppe, Tabelle `kv`:

| Schlüssel | Inhalt | Lebensdauer |
| --- | --- | --- |
| `n:<nonce>` | benutzte Nonce (Schutz vor Wiederholung) | 15 Minuten |
| `c:<tag>`, `c:<tag>:<gerät>` | Zähler je Gruppe bzw. Gerät und Tag | 2 Tage |
| `rid:<rid>` | Feedback-Nummer je Launcher-Meldung (Wiederholung nach Zeitüberschreitung) | 7 Tage |

Warum ein Durable Object: KV-`get`/`put` ist nicht atomar, und ein Schreiben ist an anderen
Standorten erst nach bis zu 60 Sekunden sichtbar. Parallele oder an mehreren Standorten
nachgespielte Meldungen kämen durch, die Tageslimits ließen sich überschreiten. Ein Durable Object
bearbeitet eine Anfrage nach der anderen, und `admit()` prüft und schreibt Nonce, Zähler und `rid`
in einem synchronen SQLite-Schritt. Belegt durch die Tests „parallel replays“ und „parallel
reports cannot exceed the daily limit“ sowie einen lokalen Lauf mit `wrangler dev` (5 parallele
Wiederholungen: genau eine gespeichert).

Restrisiko, bewusst hingenommen: Zulassung und Sperren liegen in KV. Eine neue Sperre oder eine
entfernte Zulassung wirkt an anderen Standorten erst nach bis zu 60 Sekunden.

Grenzen (`LIMITS` in `src/index.js`, gleiche Werte im Launcher, der vorher selbst prüft und „zu
groß“ meldet): 12 MB je Anfrage, 8000 Zeichen Text, 32 Anhänge zu je höchstens 1 MB Text und
zusammen 3 MB, Screenshot 5 MB (PNG, JPEG, WebP, GIF), 10 Meldungen je Gerät und Tag, 60 je
Gruppe und Tag, Uhrzeit ±5 Minuten. Reihenfolge: erst Kopfzeilen, Zeitfenster, Länge laut
`Content-Length`, Zulassung und Sperren; erst dann wird der Inhalt gelesen, als Strom, der bei
12 MB abbricht (auch ohne `Content-Length`, z. B. chunked). Was nicht signiert, nicht zugelassen,
gesperrt, zu alt, wiederholt oder zu groß ist, bekommt ein leeres 403 ohne Erklärung.

## Entscheidungen des Owners (05.12.2026)

- **`/v1/hello` ohne Klick bleibt.** Ohne Klick fragt der Launcher signiert bei unserem
  eigenen Feedback-Worker, ob die Gruppe zugelassen ist (`/v1/hello`). Zeitpunkte: beim Start des
  Launchers, bei jeder Update-Prüfung (`Launcher.Check`: im Infobereich-Betrieb alle 30 Minuten,
  nach „Nach Updates suchen“ und nach einem Wechsel von WoW-Ordner oder Gruppencode), beim Öffnen
  oder Neuladen des Fensters. Gedrosselt: eine Anfrage nur, wenn seit der letzten mindestens
  10 Minuten vergangen sind oder sich der Gruppencode geändert hat, nie zwei gleichzeitig. Im
  Dauerbetrieb also etwa alle 30 Minuten, dazu höchstens alle 10 Minuten beim Öffnen des Fensters. Nur bei „zugelassen“
  erscheint der Knopf. Gesendet
  werden nur Gruppenkennung und Geräte-ID samt Zeit, Nonce und Signatur, keine Inhalte, und nur
  an diesen Worker. Der Worker speichert dabei nichts.
- **Die Zulassungsliste enthält den abgeleiteten Feedback-Schlüssel, nicht den Code.** Bei HMAC
  muss der Prüfer den Schlüssel kennen; das ist unvermeidbar. Folge: Wer KV lesen kann
  (Cloudflare-Konto), kann Meldungen im Namen der Gruppe fälschen. Den Gruppencode oder die
  Sync-Schlüssel kann er daraus nicht ableiten (HKDF ist eine Einwegfunktion, eigener Kontext
  `feedback`). Abhilfe bei Verdacht: Code wechseln (unten).

## Deploy

Erledigt am 05.12.2026: KV-Namespace `questbond-feedback-FEEDBACK` (id in `wrangler.toml`),
Worker mit Durable Object `Guard` unter https://questbond-feedback.baeblade.workers.dev.
Spätere Deploys: `cd Companion/feedback && npx wrangler deploy`.

## Lese-Token und Zulassung (Owner, einmalig)

Der Token wird nie angezeigt: er geht direkt an Cloudflare und in den macOS-Schlüsselbund.

```sh
cd Companion/feedback
T=$(openssl rand -hex 24)
printf %s "$T" | npx wrangler secret put READ_TOKEN
security add-generic-password -a "$USER" -s questbond-feedback-read-token -w "$T"
unset T
```

Danach die eigene Gruppe zulassen. Der Code bleibt auf dem Rechner, zum Worker gehen nur
Gruppenkennung und abgeleiteter Schlüssel (Node 18 oder neuer):

```sh
QB_FEEDBACK_TOKEN=$(security find-generic-password -s questbond-feedback-read-token -w) \
  node tools/allow-group.mjs --config "$HOME/Library/Application Support/Questbond/config.json"
# ohne --config fragt das Werkzeug den Code verdeckt ab
```

Pfad der Launcher-Konfiguration: macOS `~/Library/Application Support/Questbond/config.json`,
Windows `%AppData%\Questbond\config.json`; im portablen Betrieb `questbond-config.json` neben
der App. Ab dann zeigt der Launcher den Knopf (nach der nächsten Anfrage: beim Neustart des
Launchers sofort, sonst beim nächsten Öffnen des Fensters, sobald 10 Minuten seit der letzten
Anfrage vergangen sind, spätestens mit der 30-Minuten-Prüfung).

## Meldungen lesen (nur mit Lese-Token)

```sh
T=$(security find-generic-password -s questbond-feedback-read-token -w); U=https://questbond-feedback.baeblade.workers.dev
curl -s -H "Authorization: Bearer $T" $U/v1/admin/feedback                  # Liste, neueste zuerst
curl -s -H "Authorization: Bearer $T" $U/v1/admin/feedback/FB-XXXX-XXXX-XXXX-XXXX        # eine Meldung (JSON)
curl -s -H "Authorization: Bearer $T" $U/v1/admin/feedback/FB-XXXX-XXXX-XXXX-XXXX/shot -o shot.png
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

`npm test` (Node 18, 20, 22): Signatur, fremde Gruppe, ohne Code, Wiederholung (auch parallel),
Zeitfenster, übergroße Meldungen, Inhalt ohne `Content-Length` über der Grenze, kein Lesen des
Inhalts bei fremder Gruppe, Ratenlimit (auch parallel), gleiche Nummer bei Wiederholung mit
gleicher `rid`, Sperren, Code-Wechsel, Lese-Token, gleiche Ableitung wie der Launcher. Ende-zu-Ende mit dem echten Launcher: `Companion/test_feedback_e2e.sh`.
