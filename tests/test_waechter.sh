#!/usr/bin/env bash
# Lokaler Test für .github/waechter.sh (ohne GitHub/act): baut ein Wegwerf-Repo mit "origin",
# simuliert Push-/PR-Ereignisse und erwartet grün bzw. rot.
# Aufruf: GITLEAKS=/pfad/zu/gitleaks tests/test_waechter.sh   (gitleaks 8.21.2, sonst aus PATH)
set -uo pipefail

W="$(cd "$(dirname "$0")/.." && pwd)/.github/waechter.sh"
GITLEAKS="${GITLEAKS:-$(command -v gitleaks || true)}"
[ -x "$GITLEAKS" ] || { echo "gitleaks fehlt (GITLEAKS=... setzen)"; exit 2; }
export GITLEAKS
OK="351628527+luigibeton@users.noreply.github.com"
BAD="jemand@example.com"
ZERO=0000000000000000000000000000000000000000
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; failed=0

# gemeinsame Git-Umgebung: noreply als Standard, keine globale Konfiguration
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=luigibeton GIT_COMMITTER_NAME=luigibeton GIT_AUTHOR_EMAIL=$OK GIT_COMMITTER_EMAIL=$OK

git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/w" 2>/dev/null
cd "$T/w" || exit 1
echo a > a.txt && git add a.txt && git commit -qm start && git push -q origin main

# expect <grün|rot> <Name> <Umgebung...>: ruft den Wächter mit den Ereignisdaten auf
expect() {
  local want=$1 name=$2; shift 2
  local out rc
  out=$(env "$@" bash "$W" 2>&1); rc=$?
  if { [ "$want" = grün ] && [ $rc = 0 ]; } || { [ "$want" = rot ] && [ $rc = 1 ]; }; then
    echo "ok   $name ($want)"; pass=$((pass+1)); [ -n "${VERBOSE:-}" ] && echo "$out" | sed "s/^/     /"
  else
    echo "FEHL $name: erwartet $want, Exit $rc"; echo "$out" | sed 's/^/     /'; failed=$((failed+1))
  fi
}
commit() { echo "$1" >> a.txt; git add a.txt; git commit -qm "$1"; }

# 1. normaler Commit auf main
b=$(git rev-parse HEAD); commit normal; a=$(git rev-parse HEAD); git push -q origin main
expect grün "normaler Commit" EVENT=push REF=refs/heads/main BEFORE=$b AFTER=$a

# 2. falscher Autor
b=$a; GIT_AUTHOR_EMAIL=$BAD commit autor; a=$(git rev-parse HEAD)
expect rot "falscher Autor" EVENT=push REF=refs/heads/main BEFORE=$b AFTER=$a

# 3. nur falscher Committer
git reset -q --hard "$b"; GIT_COMMITTER_EMAIL=$BAD commit committer; a=$(git rev-parse HEAD)
expect rot "falscher Committer" EVENT=push REF=refs/heads/main BEFORE=$b AFTER=$a

# 4. neuer Zweig (before = 0) mit falschem Autor, Vergleich gegen origin/main
git reset -q --hard "$b"; git switch -qc feature; GIT_AUTHOR_EMAIL=$BAD commit zweig; a=$(git rev-parse HEAD)
expect rot "neuer Zweig, falscher Autor" EVENT=push REF=refs/heads/feature BEFORE=$ZERO AFTER=$a
git reset -q --hard "$b"; commit zweig-ok; a=$(git rev-parse HEAD)
expect grün "neuer Zweig, sauber" EVENT=push REF=refs/heads/feature BEFORE=$ZERO AFTER=$a

# 5. Pull Request mit falschem Autor
GIT_AUTHOR_EMAIL=$BAD commit pr; h=$(git rev-parse HEAD)
expect rot "Pull Request, falscher Autor" EVENT=pull_request BASE_SHA=$b HEAD_SHA=$h
git switch -q main

# 6. annotierte Tags: falscher und richtiger Tagger, leichtgewichtiger Tag
GIT_COMMITTER_EMAIL=$BAD git tag -a v9.0.0 -m bad
expect rot "falscher Tagger" EVENT=push REF=refs/tags/v9.0.0 BEFORE=$ZERO AFTER="$(git rev-parse v9.0.0)"
git tag -a v9.0.1 -m ok
expect grün "richtiger Tagger" EVENT=push REF=refs/tags/v9.0.1 BEFORE=$ZERO AFTER="$(git rev-parse v9.0.1)"
git tag v9.0.2
expect grün "leichtgewichtiger Tag" EVENT=push REF=refs/tags/v9.0.2 BEFORE=$ZERO AFTER="$(git rev-parse v9.0.2)"

# 7. eingebautes Fake-Secret (GitHub-Token-Muster, erst zur Laufzeit zusammengesetzt)
b=$(git rev-parse HEAD)
printf 'token = "ghp_%s"\n' "$(openssl rand -hex 18)" > config.txt; git add config.txt; git commit -qm secret
a=$(git rev-parse HEAD)
expect rot "Fake-Secret" EVENT=push REF=refs/heads/main BEFORE=$b AFTER=$a

# 8. Ref gelöscht
expect grün "Zweig gelöscht" EVENT=push REF=refs/heads/feature BEFORE=$a AFTER=$ZERO

echo "$pass ok, $failed fehlgeschlagen"
[ "$failed" = 0 ]
