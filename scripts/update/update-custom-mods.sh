#!/usr/bin/env bash
# =============================================================================
# ATM10 Network - Custom Mods Updater (Modrinth API)
# =============================================================================
# Downloads/updates the custom mods listed in modpacks.json that are NOT
# part of the base ATM10 modpack (performance mods, economy, permissions, etc).
#
# These mods are cached in staging/custom-mods/ and re-installed after each
# modpack update via update-modpack.sh.
#
# Requirements: curl, jq
#
# Usage:
#   ./update-custom-mods.sh              # Update all custom mods
#   ./update-custom-mods.sh --check      # Check only, don't download
#   ./update-custom-mods.sh --install     # Also copy into server mods/ dirs
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NETWORK_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/modpacks.json"
SERVERS_DIR="${NETWORK_ROOT}/servers"
CUSTOM_MODS_DIR="${SCRIPT_DIR}/staging/custom-mods"
VERSIONS_FILE="${CUSTOM_MODS_DIR}/versions.json"
LOG_FILE="${SCRIPT_DIR}/update-mods.log"

# Modrinth API (no key required, but rate-limited)
MR_API_BASE="https://api.modrinth.com/v2"
MR_USER_AGENT="ATM10-Network-Updater/1.0 (github.com/Mc-network)"

# Discord
DISCORD_WEBHOOK="${DISCORD_UPDATE_WEBHOOK:-}"

# Flags
CHECK_ONLY=false
INSTALL_TO_SERVERS=false

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

notify_discord() {
    if [[ -n "$DISCORD_WEBHOOK" ]]; then
        local payload
        payload=$(jq -n --arg content "$1" '{"content": $content}')
        curl -sS -H "Content-Type: application/json" \
            -d "$payload" "$DISCORD_WEBHOOK" > /dev/null 2>&1 || true
    fi
}

# Modrinth API call with user-agent and rate limiting
mr_api() {
    local endpoint="$1"
    curl -sS -H "User-Agent: ${MR_USER_AGENT}" "${MR_API_BASE}${endpoint}" 2>/dev/null
    # Respect rate limits: small delay between calls
    sleep 0.5
}

# Get the latest compatible version of a mod from Modrinth
get_latest_version() {
    local slug="$1"
    local game_version="$2"
    local loader="$3"

    local response
    response=$(mr_api "/project/${slug}/version?game_versions=%5B%22${game_version}%22%5D&loaders=%5B%22${loader}%22%5D")

    if [[ -z "$response" ]] || ! echo "$response" | jq -e '.[0]' &>/dev/null; then
        return 1
    fi

    # Get the latest (first) version
    echo "$response" | jq -r '.[0] | {
        version_id: .id,
        version_number: .version_number,
        name: .name,
        filename: .files[0].filename,
        url: .files[0].url,
        sha512: .files[0].hashes.sha512,
        date: .date_published
    }'
}

# Initialize or load the versions tracking file
load_versions() {
    if [[ ! -f "$VERSIONS_FILE" ]]; then
        echo '{}' > "$VERSIONS_FILE"
    fi
}

get_installed_version() {
    local slug="$1"
    jq -r --arg s "$slug" '.[$s].version_id // empty' "$VERSIONS_FILE"
}

set_installed_version() {
    local slug="$1"
    local version_id="$2"
    local version_number="$3"
    local filename="$4"
    local tmp
    tmp=$(mktemp)
    jq --arg s "$slug" --arg vid "$version_id" --arg vn "$version_number" --arg fn "$filename" \
        '.[$s] = {"version_id": $vid, "version_number": $vn, "filename": $fn, "updated": (now | todate)}' \
        "$VERSIONS_FILE" > "$tmp" && mv "$tmp" "$VERSIONS_FILE"
}

# Install custom mods into all ATM10 server mods/ directories
install_to_servers() {
    log "Installing custom mods to server instances..."

    # Get all servers that use custom mods (all modpack servers)
    local all_servers=()
    while IFS= read -r pack_key; do
        while IFS= read -r server; do
            all_servers+=("$server")
        done < <(jq -r ".modpacks.\"${pack_key}\".servers[]" "$CONFIG_FILE")
    done < <(jq -r '.modpacks | keys[]' "$CONFIG_FILE")

    # Deduplicate
    local unique_servers
    unique_servers=$(printf '%s\n' "${all_servers[@]}" | sort -u)

    while IFS= read -r server; do
        local mods_dir="${SERVERS_DIR}/${server}/mods"
        if [[ ! -d "$mods_dir" ]]; then
            log "  WARN: ${mods_dir} does not exist, skipping"
            continue
        fi

        local count=0
        for mod_jar in "${CUSTOM_MODS_DIR}"/*.jar; do
            if [[ -f "$mod_jar" ]]; then
                local filename
                filename=$(basename "$mod_jar")

                # Remove old versions of this mod (different version, same mod slug)
                # Custom mod filenames follow patterns like: mod-slug-1.2.3.jar
                local slug_prefix
                slug_prefix=$(echo "$filename" | sed -E 's/-[0-9]+\.[0-9]+.*//' | sed -E 's/_[0-9]+\.[0-9]+.*//')
                find "$mods_dir" -maxdepth 1 -name "${slug_prefix}*" -not -name "$filename" -delete 2>/dev/null || true

                cp "$mod_jar" "$mods_dir/"
                count=$((count + 1))
            fi
        done
        log "  ${server}: installed ${count} custom mods"
    done <<< "$unique_servers"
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
        --install|-i)
            INSTALL_TO_SERVERS=true
            shift
            ;;
        --help|-h)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --check, -c      Check for updates without downloading"
            echo "  --install, -i    Also copy mods into server mods/ directories"
            echo "  --help, -h       Show this help"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

# =============================================================================
# Main
# =============================================================================

command -v curl &>/dev/null || { echo "ERROR: curl required"; exit 1; }
command -v jq &>/dev/null || { echo "ERROR: jq required"; exit 1; }

if [[ ! -f "$CONFIG_FILE" ]]; then
    echo "ERROR: Config not found: $CONFIG_FILE"
    exit 1
fi

mkdir -p "$CUSTOM_MODS_DIR"
load_versions

GAME_VERSION=$(jq -r '.custom_mods.modrinth_game_version' "$CONFIG_FILE")
LOADER=$(jq -r '.custom_mods.modrinth_loader' "$CONFIG_FILE")

log "============================================"
log "  Custom Mods Update Check"
log "  Game: ${GAME_VERSION} | Loader: ${LOADER}"
log "  Mode: $(if $CHECK_ONLY; then echo 'CHECK ONLY'; else echo 'DOWNLOAD'; fi)"
log "============================================"

TOTAL=0
UPDATED=0
FAILED=0
UPDATES_AVAILABLE=()

while IFS= read -r slug; do
    TOTAL=$((TOTAL + 1))
    log "Checking ${slug}..."

    # Get latest version from Modrinth
    version_info=$(get_latest_version "$slug" "$GAME_VERSION" "$LOADER") || {
        log "  WARN: No compatible version found for ${slug} (${GAME_VERSION}/${LOADER})"
        FAILED=$((FAILED + 1))
        continue
    }

    latest_id=$(echo "$version_info" | jq -r '.version_id')
    latest_num=$(echo "$version_info" | jq -r '.version_number')
    latest_file=$(echo "$version_info" | jq -r '.filename')
    latest_url=$(echo "$version_info" | jq -r '.url')
    latest_hash=$(echo "$version_info" | jq -r '.sha512')

    installed_id=$(get_installed_version "$slug")

    if [[ "$installed_id" == "$latest_id" ]]; then
        log "  Up to date: ${latest_num} (${latest_file})"
        continue
    fi

    UPDATES_AVAILABLE+=("${slug} -> ${latest_num}")

    if [[ "$CHECK_ONLY" == true ]]; then
        log "  UPDATE AVAILABLE: ${installed_id:-none} -> ${latest_num}"
        continue
    fi

    # Download
    log "  Downloading ${latest_file}..."
    local_path="${CUSTOM_MODS_DIR}/${latest_file}"

    if curl -L -o "$local_path" --progress-bar "$latest_url"; then
        # Verify hash
        if command -v sha512sum &>/dev/null; then
            actual_hash=$(sha512sum "$local_path" | cut -d' ' -f1)
            if [[ "$actual_hash" != "$latest_hash" ]]; then
                log "  ERROR: Hash mismatch for ${latest_file}! Removing."
                rm -f "$local_path"
                FAILED=$((FAILED + 1))
                continue
            fi
            log "  Hash verified"
        fi

        # Remove old version of this mod
        while IFS= read -r old_file; do
            if [[ -n "$old_file" ]] && [[ "$old_file" != "$latest_file" ]]; then
                rm -f "${CUSTOM_MODS_DIR}/${old_file}"
                log "  Removed old: ${old_file}"
            fi
        done < <(jq -r --arg s "$slug" '.[$s].filename // empty' "$VERSIONS_FILE")

        set_installed_version "$slug" "$latest_id" "$latest_num" "$latest_file"
        UPDATED=$((UPDATED + 1))
        log "  Updated to ${latest_num}"
    else
        log "  ERROR: Failed to download ${latest_file}"
        FAILED=$((FAILED + 1))
    fi
done < <(jq -r '.custom_mods.mods[].slug' "$CONFIG_FILE")

# Install to servers if requested
if [[ "$INSTALL_TO_SERVERS" == true ]] && [[ "$CHECK_ONLY" == false ]]; then
    install_to_servers
fi

log "============================================"
log "  Results: ${TOTAL} mods checked"
log "  Updated: ${UPDATED} | Failed: ${FAILED}"
log "============================================"

if [[ ${#UPDATES_AVAILABLE[@]} -gt 0 ]]; then
    update_list=$(printf '\n  - %s' "${UPDATES_AVAILABLE[@]}")
    if [[ "$CHECK_ONLY" == true ]]; then
        notify_discord "Custom mod updates available:${update_list}"
    else
        notify_discord "Custom mods updated (${UPDATED}/${#UPDATES_AVAILABLE[@]}):${update_list}"
    fi
fi
