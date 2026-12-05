#!/usr/bin/env bash
# Wächter: prüft die neu gepushten Commits (und annotierten Tags) eines Push oder Pull Request.
#   1. Autor UND Committer jedes neuen Commits (und Tagger eines annotierten Tags) = noreply-Adresse.
#   2. gitleaks findet im neuen Bereich keine Secrets.
# Aufruf aus .github/workflows/waechter.yml; lokal über tests/test_waechter.sh.
# Eingaben (Umgebung): EVENT (push|pull_request|sonst: HEAD gegen main), REF, BEFORE, AFTER (push),
#   BASE_SHA, HEAD_SHA (pull_request), BASE_REF (Vergleichsbasis für neue Zweige, Standard origin/main),
#   GITLEAKS (Pfad zum gitleaks-Binary; leer = Schritt 2 auslassen, nur für Tests).
set -euo pipefail

OK_EMAIL="351628527+luigibeton@users.noreply.github.com"
ZERO=0000000000000000000000000000000000000000
BASE_REF="${BASE_REF:-origin/main}"
fail=0

# Bereich der neuen Commits als git-log-Argumente
range=()
case "${EVENT:?}" in
  pull_request)
    range=("${BASE_SHA:?}..${HEAD_SHA:?}") ;;
  push)
    if [ "${AFTER:?}" = "$ZERO" ]; then echo "Ref gelöscht, nichts zu prüfen."; exit 0; fi
    tip=$(git rev-parse "${AFTER}^{commit}")
    if [ "${BEFORE:-$ZERO}" != "$ZERO" ] && git cat-file -e "${BEFORE}^{commit}" 2>/dev/null; then
      range=("${BEFORE}..${tip}")
    else
      # neuer Zweig/Tag oder alter Stand nach Force-Push nicht mehr vorhanden: alles, was nicht in main ist
      range=("$tip" "--not" "$BASE_REF")
    fi ;;
  *) # z. B. workflow_dispatch: alles, was nicht in main ist
    range=("$(git rev-parse HEAD)" "--not" "$BASE_REF") ;;
esac
echo "Geprüfter Bereich: ${range[*]} ($(git rev-list --count "${range[@]}") Commits)"

# 1a. Autor und Committer
bad=$(git log --format='%h %ae %ce %s' "${range[@]}" | awk -v ok="$OK_EMAIL" '$2!=ok || $3!=ok')
if [ -n "$bad" ]; then
  echo "::error::Commits mit fremder Autor-/Committer-Adresse (erlaubt nur $OK_EMAIL):"
  echo "Commit Autor Committer Betreff"; echo "$bad"
  fail=1
fi

# 1b. Tagger eines annotierten Tags (leichtgewichtige Tags haben keinen Tagger, nur ihre Commits zählen)
if [ "$EVENT" = push ] && [[ "${REF:-}" == refs/tags/* ]] && [ "$(git cat-file -t "$AFTER")" = tag ]; then
  tagger=$(git cat-file -p "$AFTER" | sed -n 's/^tagger .*<\(.*\)>.*/\1/p')
  if [ "$tagger" != "$OK_EMAIL" ]; then
    echo "::error::Tag ${REF#refs/tags/} hat fremde Tagger-Adresse: <$tagger>"
    fail=1
  else
    echo "Tagger von ${REF#refs/tags/} ok."
  fi
fi

# 2. Secrets
if [ -n "${GITLEAKS:-}" ]; then
  if ! "$GITLEAKS" git --no-banner --redact --exit-code 1 --log-opts="${range[*]}" .; then
    echo "::error::gitleaks hat im gepushten Bereich mögliche Secrets gefunden (siehe oben)."
    fail=1
  fi
else
  echo "GITLEAKS nicht gesetzt: Secret-Scan ausgelassen."
fi

[ "$fail" = 0 ] && echo "Wächter: alles in Ordnung."
exit "$fail"
