#!/usr/bin/env bash
# ==============================================================================
# AETHER — Safe Manifest-Driven Uninstallation Script
# Validates manifest & backup first, prompts before modifying active configs,
# and refuses deletions that would leave broken symlinks or SDDM references.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${SCRIPT_DIR}/lib.sh"
aether_init_paths

hyprlock_points_to_aether() {
    [ -L "${HYPR_CONF}" ] || return 1
    local raw_link res_link res_aether
    raw_link="$(readlink -- "${HYPR_CONF}" 2>/dev/null || true)"
    res_link="$(readlink -f -- "${HYPR_CONF}" 2>/dev/null || true)"
    res_aether="$(readlink -f -- "${AETHER_HYPR_CONF}" 2>/dev/null || true)"
    [ "${raw_link}" = "${AETHER_HYPR_CONF}" ] ||
        [ "${raw_link}" = "aether-hyprlock.conf" ] ||
        [ "${raw_link}" = "./aether-hyprlock.conf" ] ||
        { [ -n "${res_link}" ] && [ "${res_link}" = "${AETHER_HYPR_CONF}" ]; } ||
        { [ -n "${res_link}" ] && [ -n "${res_aether}" ] && [ "${res_link}" = "${res_aether}" ]; }
}

sddm_main_refs_aether() {
    { [ -f "${SDDM_CONF}" ] || [ -L "${SDDM_CONF}" ]; } || return 1
    [ "$(sddm_get_theme_current "${SDDM_CONF}" 2>/dev/null || true)" = "aether" ]
}

sddm_dropin_refs_aether() {
    { [ -f "${SDDM_DROPIN}" ] || [ -L "${SDDM_DROPIN}" ]; } || return 1
    [ "$(sddm_get_theme_current "${SDDM_DROPIN}" 2>/dev/null || true)" = "aether" ]
}

any_aether_artifacts_present() {
    [ -L "${HYPR_CONF}" ] && hyprlock_points_to_aether && return 0
    [ -e "${AETHER_HYPR_CONF}" ] || [ -L "${AETHER_HYPR_CONF}" ] && return 0
    [ -e "${AETHER_COLORS_CONF}" ] || [ -L "${AETHER_COLORS_CONF}" ] && return 0
    [ -e "${AETHER_MEDIA_SCRIPT}" ] || [ -L "${AETHER_MEDIA_SCRIPT}" ] && return 0
    sddm_dropin_refs_aether && return 0
    [ -d "${SDDM_THEME_DIR}" ] && [ -f "${SDDM_THEME_DIR}/metadata.desktop" ] && return 0
    return 1
}

echo -e "\033[1;35m[AETHER]\033[0m Starting safe uninstallation..."

# 1. Validate installation manifest
if [ ! -e "${MANIFEST_LOG}" ]; then
    if ! any_aether_artifacts_present; then
        echo "  ✓ AETHER is not currently installed (no manifest or AETHER files found). Nothing to do."
        exit 0
    fi
    echo -e "\033[1;31m[ERROR]\033[0m Install manifest missing (${MANIFEST_LOG}), but AETHER artifacts exist." >&2
    echo "  If you have a valid backup, run: ./scripts/restore.sh" >&2
    exit 1
fi

if ! validate_install_manifest "${MANIFEST_LOG}"; then
    echo -e "\033[1;31m[ERROR]\033[0m Invalid or corrupt install manifest: ${MANIFEST_LOG}" >&2
    echo "  Refusing destructive cleanup to protect active and pre-existing configurations." >&2
    exit 1
fi

# 2. Locate and validate matching backup
BACKUP_PATH="$(get_kv "${MANIFEST_LOG}" "BACKUP_PATH")"
BACKUP_VALID=false
if validate_backup_dir "${BACKUP_PATH}" >/dev/null 2>&1; then
    BACKUP_VALID=true
    BMF="${BACKUP_PATH}/manifest.txt"
    ORIG_THEME_STATE="$(get_kv "${BMF}" "AETHER_THEME_STATE")"
    ORIG_DROPIN_STATE="$(get_kv "${BMF}" "SDDM_DROPIN_STATE")"
    ORIG_AETHER_HYPR_STATE="$(get_kv "${BMF}" "AETHER_HYPR_CONF_STATE")"
    ORIG_AETHER_COLORS_STATE="$(get_kv "${BMF}" "AETHER_COLORS_CONF_STATE")"
    ORIG_AETHER_MEDIA_STATE="$(get_kv "${BMF}" "AETHER_MEDIA_SCRIPT_STATE")"
else
    ORIG_THEME_STATE="unknown"
    ORIG_DROPIN_STATE="unknown"
    ORIG_AETHER_HYPR_STATE="unknown"
    ORIG_AETHER_COLORS_STATE="unknown"
    ORIG_AETHER_MEDIA_STATE="unknown"
fi

# 3. Report configurations and files affected before prompting
echo -e "\n\033[1;34m[PLAN]\033[0m Affected files & current active references:"
echo "  - Install Status        : $(get_kv "${MANIFEST_LOG}" "INSTALL_STATUS")"
echo "  - Matched Backup        : ${BACKUP_PATH} (valid=${BACKUP_VALID})"
echo "  - SDDM Theme Dir        : ${SDDM_THEME_DIR} (pre-existing=${ORIG_THEME_STATE})"
echo "  - SDDM Drop-in          : ${SDDM_DROPIN} (pre-existing=${ORIG_DROPIN_STATE}, active=$(sddm_dropin_refs_aether && echo yes || echo no))"
echo "  - SDDM Main Config      : ${SDDM_CONF} (points_to_aether=$(sddm_main_refs_aether && echo yes || echo no))"
echo "  - Hyprlock Config       : ${HYPR_CONF} (points_to_aether=$(hyprlock_points_to_aether && echo yes || echo no))"

# 4. Ask user whether they want full restoration
do_restore="n"
if ! read -rp "  Restore original pre-installation configurations & dotfiles symlinks now? (Y/n): " do_restore; then
    do_restore="n"
fi
echo ""

# 5. Branch A: Restoration accepted
if [[ ! "${do_restore}" =~ ^[Nn]$ ]]; then
    if [ "${BACKUP_VALID}" != "true" ]; then
        validate_backup_dir "${BACKUP_PATH}" || true
        echo -e "\033[1;31m[ERROR]\033[0m Cannot restore without a valid backup. Active configurations left untouched." >&2
        exit 1
    fi
    "${PROJECT_ROOT}/scripts/restore.sh" "${BACKUP_PATH}"
    echo -e "\033[1;32m[SUCCESS]\033[0m AETHER has been cleanly uninstalled and pre-installation state restored!"
    exit 0
fi

# 6. Branch B: Restoration declined -> remove ONLY unreferenced AETHER-created files
echo -e "\033[1;33m[NOTICE]\033[0m Restoration declined. Removing only safe, unreferenced AETHER files..."
if [ "${BACKUP_VALID}" != "true" ]; then
    echo -e "  \033[1;33m! Valid backup unavailable; cannot verify which files pre-existed. Leaving files untouched.\033[0m"
    exit 0
fi

PRESERVED_REFS=false

# SDDM drop-in: never delete if it pre-existed
if [ -e "${SDDM_DROPIN}" ] || [ -L "${SDDM_DROPIN}" ]; then
    if [ "${ORIG_DROPIN_STATE}" = "none" ]; then
        run_sys rm -rf -- "${SDDM_DROPIN}"
        echo "  ✓ Removed AETHER-created ${SDDM_DROPIN}"
        if [ "$(get_kv "${BMF}" "SDDM_CONF_D_STATE")" = "none" ] && [ -d "${SDDM_CONF_D}" ] && [ ! -L "${SDDM_CONF_D}" ]; then
            run_sys rmdir -- "${SDDM_CONF_D}" 2>/dev/null || true
        fi
    else
        echo -e "  \033[1;33m! Preserving ${SDDM_DROPIN} (pre-dated AETHER installation)\033[0m"
    fi
fi

# SDDM theme dir: never delete pre-existing dir OR dir still referenced by active SDDM config
if [ -e "${SDDM_THEME_DIR}" ] || [ -L "${SDDM_THEME_DIR}" ]; then
    if [ "${ORIG_THEME_STATE}" != "none" ]; then
        echo -e "  \033[1;33m! Preserving ${SDDM_THEME_DIR} (pre-dated AETHER installation)\033[0m"
        PRESERVED_REFS=true
    elif sddm_main_refs_aether || sddm_dropin_refs_aether; then
        echo -e "  \033[1;33m! Preserving ${SDDM_THEME_DIR} (still referenced by active SDDM config)\033[0m"
        PRESERVED_REFS=true
    else
        run_sys rm -rf -- "${SDDM_THEME_DIR}"
        echo "  ✓ Removed unreferenced ${SDDM_THEME_DIR}"
    fi
fi

# Hyprlock helper files: never delete while hyprlock.conf still points to aether-hyprlock.conf
if hyprlock_points_to_aether; then
    echo -e "  \033[1;33m! Preserving AETHER Hyprlock files because ${HYPR_CONF} still points to ${AETHER_HYPR_CONF}\033[0m"
    PRESERVED_REFS=true
else
    for item_pair in \
        "ORIG_AETHER_HYPR_STATE:${AETHER_HYPR_CONF}" \
        "ORIG_AETHER_COLORS_STATE:${AETHER_COLORS_CONF}" \
        "ORIG_AETHER_MEDIA_STATE:${AETHER_MEDIA_SCRIPT}"; do
        var_name="${item_pair%%:*}"
        dest_path="${item_pair#*:}"
        orig_state="${!var_name}"
        if [ -e "${dest_path}" ] || [ -L "${dest_path}" ]; then
            if [ "${orig_state}" = "none" ]; then
                rm -rf -- "${dest_path}"
                echo "  ✓ Removed unreferenced ${dest_path}"
            else
                echo -e "  \033[1;33m! Preserving ${dest_path} (pre-dated AETHER installation)\033[0m"
            fi
        fi
    done
fi

if [ "${PRESERVED_REFS}" = "false" ] && ! sddm_main_refs_aether && ! sddm_dropin_refs_aether; then
    rm -f -- "${MANIFEST_LOG}"
    echo "  ✓ Cleaned install manifest"
else
    echo -e "  \033[1;34m[INFO]\033[0m Preserved ${MANIFEST_LOG} for future restoration (./scripts/restore.sh)"
fi

echo -e "\033[1;32m[SUCCESS]\033[0m Safe uninstall finished with zero broken references."