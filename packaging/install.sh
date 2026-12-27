#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPTS="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts/Utility"
mkdir -p "$HOME/Applications" "$SCRIPTS"
rm -rf "$HOME/Applications/VO.app"
cp -R dist/VO.app "$HOME/Applications/VO.app"
cp packaging/VO.lua "$SCRIPTS/VO.lua"
echo "Installé dans ~/Applications, avec l'entrée de menu Resolve."
