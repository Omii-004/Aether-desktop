#!/usr/bin/env bash
# ==============================================================================
# AETHER — Production-Hardened Safe Installer
# Preserves authoritative pre-AETHER baseline across retries and reinstalls.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${SCRIPT_DIR}/lib.sh"
aether_init_paths

TMP_FILES=()
cleanup_temps() {
    local f
    for f in "${TMP_FILES[@]:-}"; do
        [ -n "$f" ] && rm -f -- "$f" 2>/dev/null || true
    done
}

echo -e "\033[1;35m"
echo "    ___    ________________  ____________ "
echo "   /   |  / ____/_  __/ __ \/ ____/ __ \ "
echo "  / /| | / __/   / / / /_/ / __/ / /_/ / "
echo " / ___ |/ /___  / / / _, _/ /___/ _, _/  "
echo "/_/  |_/_____/ /_/ /_/ |_/_____/_/ |_|   "
echo -e "\033[0m"
echo -e "\033[1;34m[AETHER]\033[0m Starting safe installation..."

# 1. Mandatory Dependency Verification
echo -e "\n\033[1;33m[1/4] Verifying dependencies...\033[0m"
MISSING_DEPS=()
for dep in sddm sddm-greeter-qt6 hyprlock; do
    if command -v "$dep" >/dev/null 2>&1; then
        echo "  ✓ Found binary: $dep"
    else
        MISSING_DEPS+=("$dep")
    fi
done

QT_MM_DIR="${AETHER_QT_MULTIMEDIA_DIR:-/usr/lib/qt6/qml/QtMultimedia}"
if [ ! -d "${QT_MM_DIR}" ]; then
    MISSING_DEPS+=("qt6-multimedia qt6-multimedia-ffmpeg")
fi

if [ ${#MISSING_DEPS[@]} -gt 0 ]; then
    echo -e "\033[1;31m[ERROR]\033[0m Missing mandatory dependencies: ${MISSING_DEPS[*]}" >&2
    echo "Please install them via: sudo pacman -S ${MISSING_DEPS[*]}" >&2
    exit 1
fi

if ! command -v playerctl >/dev/null 2>&1; then
    echo -e "  \033[1;33m! Note: playerctl not installed. Lockscreen media controls will degrade gracefully.\033[0m"
fi

# 2. Authoritative Baseline Backup Handling
echo -e "\n\033[1;33m[2/4] Verifying pre-installation baseline backup...\033[0m"
BASELINE_DIR=""

if [ -e "${MANIFEST_LOG}" ] || [ -L "${MANIFEST_LOG}" ]; then
    if ! validate_install_manifest "${MANIFEST_LOG}"; then
        echo -e "\033[1;31m[ERROR]\033[0m Existing install manifest is invalid: ${MANIFEST_LOG}" >&2
        echo "  Inspect or recover before reinstalling to protect baseline backups." >&2
        exit 1
    fi
    verify_baseline_authority "${MANIFEST_LOG}"
    BASELINE_DIR="$(get_kv "${MANIFEST_LOG}" "BASELINE_BACKUP_PATH")"
    PREV_STATUS="$(get_kv "${MANIFEST_LOG}" "INSTALL_STATUS")"
    if [ "${PREV_STATUS}" = "in_progress" ]; then
        echo -e "  \033[1;33m! Detected interrupted installation; preserving baseline: ${BASELINE_DIR}\033[0m"
    else
        echo -e "  \033[1;33m! Active installation detected; preserving original baseline: ${BASELINE_DIR}\033[0m"
        # Optional diagnostic snapshot without altering baseline or latest
        "${PROJECT_ROOT}/scripts/backup.sh" --no-latest >/dev/null
    fi
    ln -sfn -- "${BASELINE_DIR}" "${BASELINE_LINK}"
else
    if [ -L "${BASELINE_LINK}" ] || [ -e "${BASELINE_LINK}" ]; then
        echo -e "\033[1;31m[ERROR]\033[0m Baseline pointer (${BASELINE_LINK}) exists without an install manifest." >&2
        echo "  Run ./scripts/restore.sh or inspect backups manually before installing." >&2
        exit 1
    fi
    "${PROJECT_ROOT}/scripts/backup.sh"
    BASELINE_DIR="$(readlink -f -- "${LATEST_LINK}")"
    validate_backup_dir "${BASELINE_DIR}"
    ln -sfn -- "${BASELINE_DIR}" "${BASELINE_LINK}"
fi

BACKUP_MANIFEST="${BASELINE_DIR}/manifest.txt"
validate_backup_dir "${BASELINE_DIR}"

mkdir -p -- "${AETHER_STATE_DIR}"
TMP_MF="$(mktemp "${MANIFEST_LOG}.XXXXXX")"
TMP_FILES+=("${TMP_MF}")
cat <<EOF > "${TMP_MF}"
# AETHER Install Manifest - $(date -Iseconds)
INSTALL_STATUS=in_progress
BASELINE_BACKUP_PATH=${BASELINE_DIR}
BACKUP_PATH=${BASELINE_DIR}
PREEXISTED_THEME=$([ "$(get_kv "${BACKUP_MANIFEST}" "AETHER_THEME_STATE")" != "none" ] && echo true || echo false)
PREEXISTED_SDDM_CONF=$([ "$(get_kv "${BACKUP_MANIFEST}" "SDDM_CONF_STATE")" != "none" ] && echo true || echo false)
PREEXISTED_SDDM_DROPIN=$([ "$(get_kv "${BACKUP_MANIFEST}" "SDDM_DROPIN_STATE")" != "none" ] && echo true || echo false)
INSTALLED_THEME=false
ACTIVATED_SDDM_MAIN=false
ACTIVATED_SDDM_DROPIN=false
DEPLOYED_HYPRLOCK=false
EOF
mv -f -- "${TMP_MF}" "${MANIFEST_LOG}"

record_modified_symlink_targets() {
    local p state ttype rb64 orig_sha resolved cur_sha
    for p in SDDM_CONF SDDM_DROPIN HYPRLOCK_CONF AETHER_HYPR_CONF AETHER_COLORS_CONF AETHER_MEDIA_SCRIPT; do
        state="$(get_kv "${BACKUP_MANIFEST}" "${p}_STATE")"
        ttype="$(get_kv "${BACKUP_MANIFEST}" "${p}_TARGET_TYPE")"
        if [ "$state" = "symlink" ] && [ "$ttype" = "regular" ]; then
            rb64="$(get_kv "${BACKUP_MANIFEST}" "${p}_RESOLVED_B64")"
            orig_sha="$(get_kv "${BACKUP_MANIFEST}" "${p}_TARGET_SHA256")"
            resolved="$(decode_b64 "$rb64")"
            if [ -f "$resolved" ]; then
                cur_sha="$(sha256sum -- "$resolved" 2>/dev/null | awk '{print $1}' || true)"
                if [ "$cur_sha" != "$orig_sha" ]; then
                    set_kv "${MANIFEST_LOG}" "TARGET_MODIFIED_${p}" "true"
                else
                    set_kv "${MANIFEST_LOG}" "TARGET_MODIFIED_${p}" "false"
                fi
            else
                set_kv "${MANIFEST_LOG}" "TARGET_MODIFIED_${p}" "true"
            fi
        fi
    done
}

on_install_error() {
    record_modified_symlink_targets 2>/dev/null || true
    cleanup_temps
    echo -e "\n\033[1;31m[ERROR]\033[0m Installation interrupted. Clean baseline preserved at: ${BASELINE_DIR}" >&2
    echo "  Run ./scripts/restore.sh to recover pre-installation state." >&2
}
trap on_install_error ERR
trap cleanup_temps EXIT

# 3. Clean SDDM Theme Installation & Section-Scoped Precedence Handling
echo -e "\n\033[1;33m[3/4] Installing SDDM theme to ${SDDM_THEME_DIR}...\033[0m"
run_sys rm -rf -- "${SDDM_THEME_DIR}"
run_sys mkdir -p -- "${SDDM_THEME_DIR}"
run_sys cp -a -- "${PROJECT_ROOT}/sddm/." "${SDDM_THEME_DIR}/"
run_sys chmod -R a+rX -- "${SDDM_THEME_DIR}"
set_kv "${MANIFEST_LOG}" "INSTALLED_THEME" "true"
echo "  ✓ Theme files installed cleanly to ${SDDM_THEME_DIR}"

apply_sddm="n"
if ! read -rp "  Apply AETHER as the active SDDM theme now? (y/N): " apply_sddm; then
    apply_sddm="n"
    echo ""
fi

if [[ "${apply_sddm}" =~ ^[Yy]$ ]]; then
    if { [ -f "${SDDM_CONF}" ] || [ -L "${SDDM_CONF}" ]; } && sddm_has_theme_current "${SDDM_CONF}"; then
        echo "  Notice: Updating [Theme] Current= in ${SDDM_CONF} (preserves other sections)."
        TMP_SDDM="$(mktemp)"
        TMP_FILES+=("${TMP_SDDM}")
        sddm_set_theme_current "${SDDM_CONF}" "aether" "${TMP_SDDM}"
        if [ -L "${SDDM_CONF}" ]; then
            run_sys rm -f -- "${SDDM_CONF}"
            run_sys cp -- "${TMP_SDDM}" "${SDDM_CONF}"
            run_sys chmod 0644 -- "${SDDM_CONF}"
        else
            run_sys cp -- "${TMP_SDDM}" "${SDDM_CONF}"
        fi
        set_kv "${MANIFEST_LOG}" "ACTIVATED_SDDM_MAIN" "true"
        echo "  ✓ Updated [Theme] Current=aether in ${SDDM_CONF}"
    else
        TMP_DROPIN="$(mktemp)"
        TMP_FILES+=("${TMP_DROPIN}")
        printf '[Theme]\nCurrent=aether\n' > "${TMP_DROPIN}"
        run_sys mkdir -p -- "${SDDM_CONF_D}"
        if [ -L "${SDDM_DROPIN}" ] || [ -e "${SDDM_DROPIN}" ]; then
            run_sys rm -rf -- "${SDDM_DROPIN}"
        fi
        run_sys cp -- "${TMP_DROPIN}" "${SDDM_DROPIN}"
        run_sys chmod 0644 -- "${SDDM_DROPIN}"
        set_kv "${MANIFEST_LOG}" "ACTIVATED_SDDM_DROPIN" "true"
        echo "  ✓ Applied ${SDDM_DROPIN}"
    fi
fi

# 4. Hyprlock Deployment (Symlink-Safe across all 4 destinations)
echo -e "\n\033[1;33m[4/4] Hyprlock lockscreen setup...\033[0m"
apply_hyprlock="n"
if ! read -rp "  Deploy AETHER as your active Hyprlock configuration? (y/N): " apply_hyprlock; then
    apply_hyprlock="n"
    echo ""
fi

if [[ "${apply_hyprlock}" =~ ^[Yy]$ ]]; then
    mkdir -p -- "${HYPR_SCRIPTS_DIR}"
    rm -f -- "${AETHER_MEDIA_SCRIPT}" "${AETHER_COLORS_CONF}" "${AETHER_HYPR_CONF}"
    cp -- "${PROJECT_ROOT}/hyprlock/scripts/media-status.sh" "${AETHER_MEDIA_SCRIPT}"
    chmod +x -- "${AETHER_MEDIA_SCRIPT}"
    cp -- "${PROJECT_ROOT}/hyprlock/aether-colors.conf" "${AETHER_COLORS_CONF}"
    cp -- "${PROJECT_ROOT}/hyprlock/aether-hyprlock.conf" "${AETHER_HYPR_CONF}"

    if [ -L "${HYPR_CONF}" ] || [ -e "${HYPR_CONF}" ]; then
        rm -rf -- "${HYPR_CONF}"
    fi
    ln -s -- "${AETHER_HYPR_CONF}" "${HYPR_CONF}"
    set_kv "${MANIFEST_LOG}" "DEPLOYED_HYPRLOCK" "true"
    echo "  ✓ Linked ${HYPR_CONF} -> ${AETHER_HYPR_CONF} (Original targets preserved!)"
fi

record_modified_symlink_targets
set_kv "${MANIFEST_LOG}" "INSTALL_STATUS" "complete"
trap - ERR

echo -e "\n\033[1;32m[SUCCESS]\033[0m AETHER installation finished cleanly and safely!"
echo "  To rollback at any time: ./scripts/restore.sh"