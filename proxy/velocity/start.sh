#!/usr/bin/env bash
# Velocity Proxy - Startup Script
# Handles player routing across all backend servers
set -euo pipefail

PROXY_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROXY_DIR"

HEAP_SIZE="1G"
JAR_FILE="velocity.jar"
JAVA_BIN="${JAVA_HOME:-/usr/lib/jvm/temurin-21-jdk}/bin/java"

if [[ ! -f "$JAR_FILE" ]]; then
    echo "ERROR: $JAR_FILE not found in $PROXY_DIR"
    echo "Download from https://papermc.io/downloads/velocity"
    exit 1
fi

# Critical: raise max-known-packs for modded servers
# Formula: 64 + (number_of_mods * 1.5) ≈ 500+ for ATM10
MAX_KNOWN_PACKS=750

JVM_ARGS=(
    -Xms${HEAP_SIZE} -Xmx${HEAP_SIZE}
    -XX:+UseG1GC
    -XX:G1HeapRegionSize=4M
    -XX:+UnlockExperimentalVMOptions
    -XX:+ParallelRefProcEnabled
    -XX:+AlwaysPreTouch
    -Dvelocity.max-known-packs=${MAX_KNOWN_PACKS}
)

echo "=========================================="
echo "  Velocity Proxy"
echo "  Heap: ${HEAP_SIZE}"
echo "  Max Known Packs: ${MAX_KNOWN_PACKS}"
echo "=========================================="

exec "$JAVA_BIN" "${JVM_ARGS[@]}" -jar "$JAR_FILE"
