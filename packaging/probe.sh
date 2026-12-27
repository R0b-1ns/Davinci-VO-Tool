#!/bin/bash
# Vérifie qu'un micro est capté : probe.sh <UID>. Émet une phrase sur les haut-parleurs du Mac.
# Demande une version installée avec VO_PROBE=1 packaging/build.sh && packaging/install.sh.
set -euo pipefail
OUT=$(mktemp -t vo-probe)
rm -f "$OUT"
open -n -g "$HOME/Applications/VO.app" --args --probe "$1" 6 "$OUT"
sleep 2
SPEAKERS=$(say -a '?' 2>&1 | awk '/Haut-parleurs MacBook|MacBook Pro Speakers/ {print $1; exit}')
say -a "$SPEAKERS" "Test du micro, un, deux, trois, quatre, cinq" || true
for _ in $(seq 30); do [ -s "$OUT" ] && break; sleep 0.5; done
cat "$OUT" 2>/dev/null || echo "aucune réponse"
echo
