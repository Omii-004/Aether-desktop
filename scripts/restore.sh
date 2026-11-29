#!/usr/bin/env bash
# ==============================================================================
# AETHER — Crash-Safe System Restoration Script
# Validates manifest/baseline authority and restores states via staged swaps
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${SCRIPT_DIR}/lib.sh"
aether_init_paths

export AETHER_RESTORE_EXTERNAL_TARGETS=0
EXPLICIT_BACKUP=""

while [ $# -gt 0 ]; do
    case "$1" in
        --restore-external-targets)
            export AETHER_RESTORE_EXTERNAL_TARGETS=1
            shift
            ;;
        -h|--help)
            echo "Usage: $0 [--restore-external-targets] [BACKUP_DIR]"
            exit 0
            ;;
        -*)
            echo "[ERROR] Unknown option: $1" >&2
            exit 1
            ;;
        *)
            if [ -n "${EXPLICIT_BACKUP}" ]; then
                echo "[ERROR] Multiple backup paths provided." >&2
                exit 1
            fi
            EXPLICIT_BACKUP="$1"
            shift
            ;;
    esac
done

INSTALL_MF_ARG=""
AUTH_BASELINE=""
TARGET_BACKUP=""

if [ -n "${EXPLICIT_BACKUP}" ]; then
    TARGET_BACKUP="${EXPLICIT_BACKUP}"
    if validate_install_manifest "${MANIFEST_LOG}" >/dev/null 2>&1; then
        INSTALL_MF_ARG="${MANIFEST_LOG}"
        AUTH_BASELINE="$(get_kv "${MANIFEST_LOG}" "BASELINE_BACKUP_PATH")"
    fi
elif [ -e "${MANIFEST_LOG}" ] || [ -L "${MANIFEST_LOG}" ]; then
    if ! validate_install_manifest "${MANIFEST_LOG}"; then
        echo -e "\033[1;31m[ERROR]\033[0m Invalid or corrupt install manifest: ${MANIFEST_LOG}" >&2
        echo "  Inspect backups manually and pass an explicit backup directory to restore.sh <BACKUP_DIR>." >&2
        exit 1
    fi
    verify_baseline_authority "${MANIFEST_LOG}"
    INSTALL_MF_ARG="${MANIFEST_LOG}"
    AUTH_BASELINE="$(get_kv "${MANIFEST_LOG}" "BASELINE_BACKUP_PATH")"
    TARGET_BACKUP="${AUTH_BASELINE}"
else
    # Install manifest missing: never auto-restore blindly from latest or baseline
    CANDIDATE=""
    if [ -e "${BASELINE_LINK}" ] && validate_backup_dir "$(readlink -f -- "${BASELINE_LINK}")" >/dev/null 2>&1; then
        CANDIDATE="$(readlink -f -- "${BASELINE_LINK}")"
    elif [ -e "${LATEST_LINK}" ] && validate_backup_dir "$(readlink -f -- "${LATEST_LINK}")" >/dev/null 2>&1; then
        CANDIDATE="$(readlink -f -- "${LATEST_LINK}")"
    fi

    if [ -z "${CANDIDATE}" ]; then
        echo -e "\033[1;31m[ERROR]\033[0m No install manifest or valid backup snapshot found." >&2
        exit 1
    fi
    if { [ -L "${BASELINE_LINK}" ] || [ -e "${BASELINE_LINK}" ]; } && [ "${CANDIDATE}" != "$(readlink -f -- "${BASELINE_LINK}" 2>/dev/null || true)" ]; then
        echo -e "\033[1;33m[WARNING]\033[0m Baseline pointer (${BASELINE_LINK}) is unavailable or unvalidated; fallback selected ${CANDIDATE}."
    fi

    BMF_CAND="${CANDIDATE}/manifest.txt"
    echo -e "\033[1;33m[WARNING]\033[0m Install manifest is missing (${MANIFEST_LOG})."
    echo "  Candidate validated backup : ${CANDIDATE}"
    echo "  Backup timestamp           : $(get_kv "${BMF_CAND}" "DATE")"
    echo "  Recovery consequences      :"
    echo "    - ${SDDM_CONF} -> $(get_kv "${BMF_CAND}" "SDDM_CONF_STATE")"
    echo "    - ${SDDM_DROPIN} -> $(get_kv "${BMF_CAND}" "SDDM_DROPIN_STATE")"
    echo "    - ${SDDM_THEME_DIR} -> $(get_kv "${BMF_CAND}" "AETHER_THEME_STATE")"
    echo "    - ${HYPR_CONF} -> $(get_kv "${BMF_CAND}" "HYPRLOCK_CONF_STATE")"
    confirm="n"
    if ! read -rp "  Proceed restoring from ${CANDIDATE}? (y/N): " confirm; then
        confirm="n"
    fi
    if [[ ! "${confirm}" =~ ^[Yy]$ ]]; then
        echo "  Aborted. No files modified."
        exit 1
    fi
    TARGET_BACKUP="${CANDIDATE}"
fi

if [ ! -e "${TARGET_BACKUP}" ]; then
    echo -e "\033[1;31m[ERROR]\033[0m Backup directory not found: ${TARGET_BACKUP}" >&2
    exit 1
fi

REAL_BACKUP_PATH="$(readlink -f -- "${TARGET_BACKUP}")"
validate_backup_dir "${REAL_BACKUP_PATH}"
MANIFEST="${REAL_BACKUP_PATH}/manifest.txt"

echo -e "\033[1;35m[AETHER]\033[0m Starting crash-safe system restoration..."
echo -e "\033[1;34m[INFO]\033[0m Sourced from: ${REAL_BACKUP_PATH}"

# 1. Restore SDDM drop-in & remove drop-in dir only if AETHER created it
restore_entry "SDDM_DROPIN" "${SDDM_DROPIN}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 1 "${INSTALL_MF_ARG}"
if [ "$(get_kv "${MANIFEST}" "SDDM_CONF_D_STATE")" = "none" ] && [ -d "${SDDM_CONF_D}" ] && [ ! -L "${SDDM_CONF_D}" ]; then
    run_sys rmdir -- "${SDDM_CONF_D}" 2>/dev/null || true
fi

# 2. Restore /etc/sddm.conf and /usr/share/sddm/themes/aether
restore_entry "SDDM_CONF" "${SDDM_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 1 "${INSTALL_MF_ARG}"
restore_entry "AETHER_THEME" "${SDDM_THEME_DIR}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 1 "${INSTALL_MF_ARG}"
echo "  ✓ Restored SDDM configuration and theme state"

# 3. Restore all 4 Hyprlock destinations safely
restore_entry "HYPRLOCK_CONF" "${HYPR_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0 "${INSTALL_MF_ARG}"
restore_entry "AETHER_HYPR_CONF" "${AETHER_HYPR_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0 "${INSTALL_MF_ARG}"
restore_entry "AETHER_COLORS_CONF" "${AETHER_COLORS_CONF}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0 "${INSTALL_MF_ARG}"
restore_entry "AETHER_MEDIA_SCRIPT" "${AETHER_MEDIA_SCRIPT}" "${REAL_BACKUP_PATH}" "${MANIFEST}" 0 "${INSTALL_MF_ARG}"
echo "  ✓ Restored Hyprlock configuration, colors, and helper files"

# 4. Clean up Hypr directories only if AETHER created them and they are empty
if [ "$(get_kv "${MANIFEST}" "HYPR_SCRIPTS_PREEXISTED")" = "false" ] && [ -d "${HYPR_SCRIPTS_DIR}" ] && [ ! -L "${HYPR_SCRIPTS_DIR}" ]; then
    rmdir -- "${HYPR_SCRIPTS_DIR}" 2>/dev/null || true
fi
if [ "$(get_kv "${MANIFEST}" "HYPR_DIR_PREEXISTED")" = "false" ] && [ -d "${HYPR_DIR}" ] && [ ! -L "${HYPR_DIR}" ]; then
    rmdir -- "${HYPR_DIR}" 2>/dev/null || true
fi

# Clear baseline authority references ONLY when the authoritative baseline itself was restored
AUTH_REAL="$(readlink -f -- "${AUTH_BASELINE:-}" 2>/dev/null || true)"
BASE_LINK_REAL="$(readlink -f -- "${BASELINE_LINK}" 2>/dev/null || true)"
if [ -e "${MANIFEST_LOG}" ] || [ -L "${MANIFEST_LOG}" ]; then
    if [ -n "${AUTH_REAL}" ] && [ "${REAL_BACKUP_PATH}" = "${AUTH_REAL}" ]; then
        rm -f -- "${BASELINE_LINK}" "${MANIFEST_LOG}"
    else
        echo "  [INFO] Restored non-baseline snapshot; recovery manifest and baseline pointer retained."
    fi
elif [ -n "${BASE_LINK_REAL}" ] && [ "${REAL_BACKUP_PATH}" = "${BASE_LINK_REAL}" ]; then
    rm -f -- "${BASELINE_LINK}"
elif [ -L "${BASELINE_LINK}" ] || [ -e "${BASELINE_LINK}" ]; then
    echo "  [INFO] Restored non-baseline snapshot; existing baseline pointer (${BASELINE_LINK}) retained."
fi

echo -e "\033[1;32m[SUCCESS]\033[0m Full system restoration completed cleanly!"