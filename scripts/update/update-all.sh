#!/usr/bin/env bash
# =============================================================================
# ATM10 Network - Full Update Pipeline
# =============================================================================
# Runs both modpack and custom mod updates in the correct order:
#   1. Check & update custom mods from Modrinth
#   2. Check & update modpacks from CurseForge (re-installs custom mods after)
#
# Usage:
#   ./update-all.sh                # Full update
#   ./update-all.sh --check        # Check only, no changes
#
# Cron example (check every 6 hours):
#   0 */6 * * * CF_API_KEY=xxx /home/mc/Mc-network/scripts/update/update-all.sh --check
#
# Cron example (auto-update during maintenance window):
#   0 4 * * * CF_API_KEY=xxx /home/mc/Mc-network/scripts/update/update-all.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_FILE="${SCRIPT_DIR}/update-all.log"

MODE=""
[[ "${1:-}" == "--check" ]] && MODE="--check"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

log "============================================"
log "  ATM10 Network - Full Update Pipeline"
log "  Mode: ${MODE:-auto-update}"
log "============================================"

# Step 1: Update custom mods (download latest from Modrinth)
log "--- Step 1: Custom Mods (Modrinth) ---"
bash "${SCRIPT_DIR}/update-custom-mods.sh" $MODE 2>&1 | tee -a "$LOG_FILE"

# Step 2: Update modpacks (download from CurseForge, apply, reinstall custom mods)
log "--- Step 2: Modpacks (CurseForge) ---"
bash "${SCRIPT_DIR}/update-modpack.sh" $MODE 2>&1 | tee -a "$LOG_FILE"

log "============================================"
log "  Full update pipeline complete"
log "============================================"
