#!/usr/bin/env bash
# ==============================================================================
# AETHER — Production-Hardened Safe Installer
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${SCRIPT_DIR}/lib.sh"
aether_init_paths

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

# 2. Mandatory Pre-Installation Atomic Backup (Preserve baseline on interrupted retry)
echo -e "\n\033[1;33m[2/4] Running pre-installation backup...\033[0m"
BACKUP_DIR=""
if validate_install_manifest "${MANIFEST_LOG}" && [ "$(get_kv "${MANIFEST_LOG}" "INSTALL_STATUS")" = "in_progress" ]; then
    PREV_BACKUP="$(get_kv "${MANIFEST_LOG}" "BACKUP_PATH")"
    if validate_backup_dir "${PREV_BACKUP}" >/dev/null 2>&1; then
        echo -e "  \033[1;33m! Detected interrupted installation; preserving clean baseline backup: ${PREV_BACKUP}\033[0m"
        BACKUP_DIR="${PREV_BACKUP}"
        ln -sfn -- "${BACKUP_DIR}" "${BACKUP_ROOT}/latest"
    fi
fi

if [ -z "${BACKUP_DIR}" ]; then
    "${PROJECT_ROOT}/scripts/backup.sh"
    BACKUP_DIR="$(readlink -f -- "${BACKUP_ROOT}/latest")"
fi

BACKUP_MANIFEST="${BACKUP_DIR}/manifest.txt"
validate_backup_dir "${BACKUP_DIR}"

mkdir -p -- "${AETHER_STATE_DIR}"
cat <<EOF > "${MANIFEST_LOG}"
# AETHER Install Manifest - $(date -Iseconds)
INSTALL_STATUS=in_progress
BACKUP_PATH=${BACKUP_DIR}
PREEXISTED_THEME=$([ "$(get_kv "${BACKUP_MANIFEST}" "AETHER_THEME_STATE")" != "none" ] && echo true || echo false)
PREEXISTED_SDDM_CONF=$([ "$(get_kv "${BACKUP_MANIFEST}" "SDDM_CONF_STATE")" != "none" ] && echo true || echo false)
PREEXISTED_SDDM_DROPIN=$([ "$(get_kv "${BACKUP_MANIFEST}" "SDDM_DROPIN_STATE")" != "none" ] && echo true || echo false)
INSTALLED_THEME=false
ACTIVATED_SDDM_MAIN=false
ACTIVATED_SDDM_DROPIN=false
DEPLOYED_HYPRLOCK=false
EOF

on_install_error() {
    echo -e "\n\033[1;31m[ERROR]\033[0m Installation interrupted. Clean backup preserved at: ${BACKUP_DIR}" >&2
    echo "  Run ./scripts/restore.sh to recover pre-installation state." >&2
}
trap on_install_error ERR

# 3. Clean SDDM Theme Installation & Section-Scoped Precedence Handling
echo -e "\n\033[1;33m[3/4] Installing SDDM theme to ${SDDM_THEME_DIR}...\033[0m"
run_sys rm -rf -- "${SDDM_THEME_DIR}"
run_sys mkdir -p -- "${SDDM_THEME_DIR}"
run_sys cp -a -- "${PROJECT_ROOT}/sddm/." "${SDDM_THEME_DIR}/"
run_sys chmod -R a+rX -- "${SDDM_THEME_DIR}"
set_kv "${MANIFEST_LOG}" "INSTALLED_THEME" "true"
echo "  ✓ Theme files installed cleanly to ${SDDM_THEME_DIR}"

read -rp "  Apply AETHER as the active SDDM theme now? (y/N): " apply_sddm
if [[ "${apply_sddm}" =~ ^[Yy]$ ]]; then
    if { [ -f "${SDDM_CONF}" ] || [ -L "${SDDM_CONF}" ]; } && sddm_has_theme_current "${SDDM_CONF}"; then
        echo "  Notice: Updating [Theme] Current= in ${SDDM_CONF} (preserves other sections)."
        TMP_SDDM="$(mktemp)"
        sddm_set_theme_current "${SDDM_CONF}" "aether" "${TMP_SDDM}"
        if [ -L "${SDDM_CONF}" ]; then
            run_sys rm -f -- "${SDDM_CONF}"
            run_sys cp -- "${TMP_SDDM}" "${SDDM_CONF}"
            run_sys chmod 0644 -- "${SDDM_CONF}"
        else
            run_sys cp -- "${TMP_SDDM}" "${SDDM_CONF}"
        fi
        rm -f -- "${TMP_SDDM}"
        set_kv "${MANIFEST_LOG}" "ACTIVATED_SDDM_MAIN" "true"
        echo "  ✓ Updated [Theme] Current=aether in ${SDDM_CONF}"
    else
        TMP_DROPIN="$(mktemp)"
        printf '[Theme]\nCurrent=aether\n' > "${TMP_DROPIN}"
        run_sys mkdir -p -- "${SDDM_CONF_D}"
        if [ -L "${SDDM_DROPIN}" ] || [ -e "${SDDM_DROPIN}" ]; then
            run_sys rm -rf -- "${SDDM_DROPIN}"
        fi
        run_sys cp -- "${TMP_DROPIN}" "${SDDM_DROPIN}"
        run_sys chmod 0644 -- "${SDDM_DROPIN}"
        rm -f -- "${TMP_DROPIN}"
        set_kv "${MANIFEST_LOG}" "ACTIVATED_SDDM_DROPIN" "true"
        echo "  ✓ Applied ${SDDM_DROPIN}"
    fi
fi

# 4. Hyprlock Deployment (Symlink-Safe across all 4 destinations)
echo -e "\n\033[1;33m[4/4] Hyprlock lockscreen setup...\033[0m"
read -rp "  Deploy AETHER as your active Hyprlock configuration? (y/N): " apply_hyprlock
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

set_kv "${MANIFEST_LOG}" "INSTALL_STATUS" "complete"
trap - ERR

echo -e "\n\033[1;32m[SUCCESS]\033[0m AETHER installation finished cleanly and safely!"
echo "  To rollback at any time: ./scripts/restore.sh"