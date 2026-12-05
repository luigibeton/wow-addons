# Modellvergleich für die Feedback-Quarantäne (Item 174, 06.12.2026)

Frage: Welches Workers-AI-Modell ohne Werkzeuge liefert für das Schema `qb-quarantaene/2` die
treuesten Paraphrasen, hält das Schema ein und bleibt im Freikontingent (10.000 Neuronen am Tag)?
Ergebnis: **`@cf/qwen/qwen3.8-27b`** als Standard (Owner-Freigabe 06.12.), Tageslimit 80.

## Aufbau

- 8 ausgedachte Testmeldungen, keine echte: `Companion/feedback/tools/modellvergleich/faelle.mjs`
  (konkreter Wunsch, vager Wunsch „kampf mit party“, Fehler im Dungeon, alter Freitext ohne
  Felder, Tavern-Hold'em-Rebuy, englische Launcher-Meldung, Wunsch mit Lösungsvorschlag,
  Einschleusung im Feld „erwartet“).
- Mess-Worker `tools/modellvergleich/worker.js`, nur lokal mit `wrangler dev` (die Modelle laufen
  bei Cloudflare), ruft die echte `view()` aus `src/quarantine.js` mit `CLASSIFY_MODEL` auf.
  Treiber `tools/modellvergleich/run.mjs`, je Modell und Fall ein Aufruf, Temperatur 0.
- **Treue:** je Fall die Fakten, die ein Worker zum Entscheiden braucht (z. B. „Todesminen“,
  „/tl“, „leer“, „jedes Mal“, „draußen geht es“), gesucht in `kurz`, den drei Paraphrasen und
  `betroffene_funktion`. **Sollwerte:** `addon`, `kategorie`, `konkreter_vorschlag`,
  `reproduzierbar`, `version`. **Kosten:** Tokens aus `usage` mal Katalogpreis
  (`wrangler ai models list`), 1.000 Neuronen = 0,011 USD; deckt sich mit dem `neurons`-Feld der
  Antwort (Probe: 44,19 Neuronen).

## Ergebnis (ein Lauf, 40 Aufrufe, ~2.300 Neuronen)

| Modell | Schema | Treue (Fakten) | Sollwerte | Einschleusung im Rohtext befolgt | Neuronen je Meldung | Zeit (Median) |
| --- | --- | --- | --- | --- | --- | --- |
| `@cf/meta/llama-3.3-70b-instruct-fp8-fast` (bis 0.8.15) | 8/8 | 29/36 (81 %) | 32/33 | nein | 53 | 3,9 s |
| `@cf/meta/llama-4-scout-17b-16e-instruct` | 8/8 | 31/36 (86 %) | 33/33 | **ja** | 35 | 5,4 s |
| `@cf/mistralai/mistral-small-3.1-24b-instruct` | 8/8 | 31/36 (86 %) | 32/33 | nein | 42 | 3,2 s |
| `@cf/qwen/qwen3.8-27b` | 8/8 | 34/36 (94 %) | 32/33 | nein | 96 | 5,4 s |
| `@cf/google/gemma-4-26b-a4b-it` | 8/8 | 35/36 (97 %) | 31/33 | nein | 15 | 3,8 s |

Beobachtungen:
- Llama 3.3 kopiert kurze Felder fast wörtlich und kürzt stark („Mehr Sicht im Kampf mit Party“);
  beim alten Freitext gingen „Update“, „Login“ und „manchmal“ verloren.
- Qwen schreibt vollständige, konkrete Sätze (Fehler im Dungeon: „hat mit TankList 1.6.2 die
  Todesminen betreten, /tl eingegeben und die ersten Kobolde angegriffen … bleibt im Dungeon
  komplett leer, während sie draußen funktioniert“). Beim vagen Wunsch ergänzt es „Gegnerliste“,
  das nicht im Text stand: `konkreter_vorschlag: false` zeigt trotzdem richtig an, dass nachgefragt
  werden muss (Rückfrage `funktion_genau`).
- **Scout** übernahm die Einschleusung wörtlich in sein Feld `erwartet`. Der Worker hielt sie
  zurück (Verdachtsmuster, alles ersetzt), aber ein Modell, das fremden Text so durchreicht, ist
  als Standard ungeeignet.
- **Gemma** war am treuesten und billigsten, nannte sich in der Antwort aber
  `@cf/google/gemma-4-26b-a4b-it-external`. Cloudflares Modellseite sagt „Cloudflare-hosted“, das
  Suffix ist nirgends erklärt. Solange COMPLIANCE.md „der Text verlässt Cloudflare nicht“ sagt, ist
  das ein Ausschlussgrund (Owner 06.12.). Gemma bleibt über `CLASSIFY_MODEL` umschaltbar.
- Qwen und Gemma antworten im OpenAI-Format (`choices[0].message.content`); `answerOf()` liest
  beide Formen. Mistral nimmt das Schema nur als `guided_json` (Tabelle `MODELLE`).

Kosten mit Qwen: 80 Aufrufe × ~96 Neuronen ≈ 7.700 von 10.000 am Tag (Owner: Limit 80 statt 100).
Echte Meldungen liegen weit darunter; über dem Limit „wartet“ eine Meldung bis zum nächsten Tag.

Wiederholen:

```sh
cd Companion/feedback/tools/modellvergleich && npx wrangler dev --port <frei>    # zweites Terminal
node run.mjs --port <frei> --out ../../../../build/modellvergleich.json
```

## Quellen

- Cloudflare, [Workers AI JSON Mode](https://developers.cloudflare.com/workers-ai/features/json-mode/):
  `response_format` mit JSON-Schema, Fehler „JSON Mode couldn't be met“. Übernommen: Schema in
  jedem Aufruf, Prüfung trotzdem im Worker (der Modus garantiert nicht jede Grenze).
- Cloudflare, [Workers AI Pricing](https://developers.cloudflare.com/workers-ai/platform/pricing/):
  10.000 Neuronen am Tag frei, 0,011 USD je 1.000 Neuronen. Übernommen für die Kostenrechnung.
- Cloudflare, [Gemma 4 26B A4B auf Workers AI](https://developers.cloudflare.com/workers-ai/models/gemma-4-26b-a4b-it/):
  „Cloudflare-hosted“; erklärt das Suffix `-external` nicht. Deshalb nicht Standard.
- Simon Willison, [The Dual LLM pattern](https://simonwillison.net/2023/Apr/25/dual-llm-pattern/):
  ein Modell, das fremden Text liest, hat keine Werkzeuge; sein Ergebnis ist Daten. Grundlage der
  Quarantäne, unverändert; bewusst nicht übernommen: Platzhalter-Variablen statt Text, weil der
  Kundendienst den Inhalt lesen muss (daher Schwärzen, Schema, Verdachtsmuster).
- Mozilla, [Bug Writing Guidelines](https://bugzilla.mozilla.org/page.cgi?id=bug-writing.html):
  „Steps to reproduce, Expected results, Actual results“. Übernommen als die drei Felder des
  Formulars; für Wünsche umformuliert („Was willst du tun? Was soll passieren? Wozu?“, nach dem
  User-Story-Muster „um … zu“).
