#!/usr/bin/env bash
# Reset Mining Dimension weekly to prevent infinite chunk growth
# Run via cron on Sundays at 5 AM
set -euo pipefail

RCON_HOST="127.0.0.1"
RCON_PASSWORD="${MC_RCON_PASSWORD:-CHANGE_ME}"
MCRCON="${MCRCON_BIN:-mcrcon}"

# Servers that have a mining dimension (only ATM10 has allthemodium)
declare -A SERVERS=(
    ["atm10-1"]=25575
)

rcon() {
    local port="$1"
    shift
    "$MCRCON" -H "$RCON_HOST" -P "$port" -p "$RCON_PASSWORD" "$@" 2>/dev/null || true
}

for SERVER in "${!SERVERS[@]}"; do
    PORT="${SERVERS[$SERVER]}"
    SERVER_DIR="/home/mc/Mc-network/servers/${SERVER}"
    MINING_DIM="${SERVER_DIR}/world/dimensions/allthemodium/mining"

    echo "[$(date)] Resetting mining dimension for ${SERVER}..."

    # Warn players
    rcon "$PORT" "say Mining Dimension reset in 60 seconds! Please leave the mining dimension NOW."
    sleep 60

    # Save and stop
    rcon "$PORT" "save-all"
    sleep 5
    rcon "$PORT" "stop"
    sleep 10

    # Delete mining dimension data
    if [[ -d "$MINING_DIM" ]]; then
        rm -rf "$MINING_DIM"
        echo "  Deleted ${MINING_DIM}"
    else
        echo "  Mining dimension not found at ${MINING_DIM}, skipping"
    fi

    # Restart server
    sudo systemctl restart "mc-${SERVER}"
    echo "  ${SERVER} restarting..."
done

echo "[$(date)] Mining dimension reset complete."
