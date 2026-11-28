#!/usr/bin/env bash
# ==============================================================================
# AETHER — Deterministic System Restoration Script
# Restores exact pre-installation files, directories, and symlinks
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${SCRIPT_DIR}/lib.sh"
aether_init_paths

TARGET_BACKUP="${1:-${BACKUP_ROOT}/latest}"

if [ ! -e "${TARGET_BACKUP}" ]; then
    echo -e "\033[1;31m[ERROR]\033[0m No backup found at: ${TARGET_BACKUP}" >&2
    exit 1
fi

REAL_BACKUP_PATH="$(readlink -f -- "${TARGET_BACKUP}")"
validate_backup_dir "${REAL_BACKUP_PATH}"
MANIFEST="${REAL_BACKUP_PATH}/manifest.txt"

echo -e "\033[1;35m[AETHER]\033[0m Starting exact system restoration..."
echo -e "\033[1;34m[INFO]\033[0m Sourced from: ${REAL_BACKUP_PATH}"

# 1. Restore SDDM drop-in & clean up drop-in dir only if AETHER created it
restore_entry "SDDM_DROPIN" "${SDDM_DROPIN}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 1
if [ "$(get_kv "${MANIFEST}" "SDDM_CONF_D_STATE")" = "none" ] && [ -d "${SDDM_CONF_D}" ] && [ ! -L "${SDDM_CONF_D}" ]; then
    run_sys rmdir -- "${SDDM_CONF_D}" 2>/dev/null || true
fi

# 2. Restore /etc/sddm.conf and /usr/share/sddm/themes/aether exactly
restore_entry "SDDM_CONF" "${SDDM_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 1
restore_entry "AETHER_THEME" "${SDDM_THEME_DIR}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 1
echo "  ✓ Restored SDDM configuration and theme state"

# 3. Restore all 4 Hyprlock destinations (unlinks symlinks before file restore)
restore_entry "HYPRLOCK_CONF" "${HYPR_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0
restore_entry "AETHER_HYPR_CONF" "${AETHER_HYPR_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0
restore_entry "AETHER_COLORS_CONF" "${AETHER_COLORS_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0
restore_entry "AETHER_MEDIA_SCRIPT" "${AETHER_MEDIA_SCRIPT}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0
echo "  ✓ Restored Hyprlock configuration, colors, and helper files"

# 4. Clean up Hypr directories only if AETHER created them and they are empty
if [ "$(get_kv "${MANIFEST}" "HYPR_SCRIPTS_PREEXISTED")" = "false" ] && [ -d "${HYPR_SCRIPTS_DIR}" ] && [ ! -L "${HYPR_SCRIPTS_DIR}" ]; then
    rmdir -- "${HYPR_SCRIPTS_DIR}" 2>/dev/null || true
fi
if [ "$(get_kv "${MANIFEST}" "HYPR_DIR_PREEXISTED")" = "false" ] && [ -d "${HYPR_DIR}" ] && [ ! -L "${HYPR_DIR}" ]; then
    rmdir -- "${HYPR_DIR}" 2>/dev/null || true
fi

rm -f -- "${MANIFEST_LOG}"
echo -e "\033[1;32m[SUCCESS]\033[0m Full system restoration completed cleanly!"