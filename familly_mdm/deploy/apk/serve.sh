#!/bin/bash
set -eu

caddy=(/usr/bin/caddy run --config /etc/caddy/Caddyfile --adapter caddyfile)
FAMILLY_IPA_ROUTE=$(python -EBs /app/parent_downloads.py)
export FAMILLY_IPA_ROUTE
export FAMILLY_RELAY_UPSTREAM="${FAMILLY_RELAY_UPSTREAM:-127.0.0.1:8081}"
if [[ "$FAMILLY_RELAY_UPSTREAM" != 127.0.0.1:8081 ]]; then
    # Docker Compose fournit déjà son propre conteneur de relais.
    exec "${caddy[@]}"
fi

FAMILLY_RELAY_HOST=127.0.0.1 FAMILLY_RELAY_PORT=8081 python -EBs /app/server.py &
relay_pid=$!
"${caddy[@]}" &
caddy_pid=$!

stop_services() {
    kill -TERM "$caddy_pid" "$relay_pid" 2>/dev/null || true
    wait
}
trap stop_services EXIT
trap 'exit 0' TERM INT
# Si l’un des services s’arrête, laisser Docker redémarrer les deux.
wait -n
exit 1
