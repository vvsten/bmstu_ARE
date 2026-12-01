#!/bin/sh
# Ресурсные ограничения LXC: nesting=1 нужен для Docker внутри контейнера.
set -eu
apply() {
    ct=$1
    pct set "$ct" --cores 2 --memory 3072 --swap 1024 --features nesting=1
    echo "--- CT $ct ---"
    pct config "$ct" | grep -E '^(cores|memory|swap|features|hostname|net0):'
}
apply 101   # srv.bmstu.edu — VoiceAPI и Traefik
apply 102   # git.bmstu.edu — Gitea, Registry, Runner
