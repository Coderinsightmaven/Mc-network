#!/usr/bin/env bash
# =============================================================================
# ATM10 Network - Modpack Auto-Updater
# =============================================================================
# Checks CurseForge for new modpack server files, downloads and applies updates,
# preserves world data and custom mods, and restarts affected servers.
#
# Requirements: curl, jq, unzip, mcrcon
#
# Usage:
#   ./update-modpack.sh                  # Check & update all modpacks
#   ./update-modpack.sh atm10            # Update only ATM10
#   ./update-modpack.sh --check          # Check only, don't apply
#   ./update-modpack.sh --force atm10    # Force re-download even if current
#
# Environment:
#   CF_API_KEY           - CurseForge API key (REQUIRED)
#                          Get one at: https://console.curseforge.com
#   MC_RCON_PASSWORD     - RCON password for server communication
#   DISCORD_UPDATE_WEBHOOK - Discord webhook for notifications (optional)
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NETWORK_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/modpacks.json"
SERVERS_DIR="${NETWORK_ROOT}/servers"
BACKUP_SCRIPT="${NETWORK_ROOT}/scripts/backup.sh"
LOG_FILE="${SCRIPT_DIR}/update.log"
STAGING_DIR="${SCRIPT_DIR}/staging"

# CurseForge API
CF_API_BASE="https://api.curseforge.com/v1"
CF_API_KEY="${CF_API_KEY:-}"

# RCON
RCON_HOST="127.0.0.1"
RCON_PASSWORD="${MC_RCON_PASSWORD:-CHANGE_ME}"
MCRCON="${MCRCON_BIN:-mcrcon}"

# Discord
DISCORD_WEBHOOK="${DISCORD_UPDATE_WEBHOOK:-}"

# RCON ports per server (must match server.properties)
declare -A RCON_PORTS=(
    ["atm10-1"]=25575
    ["atm10-2"]=25576
    ["create-1"]=25577
    ["lobby"]=25574
)

# systemd service names
declare -A SERVICES=(
    ["atm10-1"]="mc-atm10-1"
    ["atm10-2"]="mc-atm10-2"
    ["create-1"]="mc-create-1"
    ["lobby"]="mc-lobby"
)

# --- Flags ---
CHECK_ONLY=false
FORCE_UPDATE=false
TARGET_PACK=""

# =============================================================================
# Utility Functions
# =============================================================================

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

die() {
    log "FATAL: $*"
    notify_discord "Update FAILED: $*"
    exit 1
}

notify_discord() {
    if [[ -n "$DISCORD_WEBHOOK" ]]; then
        local payload
        payload=$(jq -n --arg content "$1" '{"content": $content}')
        curl -sS -H "Content-Type: application/json" \
            -d "$payload" "$DISCORD_WEBHOOK" > /dev/null 2>&1 || true
    fi
}

require_cmd() {
    command -v "$1" &>/dev/null || die "Required command not found: $1"
}

# Read a value from modpacks.json using jq
config_get() {
    jq -r "$1" "$CONFIG_FILE"
}

# Write a value to modpacks.json
config_set() {
    local tmp
    tmp=$(mktemp)
    jq "$1" "$CONFIG_FILE" > "$tmp" && mv "$tmp" "$CONFIG_FILE"
}

rcon() {
    local port="$1"
    shift
    "$MCRCON" -H "$RCON_HOST" -P "$port" -p "$RCON_PASSWORD" "$@" 2>/dev/null || true
}

# =============================================================================
# CurseForge API Functions
# =============================================================================

cf_api() {
    local endpoint="$1"
    curl -sS -H "x-api-key: ${CF_API_KEY}" -H "Accept: application/json" \
        "${CF_API_BASE}${endpoint}" 2>/dev/null
}

# Get the latest server files for a modpack project
# Returns: file_id, filename, display_name, download_url
get_latest_server_file() {
    local project_id="$1"
    local keyword="$2"
    local game_version="$3"

    log "  Querying CurseForge project ${project_id} for server files..."

    # Fetch recent files (sorted by date, newest first)
    local response
    response=$(cf_api "/mods/${project_id}/files?pageSize=25&sortField=1&sortOrder=desc")

    if [[ -z "$response" ]] || ! echo "$response" | jq -e '.data' &>/dev/null; then
        log "  ERROR: Failed to fetch files from CurseForge API"
        return 1
    fi

    # Find the latest file matching the server keyword and game version
    local file_info
    file_info=$(echo "$response" | jq -r --arg kw "$keyword" --arg gv "$game_version" '
        .data
        | map(select(
            (.fileName | ascii_downcase | contains($kw | ascii_downcase))
            and (.gameVersions | map(ascii_downcase) | index($gv | ascii_downcase))
        ))
        | sort_by(.fileDate) | reverse
        | first
        | if . == null then empty
          else {
            file_id: .id,
            filename: .fileName,
            display_name: .displayName,
            download_url: .downloadUrl,
            file_date: .fileDate
          } end
    ')

    if [[ -z "$file_info" ]]; then
        log "  No server files found matching keyword='${keyword}' version='${game_version}'"
        return 1
    fi

    echo "$file_info"
}

# =============================================================================
# Update Logic
# =============================================================================

# Directories to replace during modpack update (everything except world data)
# These get deleted and replaced with new modpack contents
REPLACE_DIRS=("mods" "config" "kubejs" "defaultconfigs")

# Files/dirs to ALWAYS preserve (never delete during update)
PRESERVE_PATTERNS=(
    "world"
    "world_*"
    "dimensions"
    "server.properties"
    "eula.txt"
    "ops.json"
    "whitelist.json"
    "banned-*.json"
    "usercache.json"
    "start.sh"
    "logs"
    "crash-reports"
    "backups"
)

# Back up a server instance before update
backup_server() {
    local server="$1"
    local server_dir="${SERVERS_DIR}/${server}"
    local backup_dir="${STAGING_DIR}/pre-update-backup/${server}"

    log "  Creating pre-update backup of ${server}..."
    mkdir -p "$backup_dir"

    # Back up the replaceable dirs so we can rollback
    for dir in "${REPLACE_DIRS[@]}"; do
        if [[ -d "${server_dir}/${dir}" ]]; then
            cp -a "${server_dir}/${dir}" "${backup_dir}/${dir}"
        fi
    done

    # Also back up the NeoForge/Forge installer and libraries
    for item in "libraries" "neoforge-installer.jar" "forge-server.jar"; do
        if [[ -e "${server_dir}/${item}" ]]; then
            cp -a "${server_dir}/${item}" "${backup_dir}/${item}"
        fi
    done

    log "  Backup saved to ${backup_dir}"
}

# Rollback a failed update
rollback_server() {
    local server="$1"
    local server_dir="${SERVERS_DIR}/${server}"
    local backup_dir="${STAGING_DIR}/pre-update-backup/${server}"

    log "  ROLLING BACK ${server} to pre-update state..."

    for dir in "${REPLACE_DIRS[@]}"; do
        rm -rf "${server_dir:?}/${dir}"
        if [[ -d "${backup_dir}/${dir}" ]]; then
            cp -a "${backup_dir}/${dir}" "${server_dir}/${dir}"
        fi
    done

    for item in "libraries" "neoforge-installer.jar" "forge-server.jar"; do
        if [[ -e "${backup_dir}/${item}" ]]; then
            cp -a "${backup_dir}/${item}" "${server_dir}/${item}"
        fi
    done

    log "  Rollback complete for ${server}"
}

# Apply downloaded modpack to a server directory
apply_modpack_update() {
    local server="$1"
    local extract_dir="$2"
    local server_dir="${SERVERS_DIR}/${server}"

    log "  Applying update to ${server}..."

    # Remove old replaceable directories
    for dir in "${REPLACE_DIRS[@]}"; do
        if [[ -d "${server_dir}/${dir}" ]]; then
            rm -rf "${server_dir:?}/${dir}"
            log "    Removed old ${dir}/"
        fi
    done

    # Copy new modpack contents (skip preserve patterns)
    local items_copied=0
    for item in "${extract_dir}"/*; do
        local basename
        basename=$(basename "$item")

        # Check if this should be preserved (not overwritten)
        local preserve=false
        for pattern in "${PRESERVE_PATTERNS[@]}"; do
            # shellcheck disable=SC2254
            case "$basename" in
                $pattern) preserve=true; break ;;
            esac
        done

        if [[ "$preserve" == true ]]; then
            log "    Preserved: ${basename}"
            continue
        fi

        cp -a "$item" "${server_dir}/"
        items_copied=$((items_copied + 1))
    done

    log "  Copied ${items_copied} items to ${server}"
}

# Re-install custom mods from mods-to-install.txt after a modpack update
reinstall_custom_mods() {
    local server="$1"
    local server_dir="${SERVERS_DIR}/${server}"
    local custom_mods_dir="${STAGING_DIR}/custom-mods"

    if [[ ! -d "$custom_mods_dir" ]] || [[ -z "$(ls -A "$custom_mods_dir" 2>/dev/null)" ]]; then
        log "  No cached custom mods found. Run update-custom-mods.sh to download them."
        return 0
    fi

    log "  Re-installing custom mods into ${server}..."
    local count=0
    for mod_jar in "${custom_mods_dir}"/*.jar; do
        if [[ -f "$mod_jar" ]]; then
            cp "$mod_jar" "${server_dir}/mods/"
            count=$((count + 1))
        fi
    done
    log "  Installed ${count} custom mod JARs"
}

# Run NeoForge installer if a new installer jar was included
run_installer_if_needed() {
    local server="$1"
    local server_dir="${SERVERS_DIR}/${server}"

    # Look for NeoForge installer in the server directory
    local installer
    installer=$(find "$server_dir" -maxdepth 1 -name '*installer*.jar' -o -name '*neoforge*.jar' 2>/dev/null | grep -i install | head -1 || true)

    if [[ -n "$installer" ]]; then
        log "  Running NeoForge installer: $(basename "$installer")"
        pushd "$server_dir" > /dev/null
        java -jar "$(basename "$installer")" --installServer 2>&1 | tail -5 | while read -r line; do
            log "    $line"
        done
        popd > /dev/null
    fi
}

# Gracefully stop a server via RCON
stop_server() {
    local server="$1"
    local port="${RCON_PORTS[$server]:-}"

    if [[ -z "$port" ]]; then
        log "  No RCON port for ${server}, using systemctl stop"
        sudo systemctl stop "${SERVICES[$server]}" 2>/dev/null || true
        return
    fi

    # Warn players
    local warn_mins
    warn_mins=$(config_get '.settings.warn_players_minutes')
    for min in $(seq "$warn_mins" -1 1); do
        rcon "$port" "say Server updating in ${min} minute(s)! A new modpack version is available."
        if [[ $min -gt 1 ]]; then
            sleep 60
        fi
    done

    rcon "$port" "say Server shutting down for update NOW. Please reconnect shortly."
    sleep 2
    rcon "$port" "save-all"
    sleep 3
    rcon "$port" "stop"
    sleep 10

    # Ensure it's actually stopped
    sudo systemctl stop "${SERVICES[$server]}" 2>/dev/null || true
    sleep 2
}

# Start a server and wait for it to come online
start_server() {
    local server="$1"
    local port="${RCON_PORTS[$server]:-}"
    local service="${SERVICES[$server]}"

    log "  Starting ${server}..."
    sudo systemctl start "$service"

    if [[ -z "$port" ]]; then
        sleep 30
        return 0
    fi

    # Wait for server to respond (up to 10 minutes for modded servers)
    for i in $(seq 1 120); do
        if rcon "$port" "list" 2>/dev/null | grep -q "players"; then
            log "  ${server} is online!"
            return 0
        fi
        sleep 5
    done

    log "  WARNING: ${server} did not respond within 10 minutes"
    return 1
}

# =============================================================================
# Main Update Flow for a Single Modpack
# =============================================================================

update_modpack() {
    local pack_key="$1"

    local project_id name keyword game_version installed_id
    project_id=$(config_get ".modpacks.\"${pack_key}\".curseforge_project_id")
    name=$(config_get ".modpacks.\"${pack_key}\".name")
    keyword=$(config_get ".modpacks.\"${pack_key}\".server_file_keyword")
    game_version=$(config_get ".modpacks.\"${pack_key}\".game_version")
    installed_id=$(config_get ".modpacks.\"${pack_key}\".installed_file_id")

    if [[ "$project_id" == "0" ]] || [[ "$project_id" == "null" ]] || [[ -z "$project_id" ]]; then
        log "Skipping ${pack_key}: no CurseForge project ID configured"
        return 0
    fi

    log "=== Checking ${name} (project ${project_id}) ==="

    # Query CurseForge for latest server file
    local file_info
    file_info=$(get_latest_server_file "$project_id" "$keyword" "$game_version") || {
        log "  Could not find server files for ${name}"
        return 1
    }

    local latest_id latest_name download_url file_date
    latest_id=$(echo "$file_info" | jq -r '.file_id')
    latest_name=$(echo "$file_info" | jq -r '.display_name // .filename')
    download_url=$(echo "$file_info" | jq -r '.download_url')
    file_date=$(echo "$file_info" | jq -r '.file_date')

    log "  Latest: ${latest_name} (ID: ${latest_id}, date: ${file_date})"
    log "  Installed: ${installed_id:-none}"

    # Check if update is needed
    if [[ "$installed_id" == "$latest_id" ]] && [[ "$FORCE_UPDATE" == false ]]; then
        log "  Already up to date. No action needed."
        return 0
    fi

    if [[ "$CHECK_ONLY" == true ]]; then
        log "  UPDATE AVAILABLE: ${latest_name}"
        notify_discord "Update available for ${name}: ${latest_name}"
        return 0
    fi

    log "  UPDATE FOUND: ${installed_id:-none} -> ${latest_id}"
    notify_discord "Updating ${name} to ${latest_name}..."

    # --- Download ---
    local download_dir="${STAGING_DIR}/downloads"
    local zip_file="${download_dir}/${pack_key}-${latest_id}.zip"
    local extract_dir="${STAGING_DIR}/extracted/${pack_key}"
    mkdir -p "$download_dir" "$extract_dir"

    if [[ -z "$download_url" ]] || [[ "$download_url" == "null" ]]; then
        # Some CurseForge files don't have direct download URLs
        # Construct the CDN URL from the file ID
        local id_part1="${latest_id:0:4}"
        local id_part2="${latest_id:4}"
        local filename
        filename=$(echo "$file_info" | jq -r '.filename')
        download_url="https://edge.forgecdn.net/files/${id_part1}/${id_part2}/${filename}"
        log "  Constructed download URL: ${download_url}"
    fi

    if [[ ! -f "$zip_file" ]]; then
        log "  Downloading ${latest_name}..."
        if ! curl -L -o "$zip_file" -H "x-api-key: ${CF_API_KEY}" \
            --progress-bar "$download_url"; then
            die "Failed to download ${download_url}"
        fi
        log "  Downloaded: $(du -h "$zip_file" | cut -f1)"
    else
        log "  Using cached download: ${zip_file}"
    fi

    # --- Extract ---
    log "  Extracting..."
    rm -rf "$extract_dir"
    mkdir -p "$extract_dir"
    unzip -qo "$zip_file" -d "$extract_dir"

    # Handle nested directory (some packs extract into a subdirectory)
    local inner_count
    inner_count=$(find "$extract_dir" -maxdepth 1 -mindepth 1 | wc -l)
    if [[ "$inner_count" -eq 1 ]] && [[ -d "$(find "$extract_dir" -maxdepth 1 -mindepth 1 -type d)" ]]; then
        local inner_dir
        inner_dir=$(find "$extract_dir" -maxdepth 1 -mindepth 1 -type d)
        log "  Detected nested directory: $(basename "$inner_dir")"
        # Move contents up one level
        mv "$inner_dir"/* "$extract_dir"/ 2>/dev/null || true
        mv "$inner_dir"/.* "$extract_dir"/ 2>/dev/null || true
        rmdir "$inner_dir" 2>/dev/null || true
    fi

    # --- Get list of affected servers ---
    local servers_json
    servers_json=$(config_get ".modpacks.\"${pack_key}\".servers")
    local servers=()
    while IFS= read -r s; do
        servers+=("$s")
    done < <(echo "$servers_json" | jq -r '.[]')

    if [[ ${#servers[@]} -eq 0 ]]; then
        log "  No servers configured for ${pack_key}"
        return 1
    fi

    # --- Apply to each server instance ---
    local update_failed=false
    for server in "${servers[@]}"; do
        log "--- Updating server: ${server} ---"

        # Stop server
        stop_server "$server"

        # Backup
        local do_backup
        do_backup=$(config_get '.settings.backup_before_update')
        if [[ "$do_backup" == "true" ]]; then
            backup_server "$server"
        fi

        # Apply update
        if ! apply_modpack_update "$server" "$extract_dir"; then
            log "  ERROR: Update failed for ${server}, rolling back"
            rollback_server "$server"
            update_failed=true
            start_server "$server"
            continue
        fi

        # Run NeoForge installer if included
        run_installer_if_needed "$server"

        # Re-install custom mods
        reinstall_custom_mods "$server"

        # Start server
        local auto_restart
        auto_restart=$(config_get '.settings.auto_restart_after_update')
        if [[ "$auto_restart" == "true" ]]; then
            start_server "$server" || true
        else
            log "  Auto-restart disabled. Start manually: sudo systemctl start ${SERVICES[$server]}"
        fi
    done

    if [[ "$update_failed" == true ]]; then
        notify_discord "WARNING: ${name} update to ${latest_name} failed on some servers (rollback applied)"
        return 1
    fi

    # Record the installed version
    config_set ".modpacks.\"${pack_key}\".installed_file_id = ${latest_id}"
    config_set ".modpacks.\"${pack_key}\".installed_version = \"${latest_name}\""

    log "=== ${name} updated to ${latest_name} ==="
    notify_discord "${name} updated to **${latest_name}** across ${#servers[@]} server(s). Players may need to update their client modpack."
}

# =============================================================================
# CLI Argument Parsing
# =============================================================================

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check|-c)
            CHECK_ONLY=true
            shift
            ;;
        --force|-f)
            FORCE_UPDATE=true
            shift
            ;;
        --help|-h)
            echo "Usage: $0 [OPTIONS] [modpack-key]"
            echo ""
            echo "Options:"
            echo "  --check, -c     Check for updates without applying"
            echo "  --force, -f     Force update even if version matches"
            echo "  --help, -h      Show this help"
            echo ""
            echo "Modpack keys (from modpacks.json):"
            jq -r '.modpacks | keys[]' "$CONFIG_FILE" 2>/dev/null || echo "  (config not found)"
            exit 0
            ;;
        -*)
            die "Unknown option: $1"
            ;;
        *)
            TARGET_PACK="$1"
            shift
            ;;
    esac
done

# =============================================================================
# Entry Point
# =============================================================================

# Pre-flight checks
require_cmd curl
require_cmd jq
require_cmd unzip

if [[ -z "$CF_API_KEY" ]]; then
    die "CF_API_KEY environment variable is required. Get one at https://console.curseforge.com"
fi

if [[ ! -f "$CONFIG_FILE" ]]; then
    die "Config file not found: ${CONFIG_FILE}"
fi

mkdir -p "$STAGING_DIR"

log "============================================"
log "  ATM10 Network - Modpack Update Check"
log "  Mode: $(if $CHECK_ONLY; then echo 'CHECK ONLY'; elif $FORCE_UPDATE; then echo 'FORCE UPDATE'; else echo 'AUTO UPDATE'; fi)"
log "============================================"

if [[ -n "$TARGET_PACK" ]]; then
    # Update a specific modpack
    if ! config_get ".modpacks.\"${TARGET_PACK}\"" | jq -e '.' &>/dev/null; then
        die "Unknown modpack key: ${TARGET_PACK}"
    fi
    update_modpack "$TARGET_PACK"
else
    # Update all configured modpacks
    while IFS= read -r pack_key; do
        update_modpack "$pack_key" || true
    done < <(config_get '.modpacks | keys[]')
fi

log "============================================"
log "  Update check complete"
log "============================================"
