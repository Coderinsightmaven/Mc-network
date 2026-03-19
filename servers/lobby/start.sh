#!/usr/bin/env bash
# Paper Lobby Server - Startup Script
# Lightweight vanilla-compatible lobby (Paper 1.21.x)
set -euo pipefail

SERVER_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SERVER_DIR"

HEAP_SIZE="2G"
JAR_FILE="paper-server.jar"
JAVA_BIN="${JAVA_HOME:-/usr/lib/jvm/temurin-21-jdk}/bin/java"

if ! "$JAVA_BIN" -version 2>&1 | grep -q '"21'; then
    echo "ERROR: Java 21 is required."
    "$JAVA_BIN" -version
    exit 1
fi

if [[ ! -f "$JAR_FILE" ]]; then
    echo "ERROR: $JAR_FILE not found in $SERVER_DIR"
    exit 1
fi

echo "eula=true" > eula.txt

# Paper lobby: small heap, G1GC is fine for 2 GB
JVM_ARGS=(
    -Xms${HEAP_SIZE} -Xmx${HEAP_SIZE}
    -XX:+UseG1GC
    -XX:+ParallelRefProcEnabled
    -XX:MaxGCPauseMillis=200
    -XX:+UnlockExperimentalVMOptions
    -XX:+DisableExplicitGC
    -XX:+AlwaysPreTouch
    -XX:G1NewSizePercent=30
    -XX:G1MaxNewSizePercent=40
    -XX:G1HeapRegionSize=8M
    -XX:G1ReservePercent=20
    -XX:G1MixedGCCountTarget=4
    -XX:InitiatingHeapOccupancyPercent=15
    -XX:G1MixedGCLiveThresholdPercent=90
    -XX:G1RSetUpdatingPauseTimePercent=5
    -XX:SurvivorRatio=32
    -XX:+PerfDisableSharedMem
    -XX:MaxTenuringThreshold=1
)

echo "=========================================="
echo "  Paper Lobby Server"
echo "  Heap: ${HEAP_SIZE} | GC: G1GC (Aikar)"
echo "=========================================="

exec "$JAVA_BIN" "${JVM_ARGS[@]}" -jar "$JAR_FILE" nogui
