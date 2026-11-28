#!/usr/bin/env bash
# ==============================================================================
# AETHER — Comprehensive Atomic Backup Script
# Snapshots every SDDM and Hyprlock destination with exact ownership & checksums
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${SCRIPT_DIR}/lib.sh"
aether_init_paths

UPDATE_LATEST=1
while [ $# -gt 0 ]; do
    case "$1" in
        --no-latest)
            UPDATE_LATEST=0
            shift
            ;;
        -h|--help)
            echo "Usage: $0 [--no-latest]"
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

TIMESTAMP="$(date +'%Y%m%d_%H%M%S')_$$"
BACKUP_DIR="${BACKUP_ROOT}/${TIMESTAMP}"
STAGE_DIR="${BACKUP_DIR}.staging"

cleanup_staging() {
    if [ -d "${STAGE_DIR}" ]; then
        rm -rf -- "${STAGE_DIR}" 2>/dev/null || {
            chmod -R u+rwX -- "${STAGE_DIR}" 2>/dev/null || true
            rm -rf -- "${STAGE_DIR}" 2>/dev/null || run_sys rm -rf -- "${STAGE_DIR}" || true
        }
    fi
}
trap cleanup_staging EXIT

mkdir -p -- "${BACKUP_ROOT}" "${STAGE_DIR}"

echo -e "\033[1;35m[AETHER]\033[0m Starting safe configuration backup..."
echo -e "\033[1;34m[INFO]\033[0m Destination: ${BACKUP_DIR}"

MANIFEST="${STAGE_DIR}/manifest.txt"
cat <<EOF > "${MANIFEST}"
# AETHER Backup Manifest
DATE=$(date -Iseconds)
HOST=${HOSTNAME:-$(uname -n)}
USER=${USER:-unknown}
EOF

set_kv "${MANIFEST}" "HYPR_DIR_PREEXISTED" "$([ -d "${HYPR_DIR}" ] || [ -L "${HYPR_DIR}" ] && echo true || echo false)"
set_kv "${MANIFEST}" "HYPR_SCRIPTS_PREEXISTED" "$([ -d "${HYPR_SCRIPTS_DIR}" ] || [ -L "${HYPR_SCRIPTS_DIR}" ] && echo true || echo false)"

# Snapshot SDDM destinations
snapshot_entry "SDDM_CONF" "${SDDM_CONF}" "${STAGE_DIR}" "${MANIFEST}" 1
snapshot_entry "SDDM_CONF_D" "${SDDM_CONF_D}" "${STAGE_DIR}" "${MANIFEST}" 1
snapshot_entry "SDDM_DROPIN" "${SDDM_DROPIN}" "${STAGE_DIR}" "${MANIFEST}" 1
snapshot_entry "AETHER_THEME" "${SDDM_THEME_DIR}" "${STAGE_DIR}" "${MANIFEST}" 1

# Snapshot all 4 Hyprlock destinations touched by installer
snapshot_entry "HYPRLOCK_CONF" "${HYPR_CONF}" "${STAGE_DIR}" "${MANIFEST}" 0
snapshot_entry "AETHER_HYPR_CONF" "${AETHER_HYPR_CONF}" "${STAGE_DIR}" "${MANIFEST}" 0
snapshot_entry "AETHER_COLORS_CONF" "${AETHER_COLORS_CONF}" "${STAGE_DIR}" "${MANIFEST}" 0
snapshot_entry "AETHER_MEDIA_SCRIPT" "${AETHER_MEDIA_SCRIPT}" "${STAGE_DIR}" "${MANIFEST}" 0

# Commit backup atomically
set_kv "${MANIFEST}" "BACKUP_COMPLETE" "true"
mv -- "${STAGE_DIR}" "${BACKUP_DIR}"
trap - EXIT

if [ "${UPDATE_LATEST}" -eq 1 ]; then
    ln -sfn -- "${BACKUP_DIR}" "${LATEST_LINK}"
fi

echo -e "\033[1;32m[SUCCESS]\033[0m Atomic backup completed: ${BACKUP_DIR}"