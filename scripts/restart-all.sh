#!/usr/bin/env bash
# Graceful Restart Script for MC Network
# Warns players, saves worlds, restarts servers sequentially
set -euo pipefail

RCON_HOST="127.0.0.1"
RCON_PASSWORD="${MC_RCON_PASSWORD:-CHANGE_ME}"
MCRCON="${MCRCON_BIN:-mcrcon}"

# Server definitions: name -> rcon_port
declare -A SERVERS=(
    ["atm10-1"]=25575
    ["stoneblock4"]=25576
    ["create-1"]=25577
    ["lobby"]=25574
)

# systemd service names (adjust to match your setup)
declare -A SERVICES=(
    ["atm10-1"]="mc-atm10-1"
    ["stoneblock4"]="mc-stoneblock4"
    ["create-1"]="mc-create-1"
    ["lobby"]="mc-lobby"
)

WARN_MINUTES=5

rcon() {
    local port="$1"
    shift
    "$MCRCON" -H "$RCON_HOST" -P "$port" -p "$RCON_PASSWORD" "$@" 2>/dev/null || true
}

warn_players() {
    local port="$1"
    local minutes="$2"
    rcon "$port" "say Server restart in ${minutes} minute(s). Please find a safe location!"
}

restart_server() {
    local name="$1"
    local port="${SERVERS[$name]}"
    local service="${SERVICES[$name]}"

    echo "[$(date '+%H:%M:%S')] Restarting ${name}..."

    # Save and stop gracefully
    rcon "$port" "save-all"
    sleep 2
    rcon "$port" "stop"
    sleep 5

    # Restart via systemd
    sudo systemctl restart "$service"

    # Wait for server to come back
    echo "  Waiting for ${name} to start..."
    for i in $(seq 1 60); do
        if rcon "$port" "list" 2>/dev/null | grep -q "players"; then
            echo "  ${name} is back online!"
            return 0
        fi
        sleep 5
    done

    echo "  WARNING: ${name} did not respond within 5 minutes"
    return 1
}

# --- Main ---
echo "=== MC Network Restart ==="
echo "Warning players ${WARN_MINUTES} minutes before restart..."

# Send countdown warnings
for min in $(seq "$WARN_MINUTES" -1 1); do
    for port in "${SERVERS[@]}"; do
        warn_players "$port" "$min"
    done
    if [[ $min -gt 1 ]]; then
        sleep 60
    fi
done

# Final warning
for port in "${SERVERS[@]}"; do
    rcon "$port" "say Server restarting NOW!"
done
sleep 5

# Restart servers (lobby last, lobby first back)
for name in "atm10-1" "stoneblock4" "create-1" "lobby"; do
    restart_server "$name"
done

echo "=== All servers restarted ==="
