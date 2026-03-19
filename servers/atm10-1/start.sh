#!/usr/bin/env bash
# ATM10 Server Instance 1 - Startup Script
# Optimized for Hetzner AX102 (Ryzen 9 7950X3D, 128 GB DDR5)
# Generational ZGC for Java 21 with 20 GB heap
set -euo pipefail

SERVER_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SERVER_DIR"

# --- Configuration ---
HEAP_SIZE="20G"
JAR_FILE="forge-server.jar"
JAVA_BIN="${JAVA_HOME:-/usr/lib/jvm/temurin-21-jdk}/bin/java"

# Ryzen 9 7950X3D: 16 cores / 32 threads
# ConcGCThreads = ~25% of cores = 4
# ParallelGCThreads = ~50% of cores = 8
CONC_GC_THREADS=4
PARALLEL_GC_THREADS=8

# --- Pre-flight checks ---
if ! "$JAVA_BIN" -version 2>&1 | grep -q '"21'; then
    echo "ERROR: Java 21 is required. Found:"
    "$JAVA_BIN" -version
    exit 1
fi

if [[ ! -f "$JAR_FILE" ]]; then
    echo "ERROR: $JAR_FILE not found in $SERVER_DIR"
    exit 1
fi

# Accept EULA
echo "eula=true" > eula.txt

# --- JVM Arguments: Generational ZGC (Java 21+) ---
JVM_ARGS=(
    # Heap: always match Xms and Xmx to avoid resize pauses
    -Xms${HEAP_SIZE} -Xmx${HEAP_SIZE}

    # Generational ZGC: sub-millisecond pauses, ideal for heaps >= 16 GB
    -XX:+UseZGC -XX:+ZGenerational
    -XX:ConcGCThreads=${CONC_GC_THREADS}
    -XX:ParallelGCThreads=${PARALLEL_GC_THREADS}

    # Unlock advanced JVM options
    -XX:+UnlockExperimentalVMOptions
    -XX:+UnlockDiagnosticVMOptions

    # Server-class optimizations
    -XX:+AlwaysActAsServerClassMachine
    -XX:+AlwaysPreTouch          # Touch all heap pages at startup to avoid page faults
    -XX:+DisableExplicitGC       # Prevent mods from calling System.gc()
    -XX:+PerfDisableSharedMem    # Avoid perf counter contention
    -XX:+UseFastUnorderedTimeStamps
    -XX:+UseCriticalJavaThreadPriority

    # JIT compiler tuning for modded Minecraft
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
echo "  ATM10 Server Instance 1"
echo "  Heap: ${HEAP_SIZE} | GC: Generational ZGC"
echo "  ConcGC: ${CONC_GC_THREADS} | ParallelGC: ${PARALLEL_GC_THREADS}"
echo "=========================================="

exec "$JAVA_BIN" "${JVM_ARGS[@]}" -jar "$JAR_FILE" nogui
