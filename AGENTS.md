# Hinweise für Agenten

- **Nutzungsbedingungen:** Jede Änderung an Addons oder Launcher vor dem Commit gegen die Prüfliste in
  [COMPLIANCE.md](COMPLIANCE.md) prüfen; bei „unklar“ oder neuem Risiko nicht bauen, sondern den Owner fragen.
  Die Tabelle „Stand je Addon“ dort aktuell halten.
- **Wächter (CI):** Commits und annotierte Tags nur mit Autor/Committer/Tagger
  `351628527+luigibeton@users.noreply.github.com`; keine Secrets (gitleaks). Sonst ist der Workflow
  `Waechter` rot und `release.yml` baut nicht. Details: [COMPLIANCE.md](COMPLIANCE.md), Abschnitt „Wächter“.
- **WoW-Client:** Kein Agent startet, bedient, beendet oder automatisiert den WoW-Client, auch zum Testen
  und per Screenshot-Klickerei. Auf dem PC dürfen Agenten nur unsere Addon-Ordner und SavedVariables
  lesen oder schreiben, installierte Versionen prüfen und Logs lesen. Das ist nur bei geschlossenem
  WoW oder auf Wunsch des Owners erlaubt.
