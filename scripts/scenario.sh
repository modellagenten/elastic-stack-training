#!/usr/bin/env bash
# Spielt ein Störungsszenario in den laufenden Generator (Dienst "loggen") ein.
#
# Aufruf: scripts/scenario.sh <brute-force|error-wave|traffic-spike> [dauer]
#   dauer: z. B. 90s, 5m, 1h (Standard: 5m)
#
# Das Skript kehrt zurück, sobald das Szenario eingeplant ist und wartet danach
# bis zum Ende der Dauer (Abbruch mit Strg+C beendet nur das Warten, das Szenario
# läuft weiter; vorzeitig beenden: docker compose exec loggen python loggen.py scenario --stop all).
#
# Test ohne Docker: LOGGEN_LOCAL_OUT=<verzeichnis> scripts/scenario.sh ...
set -euo pipefail

usage() {
  cat <<USAGE
Verwendung: $(basename "$0") <szenario> [dauer]

Szenarien:
  brute-force    viele fehlgeschlagene SSH-Logins von einer IP in auth.log
  error-wave     HTTP-5xx in apache-access.log und Exceptions in app-java.log
  traffic-spike  ca. 10x Request-Rate in apache-access.log

Dauer: Zahl mit Einheit s, m oder h (Standard: 5m), z. B. 3m
Beispiel: $(basename "$0") error-wave 2m
USAGE
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  brute-force|error-wave|traffic-spike) SCENARIO="$1" ;;
  *) echo "Fehler: unbekanntes oder fehlendes Szenario '${1:-}'" >&2; echo >&2; usage >&2; exit 2 ;;
esac

DURATION="${2:-5m}"
if ! [[ "$DURATION" =~ ^[0-9]+[smh]$ ]]; then
  echo "Fehler: ungueltige Dauer '$DURATION' (erlaubt z. B. 90s, 5m, 1h)" >&2
  echo >&2; usage >&2; exit 2
fi

if [ -n "${LOGGEN_LOCAL_OUT:-}" ]; then
  # Host-Modus (Test ohne Container)
  DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  python3 "$DIR/generator/loggen.py" scenario "$SCENARIO" --duration "$DURATION" --out "$LOGGEN_LOCAL_OUT"
else
  cd "$(dirname "${BASH_SOURCE[0]}")/.."
  docker compose exec -T loggen python loggen.py scenario "$SCENARIO" --duration "$DURATION"
fi

# Warten bis zum Ende des Szenarios
N="${DURATION%[smh]}"
case "$DURATION" in
  *s) SECS=$N ;;
  *m) SECS=$((N * 60)) ;;
  *h) SECS=$((N * 3600)) ;;
esac
echo "Szenario '$SCENARIO' laeuft ${DURATION}. Warte auf das Ende ..."
sleep "$SECS"
echo "Szenario '$SCENARIO' beendet."
