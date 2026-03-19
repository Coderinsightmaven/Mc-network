#!/usr/bin/env bash
# StoneBlock 4 Server Instance - Startup Script
# 16 GB heap for a void-world modpack (less terrain gen overhead)
set -euo pipefail

SERVER_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SERVER_DIR"

HEAP_SIZE="16G"
JAR_FILE="forge-server.jar"
JAVA_BIN="${JAVA_HOME:-/usr/lib/jvm/temurin-21-jdk}/bin/java"

CONC_GC_THREADS=3
PARALLEL_GC_THREADS=6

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

JVM_ARGS=(
    -Xms${HEAP_SIZE} -Xmx${HEAP_SIZE}
    -XX:+UseZGC -XX:+ZGenerational
    -XX:ConcGCThreads=${CONC_GC_THREADS}
    -XX:ParallelGCThreads=${PARALLEL_GC_THREADS}
    -XX:+UnlockExperimentalVMOptions
    -XX:+UnlockDiagnosticVMOptions
    -XX:+AlwaysActAsServerClassMachine
    -XX:+AlwaysPreTouch
    -XX:+DisableExplicitGC
    -XX:+PerfDisableSharedMem
    -XX:+UseFastUnorderedTimeStamps
    -XX:+UseCriticalJavaThreadPriority
    -XX:NmethodSweepActivity=1
    -XX:ReservedCodeCacheSize=400M
    -XX:NonNMethodCodeHeapSize=12M
    -XX:ProfiledCodeHeapSize=194M
    -XX:NonProfiledCodeHeapSize=194M
    -XX:-DontCompileHugeMethods
    -XX:MaxNodeLimit=240000
    -XX:NodeLimitFudgeFactor=8000
    -XX:+UseVectorCmov
    -XX:AllocatePrefetchStyle=1
)

echo "=========================================="
echo "  StoneBlock 4 Server Instance"
echo "  Heap: ${HEAP_SIZE} | GC: Generational ZGC"
echo "=========================================="

exec "$JAVA_BIN" "${JVM_ARGS[@]}" -jar "$JAR_FILE" nogui
