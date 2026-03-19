#!/usr/bin/env bash
# Differential Backup Script for MC Network
# Run via cron: 0 */4 * * * /path/to/backup.sh
# Keeps 7 days of backups, stores on secondary NVMe
set -euo pipefail

# --- Configuration ---
BACKUP_ROOT="/mnt/backup-nvme/mc-network"
SERVERS_DIR="/home/mc/Mc-network/servers"
RETENTION_DAYS=7
DATE_TAG=$(date +%Y-%m-%d_%H-%M-%S)
LOG_FILE="${BACKUP_ROOT}/backup.log"

# Discord webhook for notifications (optional)
DISCORD_WEBHOOK="${DISCORD_BACKUP_WEBHOOK:-}"

SERVERS=("atm10-1" "stoneblock4" "create-1" "lobby")

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

notify_discord() {
    if [[ -n "$DISCORD_WEBHOOK" ]]; then
        curl -sS -H "Content-Type: application/json" \
            -d "{\"content\": \"$1\"}" \
            "$DISCORD_WEBHOOK" > /dev/null 2>&1 || true
    fi
}

mkdir -p "$BACKUP_ROOT"

log "=== Starting network backup ==="

TOTAL_SIZE=0
FAILED=0

for SERVER in "${SERVERS[@]}"; do
    SERVER_DIR="${SERVERS_DIR}/${SERVER}"
    BACKUP_DIR="${BACKUP_ROOT}/${SERVER}/${DATE_TAG}"

    if [[ ! -d "$SERVER_DIR" ]]; then
        log "WARN: ${SERVER} directory not found, skipping"
        continue
    fi

    log "Backing up ${SERVER}..."
    mkdir -p "$BACKUP_DIR"

    # Use rsync for differential backup (only changed files)
    if rsync -a --delete \
        --exclude='*.jar' \
        --exclude='logs/' \
        --exclude='crash-reports/' \
        --exclude='.cache/' \
        --link-dest="${BACKUP_ROOT}/${SERVER}/latest" \
        "${SERVER_DIR}/" "${BACKUP_DIR}/" 2>>"$LOG_FILE"; then

        # Update 'latest' symlink for next differential
        ln -sfn "$BACKUP_DIR" "${BACKUP_ROOT}/${SERVER}/latest"

        SIZE=$(du -sh "$BACKUP_DIR" | cut -f1)
        log "  ${SERVER}: ${SIZE} backed up successfully"
        TOTAL_SIZE=$((TOTAL_SIZE + $(du -s "$BACKUP_DIR" | cut -f1)))
    else
        log "ERROR: Failed to backup ${SERVER}"
        FAILED=$((FAILED + 1))
    fi
done

# Clean old backups
log "Cleaning backups older than ${RETENTION_DAYS} days..."
find "$BACKUP_ROOT" -maxdepth 3 -mindepth 3 -type d -mtime +${RETENTION_DAYS} -exec rm -rf {} + 2>/dev/null || true

TOTAL_HUMAN=$(numfmt --to=iec $((TOTAL_SIZE * 1024)) 2>/dev/null || echo "${TOTAL_SIZE}K")

if [[ $FAILED -eq 0 ]]; then
    log "=== Backup complete: ${TOTAL_HUMAN} total ==="
    notify_discord "Backup complete: ${TOTAL_HUMAN} across ${#SERVERS[@]} servers"
else
    log "=== Backup finished with ${FAILED} failures ==="
    notify_discord "WARNING: Backup finished with ${FAILED} failures!"
fi
