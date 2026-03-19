#!/usr/bin/env bash
# Chunk Pre-generation Script for ATM10 Servers
# Uses RCON to send Chunky commands to running server instances
# Run BEFORE opening the server to players (60-80 hours for full pre-gen)
set -euo pipefail

# --- Configuration ---
# RCON credentials (must match server.properties)
RCON_HOST="127.0.0.1"

# Server RCON ports
declare -A SERVERS=(
    ["atm10-1"]=25575
    ["atm10-2"]=25576
    ["create-1"]=25577
)

# Pre-generation radius in blocks (10,000-15,000 recommended)
PREGEN_RADIUS=12000

# RCON password - override via environment variable
RCON_PASSWORD="${MC_RCON_PASSWORD:-CHANGE_ME}"

# mcrcon binary path
MCRCON="${MCRCON_BIN:-mcrcon}"

rcon() {
    local port="$1"
    shift
    "$MCRCON" -H "$RCON_HOST" -P "$port" -p "$RCON_PASSWORD" "$@"
}

usage() {
    echo "Usage: $0 <server-name> [radius]"
    echo ""
    echo "Servers: ${!SERVERS[*]}"
    echo "Default radius: ${PREGEN_RADIUS} blocks"
    echo ""
    echo "Examples:"
    echo "  $0 atm10-1              # Pre-gen with default radius"
    echo "  $0 atm10-1 15000        # Pre-gen with 15k radius"
    echo "  $0 atm10-1 status       # Check pre-gen progress"
    echo "  $0 atm10-1 pause        # Pause pre-gen"
    echo "  $0 atm10-1 continue     # Resume pre-gen"
    echo "  $0 atm10-1 cancel       # Cancel pre-gen"
    exit 1
}

if [[ $# -lt 1 ]]; then
    usage
fi

SERVER="$1"
RADIUS="${2:-$PREGEN_RADIUS}"
PORT="${SERVERS[$SERVER]:-}"

if [[ -z "$PORT" ]]; then
    echo "ERROR: Unknown server '$SERVER'"
    echo "Available: ${!SERVERS[*]}"
    exit 1
fi

# Special commands
case "${RADIUS}" in
    status|pause|continue|cancel)
        echo "Sending chunky ${RADIUS} to ${SERVER}..."
        rcon "$PORT" "chunky ${RADIUS}"
        exit 0
        ;;
esac

echo "============================================"
echo "  Chunk Pre-generation: ${SERVER}"
echo "  Radius: ${RADIUS} blocks"
echo "  Estimated chunks: $(( (RADIUS/16*2+1) ** 2 ))"
echo "============================================"
echo ""
echo "This will take 60-80+ hours for a full pre-gen."
echo "The server will be under heavy load during this process."
echo ""
read -rp "Continue? [y/N] " confirm
if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
    echo "Cancelled."
    exit 0
fi

# Set world border first
echo "Setting world border to ${RADIUS} blocks..."
rcon "$PORT" "worldborder set $((RADIUS * 2))"

# Configure and start Chunky
echo "Starting Overworld pre-gen..."
rcon "$PORT" "chunky center 0 0"
rcon "$PORT" "chunky radius ${RADIUS}"
rcon "$PORT" "chunky shape circle"
rcon "$PORT" "chunky start"

echo ""
echo "Pre-generation started for Overworld."
echo "Monitor progress with: $0 ${SERVER} status"
echo ""
echo "After Overworld completes, run these for other dimensions:"
echo "  chunky world minecraft:the_nether"
echo "  chunky radius $((RADIUS / 8))"
echo "  chunky start"
echo ""
echo "  chunky world minecraft:the_end"
echo "  chunky radius 5000"
echo "  chunky start"
