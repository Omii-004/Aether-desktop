#!/usr/bin/env bash
# ==============================================================================
# AETHER — Safe Manifest-Driven Uninstallation Script
# Enforces authoritative baseline checks, confirmation-gated recovery when
# manifest is absent, and active/pre-existing protection when declined.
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
    [ -L "${BASELINE_LINK}" ] || [ -e "${BASELINE_LINK}" ] && return 0
    return 1
}

echo -e "\033[1;35m[AETHER]\033[0m Starting safe uninstallation..."

# 1. Missing or invalid install manifest handling
if [ ! -e "${MANIFEST_LOG}" ] && [ ! -L "${MANIFEST_LOG}" ]; then
    if ! any_aether_artifacts_present; then
        echo "  ✓ AETHER is not currently installed (no manifest or AETHER files found). Nothing to do."
        exit 0
    fi

    echo -e "\033[1;33m[WARNING]\033[0m Install manifest missing (${MANIFEST_LOG}), but AETHER artifacts/pointers exist."
    CAND_BASE=""
    CAND_LATEST=""
    if [ -e "${BASELINE_LINK}" ] && validate_backup_dir "$(readlink -f -- "${BASELINE_LINK}")" >/dev/null 2>&1; then
        CAND_BASE="$(readlink -f -- "${BASELINE_LINK}")"
    fi
    if [ -e "${LATEST_LINK}" ] && validate_backup_dir "$(readlink -f -- "${LATEST_LINK}")" >/dev/null 2>&1; then
        CAND_LATEST="$(readlink -f -- "${LATEST_LINK}")"
    fi

    CANDIDATE="${CAND_BASE:-${CAND_LATEST}}"
    if [ -z "${CANDIDATE}" ]; then
        echo -e "\033[1;31m[ERROR]\033[0m No valid backup snapshot found; refusing unsafe deletion." >&2
        exit 1
    fi

    if [ -n "${CAND_BASE}" ] && [ -n "${CAND_LATEST}" ] && [ "${CAND_BASE}" != "${CAND_LATEST}" ]; then
        echo -e "  \033[1;33m! Notice: baseline (${CAND_BASE}) and latest (${CAND_LATEST}) point to different snapshots.\033[0m"
    fi

    BMF_CAND="${CANDIDATE}/manifest.txt"
    echo "  Candidate validated backup : ${CANDIDATE}"
    echo "  Snapshot date              : $(get_kv "${BMF_CAND}" "DATE")"
    echo "  Recovery consequences      :"
    echo "    - ${SDDM_CONF} -> $(get_kv "${BMF_CAND}" "SDDM_CONF_STATE")"
    echo "    - ${SDDM_DROPIN} -> $(get_kv "${BMF_CAND}" "SDDM_DROPIN_STATE")"
    echo "    - ${SDDM_THEME_DIR} -> $(get_kv "${BMF_CAND}" "AETHER_THEME_STATE")"
    echo "    - ${HYPR_CONF} -> $(get_kv "${BMF_CAND}" "HYPRLOCK_CONF_STATE")"
    echo "    - AETHER Hyprlock helper files -> restored/removed per backup manifest"

    confirm_fallback="n"
    if ! read -rp "  Restore from validated backup ${CANDIDATE} now? (y/N): " confirm_fallback; then
        confirm_fallback="n"
        echo ""
    fi
    if [[ "${confirm_fallback}" =~ ^[Yy]$ ]]; then
        "${PROJECT_ROOT}/scripts/restore.sh" "${CANDIDATE}"
        rm -f -- "${BASELINE_LINK}"
        echo -e "\033[1;32m[SUCCESS]\033[0m Recovered pre-installation state from ${CANDIDATE}."
        exit 0
    fi
    echo "  Aborted without modifying or deleting any files."
    exit 1
fi

if ! validate_install_manifest "${MANIFEST_LOG}"; then
    echo -e "\033[1;31m[ERROR]\033[0m Invalid or corrupt install manifest: ${MANIFEST_LOG}" >&2
    echo "  Refusing destructive cleanup to protect active and pre-existing configurations." >&2
    exit 1
fi

# 2. Validate authoritative baseline consistency before any plan/action
BACKUP_PATH="$(get_kv "${MANIFEST_LOG}" "BASELINE_BACKUP_PATH")"
BACKUP_VALID=false
if verify_baseline_authority "${MANIFEST_LOG}"; then
    BACKUP_VALID=true
    BMF="${BACKUP_PATH}/manifest.txt"
    ORIG_THEME_STATE="$(get_kv "${BMF}" "AETHER_THEME_STATE")"
    ORIG_DROPIN_STATE="$(get_kv "${BMF}" "SDDM_DROPIN_STATE")"
    ORIG_AETHER_HYPR_STATE="$(get_kv "${BMF}" "AETHER_HYPR_CONF_STATE")"
    ORIG_AETHER_COLORS_STATE="$(get_kv "${BMF}" "AETHER_COLORS_CONF_STATE")"
    ORIG_AETHER_MEDIA_STATE="$(get_kv "${BMF}" "AETHER_MEDIA_SCRIPT_STATE")"
else
    # If verify_baseline_authority failed specifically due to disagreement vs missing payload, halt safely
    if [ -L "${BASELINE_LINK}" ] || [ -e "${BASELINE_LINK}" ]; then
        AUTH_REAL="$(readlink -f -- "${BACKUP_PATH}" 2>/dev/null || true)"
        PTR_REAL="$(readlink -f -- "${BASELINE_LINK}" 2>/dev/null || true)"
        if [ -z "${PTR_REAL}" ] || [ "${PTR_REAL}" != "${AUTH_REAL}" ]; then
            echo -e "\033[1;31m[ERROR]\033[0m Baseline disagreement prevents safe automatic uninstall." >&2
            exit 1
        fi
    fi
    ORIG_THEME_STATE="unknown"
    ORIG_DROPIN_STATE="unknown"
    ORIG_AETHER_HYPR_STATE="unknown"
    ORIG_AETHER_COLORS_STATE="unknown"
    ORIG_AETHER_MEDIA_STATE="unknown"
fi

# 3. Explain affected targets before prompting
echo -e "\n\033[1;34m[PLAN]\033[0m Affected files & current active references:"
echo "  - Install Status        : $(get_kv "${MANIFEST_LOG}" "INSTALL_STATUS")"
echo "  - Authoritative Baseline: ${BACKUP_PATH} (valid=${BACKUP_VALID})"
echo "  - SDDM Theme Dir        : ${SDDM_THEME_DIR} (pre-existing=${ORIG_THEME_STATE})"
echo "  - SDDM Drop-in          : ${SDDM_DROPIN} (pre-existing=${ORIG_DROPIN_STATE}, active=$(sddm_dropin_refs_aether && echo yes || echo no))"
echo "  - SDDM Main Config      : ${SDDM_CONF} (points_to_aether=$(sddm_main_refs_aether && echo yes || echo no))"
echo "  - Hyprlock Config       : ${HYPR_CONF} (points_to_aether=$(hyprlock_points_to_aether && echo yes || echo no))"

# 4. Ask user whether to restore baseline
do_restore="n"
if ! read -rp "  Restore original pre-installation configurations & dotfiles symlinks now? (Y/n): " do_restore; then
    do_restore="n"
fi
echo ""

# 5. Branch A: Restoration accepted
if [[ ! "${do_restore}" =~ ^[Nn]$ ]]; then
    if [ "${BACKUP_VALID}" != "true" ]; then
        echo -e "\033[1;31m[ERROR]\033[0m Cannot restore without a valid authoritative baseline backup. Active configurations left untouched." >&2
        exit 1
    fi
    "${PROJECT_ROOT}/scripts/restore.sh" "${BACKUP_PATH}"
    echo -e "\033[1;32m[SUCCESS]\033[0m AETHER has been cleanly uninstalled and pre-installation baseline restored!"
    exit 0
fi

# 6. Branch B: Restoration declined -> remove ONLY unreferenced AETHER-created files
echo -e "\033[1;33m[NOTICE]\033[0m Restoration declined. Removing only safe, unreferenced AETHER-created files..."
if [ "${BACKUP_VALID}" != "true" ]; then
    echo -e "  \033[1;33m! Valid baseline backup unavailable; leaving files and manifest untouched.\033[0m"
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
        PRESERVED_REFS=true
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

# Hyprlock helper files: never delete while hyprlock.conf still points to aether-hyprlock.conf,
# and mark PRESERVED_REFS=true whenever any pre-existing overwritten file remains.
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
                echo -e "  \033[1;33m! Preserving ${dest_path} (pre-dated AETHER installation; retains overwritten content until restored)\033[0m"
                PRESERVED_REFS=true
            fi
        fi
    done
fi

if [ "${PRESERVED_REFS}" = "false" ] && ! sddm_main_refs_aether && ! sddm_dropin_refs_aether; then
    rm -f -- "${MANIFEST_LOG}" "${BASELINE_LINK}"
    echo "  ✓ Cleaned install manifest and baseline pointer"
else
    echo -e "  \033[1;34m[INFO]\033[0m Preserved ${MANIFEST_LOG} & ${BASELINE_LINK} for future restoration (./scripts/restore.sh)"
fi

echo -e "\033[1;32m[SUCCESS]\033[0m Safe uninstall finished with zero broken references."