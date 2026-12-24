#!/bin/bash
# CHANGELOG.md'den tek bir sürümün notlarını yazar: scripts/notes.sh 1.0.0
cd "$(dirname "$0")/.."
awk -v v="$1" '/^## /{on = ($2 == v); next} on' CHANGELOG.md | sed -e '/./,$!d'
