#!/usr/bin/env bash
# ==============================================================================
# AETHER — Isolated Lifecycle Regression Test Suite
# Runs strictly inside a temporary sandbox (/tmp) — never touches host files.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
SCRIPTS_DIR="${PROJECT_ROOT}/scripts"

SANDBOX_ROOT="$(mktemp -d "/tmp/aether_lifecycle_test.XXXXXX")"
PASS_COUNT=0
FAIL_COUNT=0

cleanup_all() {
    chmod -R u+rwX "${SANDBOX_ROOT}" 2>/dev/null || true
    rm -rf -- "${SANDBOX_ROOT}"
}
trap cleanup_all EXIT

fail_msg() { echo "  [FAIL] $*" >&2; }

assert_eq() {
    local got="$1" exp="$2" msg="$3"
    if [ "$got" != "$exp" ]; then
        fail_msg "${msg}: got='${got}' expected='${exp}'"
        return 1
    fi
}

assert_file_content() {
    local f="$1" exp="$2" msg="$3"
    if [ ! -f "$f" ] || [ -L "$f" ]; then
        fail_msg "${msg}: expected regular file at ${f}"
        return 1
    fi
    local got
    got="$(cat -- "$f")"
    if [ "$got" != "$exp" ]; then
        fail_msg "${msg}: content mismatch at ${f}"
        return 1
    fi
}

assert_symlink_target() {
    local lpath="$1" exp_target="$2" msg="$3"
    if [ ! -L "$lpath" ]; then
        fail_msg "${msg}: expected symlink at ${lpath}"
        return 1
    fi
    local got
    got="$(readlink -- "$lpath")"
    assert_eq "$got" "$exp_target" "$msg"
}

assert_absent() {
    local p="$1" msg="$2"
    if [ -L "$p" ] || [ -e "$p" ]; then
        fail_msg "${msg}: expected absent at ${p}"
        return 1
    fi
}

setup_case() {
    local name="$1" mode="${2:-std}"
    CASE_DIR="${SANDBOX_ROOT}/${name}"
    if [ "$mode" = "spaces" ]; then
        export HOME="${CASE_DIR}/user home with spaces"
        export AETHER_SYS_ROOT="${CASE_DIR}/sys root with spaces"
    else
        export HOME="${CASE_DIR}/home"
        export AETHER_SYS_ROOT="${CASE_DIR}/sys"
    fi
    export AETHER_TEST_NO_SUDO=1
    export AETHER_QT_MULTIMEDIA_DIR="${CASE_DIR}/qtmm"
    mkdir -p -- "${HOME}" "${AETHER_SYS_ROOT}/etc" "${AETHER_SYS_ROOT}/usr/share/sddm/themes" "${AETHER_QT_MULTIMEDIA_DIR}"
    case "${HOME}:${AETHER_SYS_ROOT}" in
        "${SANDBOX_ROOT}/"*:"${SANDBOX_ROOT}/"*) ;;
        *) echo "[FATAL] Unsafe sandbox path" >&2; exit 2 ;;
    esac
}

run_case() {
    local label="$1" fn="$2"
    if ("$fn"); then
        echo "[PASS] ${label}"
        PASS_COUNT=$((PASS_COUNT + 1))
    else
        echo "[FAIL] ${label}"
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}

# 1. No existing Hyprlock config -> restore removes AETHER-created config
test_01_no_existing_hyprlock() {
    setup_case "t01"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${HOME}/.config/hypr/aether-hyprlock.conf" "hyprlock linked"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_absent "${HOME}/.config/hypr/hyprlock.conf" "hyprlock.conf removed"
    assert_absent "${HOME}/.config/hypr/aether-hyprlock.conf" "aether-hyprlock.conf removed"
    assert_absent "${HOME}/.config/hypr/aether-colors.conf" "aether-colors.conf removed"
    assert_absent "${HOME}/.config/hypr/scripts/aether-media-status.sh" "media script removed"
}

# 2. Existing regular Hyprlock config -> unlinks AETHER symlink & restores exact file
test_02_existing_regular_hyprlock() {
    setup_case "t02"
    mkdir -p -- "${HOME}/.config/hypr"
    printf '# original regular\ngeneral { hide_cursor = true }\n' > "${HOME}/.config/hypr/hyprlock.conf"
    chmod 0640 "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${HOME}/.config/hypr/aether-hyprlock.conf" "linked"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_file_content "${HOME}/.config/hypr/hyprlock.conf" $'# original regular\ngeneral { hide_cursor = true }' "regular file restored"
    assert_eq "$(stat -c '%a' "${HOME}/.config/hypr/hyprlock.conf")" "640" "permissions preserved"
    assert_absent "${HOME}/.config/hypr/aether-hyprlock.conf" "aether-hyprlock.conf not leaked or written through"
}

# 3. Existing Hyprlock symlink -> original symlink and target preserved
test_03_existing_hyprlock_symlink() {
    setup_case "t03"
    mkdir -p -- "${HOME}/.config/hypr" "${CASE_DIR}/dotfiles"
    printf '# dotfiles master\n' > "${CASE_DIR}/dotfiles/hyprlock.conf"
    ln -s -- "${CASE_DIR}/dotfiles/hyprlock.conf" "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    assert_file_content "${CASE_DIR}/dotfiles/hyprlock.conf" "# dotfiles master" "dotfile target untouched by install"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${CASE_DIR}/dotfiles/hyprlock.conf" "symlink target restored"
    assert_file_content "${CASE_DIR}/dotfiles/hyprlock.conf" "# dotfiles master" "dotfile target preserved"
}

# 4. Existing SDDM theme -> original directory restored exactly (no stale merge)
test_04_existing_sddm_theme() {
    setup_case "t04"
    local tdir="${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether"
    mkdir -p -- "${tdir}/sub"
    printf '// old custom main\n' > "${tdir}/Main.qml"
    printf 'secret_legacy\n' > "${tdir}/legacy.txt"
    chmod 0600 "${tdir}/legacy.txt"
    ln -s -- "Main.qml" "${tdir}/sub/link.qml"
    printf 'n\nn\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    assert_absent "${tdir}/legacy.txt" "old files not merged into active AETHER install"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_file_content "${tdir}/Main.qml" "// old custom main" "original Main.qml restored"
    assert_file_content "${tdir}/legacy.txt" "secret_legacy" "legacy file restored"
    assert_eq "$(stat -c '%a' "${tdir}/legacy.txt")" "600" "legacy mode preserved"
    assert_symlink_target "${tdir}/sub/link.qml" "Main.qml" "internal symlink restored"
    assert_absent "${tdir}/metadata.desktop" "AETHER metadata removed"
}

# 5. No existing SDDM theme -> AETHER theme removed during restoration
test_05_no_existing_sddm_theme() {
    setup_case "t05"
    printf 'n\nn\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    [ -f "${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether/Main.qml" ]
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_absent "${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether" "AETHER theme dir removed"
}

# 6. Existing SDDM main config -> section-scoped edit + exact restore
test_06_existing_sddm_main_conf() {
    setup_case "t06"
    cat <<'EOF' > "${AETHER_SYS_ROOT}/etc/sddm.conf"
# Current=comment_keep
[Autologin]
Current=keep_other_section
User=omii

[Theme]
Current=genshin-sddm-theme
CursorTheme=breeze
EOF
    cp -- "${AETHER_SYS_ROOT}/etc/sddm.conf" "${CASE_DIR}/orig_sddm.conf"
    printf 'y\nn\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    grep -q '^Current=keep_other_section$' "${AETHER_SYS_ROOT}/etc/sddm.conf"
    grep -q '^# Current=comment_keep$' "${AETHER_SYS_ROOT}/etc/sddm.conf"
    grep -q '^Current=aether$' "${AETHER_SYS_ROOT}/etc/sddm.conf"
    assert_absent "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf" "drop-in not created when main overridden"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    cmp -s "${CASE_DIR}/orig_sddm.conf" "${AETHER_SYS_ROOT}/etc/sddm.conf"
}

# 7. Existing AETHER drop-in filename -> original drop-in restored
test_07_existing_aether_dropin() {
    setup_case "t07"
    mkdir -p -- "${AETHER_SYS_ROOT}/etc/sddm.conf.d"
    printf '[Theme]\nCurrent=maya\n' > "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf"
    printf '[General]\nNumlock=on\n' > "${AETHER_SYS_ROOT}/etc/sddm.conf.d/00-keep.conf"
    printf 'y\nn\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf" $'[Theme]\nCurrent=aether' "dropin active"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf" $'[Theme]\nCurrent=maya' "pre-existing dropin restored"
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf.d/00-keep.conf" $'[General]\nNumlock=on' "sibling dropin untouched"
}

# 8. No existing AETHER drop-in (+ sddm.conf without [Theme] Current=) -> drop-in removed
test_08_no_existing_dropin() {
    setup_case "t08"
    printf '[Autologin]\nCurrent=unrelated\n' > "${AETHER_SYS_ROOT}/etc/sddm.conf"
    cp -- "${AETHER_SYS_ROOT}/etc/sddm.conf" "${CASE_DIR}/orig_sddm.conf"
    printf 'y\nn\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    cmp -s "${CASE_DIR}/orig_sddm.conf" "${AETHER_SYS_ROOT}/etc/sddm.conf"
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf" $'[Theme]\nCurrent=aether' "dropin created"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_absent "${AETHER_SYS_ROOT}/etc/sddm.conf.d" "AETHER-created dropin & empty dir removed"
}

# 9. Existing color config -> aether-colors.conf restored & hyprlock-colors.conf untouched
test_09_existing_color_config() {
    setup_case "t09"
    mkdir -p -- "${HOME}/.config/hypr"
    printf '# user custom aether colors\n' > "${HOME}/.config/hypr/aether-colors.conf"
    printf '# unrelated 43pr colors\n' > "${HOME}/.config/hypr/hyprlock-colors.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    printf '# externally updated 43pr colors\n' > "${HOME}/.config/hypr/hyprlock-colors.conf"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_file_content "${HOME}/.config/hypr/aether-colors.conf" "# user custom aether colors" "aether-colors.conf restored"
    assert_file_content "${HOME}/.config/hypr/hyprlock-colors.conf" "# externally updated 43pr colors" "hyprlock-colors.conf untouched"
}

# 10. Interrupted installation + partial install recovery -> original state intact
test_10_interrupted_install() {
    setup_case "t10"
    local tdir="${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether"
    mkdir -p -- "${tdir}" "${HOME}/.config/hypr" "${CASE_DIR}/dots"
    printf 'original theme\n' > "${tdir}/marker.txt"
    printf 'dots\n' > "${CASE_DIR}/dots/h.conf"
    ln -s -- "${CASE_DIR}/dots/h.conf" "${HOME}/.config/hypr/hyprlock.conf"

    "${SCRIPTS_DIR}/backup.sh" >/dev/null
    local bpath
    bpath="$(readlink -f -- "${HOME}/.config/aether/backups/latest")"
    mkdir -p -- "${HOME}/.config/aether"
    cat <<EOF > "${HOME}/.config/aether/install_manifest.txt"
INSTALL_STATUS=in_progress
BACKUP_PATH=${bpath}
EOF
    # Simulate partial overwrite before interruption
    rm -rf -- "${tdir}" && mkdir -p -- "${tdir}" && printf 'partial aether\n' > "${tdir}/Main.qml"

    # Retry install after interruption -> must preserve original clean baseline
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    printf 'y\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    assert_file_content "${tdir}/marker.txt" "original theme" "original theme recovered across interrupted retry"
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${CASE_DIR}/dots/h.conf" "original hyprlock symlink recovered"
}

# 11. Uninstall without restoration -> zero broken references or accidental deletion
test_11_uninstall_without_restore() {
    setup_case "t11"
    mkdir -p -- "${AETHER_SYS_ROOT}/etc/sddm.conf.d"
    printf '[Theme]\nCurrent=maya\n' > "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    printf 'n\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null

    # hyprlock.conf still points to aether-hyprlock.conf -> helper files MUST remain intact
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${HOME}/.config/hypr/aether-hyprlock.conf" "symlink intact"
    [ -f "${HOME}/.config/hypr/aether-hyprlock.conf" ]
    [ -f "${HOME}/.config/hypr/aether-colors.conf" ]
    [ -x "${HOME}/.config/hypr/scripts/aether-media-status.sh" ]
    # Pre-existing drop-in MUST remain intact
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf" $'[Theme]\nCurrent=maya' "pre-existing dropin kept"

    # Once user removes hyprlock symlink manually and declines restore again -> safe cleanup
    rm -f -- "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    assert_absent "${HOME}/.config/hypr/aether-hyprlock.conf" "unreferenced helper cleaned"
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf" $'[Theme]\nCurrent=maya' "pre-existing dropin still preserved"
}

# 12. Repeated uninstall -> safe & idempotent
test_12_repeated_uninstall() {
    setup_case "t12"
    printf 'y\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    printf 'n\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    printf 'n\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    [ -f "${HOME}/.config/hypr/aether-hyprlock.conf" ]
    printf 'y\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    "${SCRIPTS_DIR}/uninstall.sh" </dev/null >/dev/null
    "${SCRIPTS_DIR}/uninstall.sh" </dev/null >/dev/null
    assert_absent "${HOME}/.config/hypr/hyprlock.conf" "clean after repeated uninstall"
}

# 13. Paths containing spaces (HOME, sysroot, symlink targets, theme files)
test_13_paths_with_spaces() {
    setup_case "t13" "spaces"
    mkdir -p -- "${HOME}/.config/hypr" "${CASE_DIR}/my dots dir" "${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether"
    printf 'space dotfile\n' > "${CASE_DIR}/my dots dir/hyprlock v2.conf"
    printf 'space theme file\n' > "${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether/my file.txt"
    ln -s -- "${CASE_DIR}/my dots dir/hyprlock v2.conf" "${HOME}/.config/hypr/hyprlock.conf"
    printf 'y\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${CASE_DIR}/my dots dir/hyprlock v2.conf" "space symlink restored"
    assert_file_content "${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether/my file.txt" "space theme file" "space theme file restored"
}

# 14. Symlink edge cases (dangling symlink, relative symlink, symlinked sddm.conf)
test_14_symlink_edge_cases() {
    setup_case "t14"
    mkdir -p -- "${HOME}/.config/hypr"
    ln -s -- "/nonexistent/dangling target.conf" "${HOME}/.config/hypr/hyprlock.conf"
    ln -s -- "./local-colors.conf" "${HOME}/.config/hypr/aether-colors.conf"
    printf '[Theme]\nCurrent=old\n' > "${AETHER_SYS_ROOT}/etc/real-sddm.conf"
    ln -s -- "./real-sddm.conf" "${AETHER_SYS_ROOT}/etc/sddm.conf"

    printf 'y\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    assert_file_content "${AETHER_SYS_ROOT}/etc/real-sddm.conf" $'[Theme]\nCurrent=old' "real-sddm.conf not mutated via symlink"

    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "/nonexistent/dangling target.conf" "dangling symlink restored"
    assert_symlink_target "${HOME}/.config/hypr/aether-colors.conf" "./local-colors.conf" "relative symlink restored"
    assert_symlink_target "${AETHER_SYS_ROOT}/etc/sddm.conf" "./real-sddm.conf" "sddm.conf symlink restored"
}

# 15. Missing backup directories -> fails safely without destroying active configs
test_15_missing_backup_dirs() {
    setup_case "t15"
    if "${SCRIPTS_DIR}/restore.sh" "${CASE_DIR}/missing_backup" >/dev/null 2>&1; then
        fail_msg "restore.sh unexpectedly succeeded on missing backup"
        return 1
    fi
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    rm -rf -- "${HOME}/.config/aether/backups/"*
    if printf 'y\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null 2>&1; then
        fail_msg "uninstall.sh accept-restore unexpectedly succeeded without backup"
        return 1
    fi
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${HOME}/.config/hypr/aether-hyprlock.conf" "active hyprlock kept"
    [ -f "${HOME}/.config/hypr/aether-hyprlock.conf" ]
}

# 16. Invalid / incomplete manifests -> rejected before modifying files
test_16_invalid_manifests() {
    setup_case "t16"
    mkdir -p -- "${HOME}/.config/hypr" "${HOME}/.config/aether"
    printf 'sentinel\n' > "${HOME}/.config/hypr/aether-hyprlock.conf"
    printf 'GARBAGE_MANIFEST=1\n' > "${HOME}/.config/aether/install_manifest.txt"
    if "${SCRIPTS_DIR}/uninstall.sh" </dev/null >/dev/null 2>&1; then
        fail_msg "uninstall.sh accepted garbage manifest"
        return 1
    fi
    assert_file_content "${HOME}/.config/hypr/aether-hyprlock.conf" "sentinel" "files untouched on bad install manifest"

    # Now test incomplete backup manifest
    rm -f -- "${HOME}/.config/aether/install_manifest.txt"
    rm -f -- "${HOME}/.config/hypr/aether-hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    local bdir
    bdir="$(readlink -f -- "${HOME}/.config/aether/backups/latest")"
    sed -i '/^BACKUP_COMPLETE=/d' "${bdir}/manifest.txt"
    if "${SCRIPTS_DIR}/restore.sh" "${bdir}" >/dev/null 2>&1; then
        fail_msg "restore.sh accepted incomplete backup manifest"
        return 1
    fi
    [ -f "${HOME}/.config/hypr/aether-hyprlock.conf" ]
}

# 17. Permission failures -> backup aborts cleanly before install mutates files
test_17_permission_failures() {
    if [ "${EUID}" -eq 0 ]; then
        echo "  [INFO] Skipping chmod 000 permission test under UID 0"
        return 0
    fi
    setup_case "t17"
    printf '[Theme]\nCurrent=orig\n' > "${AETHER_SYS_ROOT}/etc/sddm.conf"
    chmod 000 "${AETHER_SYS_ROOT}/etc/sddm.conf"
    if printf 'y\nn\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null 2>&1; then
        chmod 644 "${AETHER_SYS_ROOT}/etc/sddm.conf"
        fail_msg "install.sh should fail when backup hits unreadable sddm.conf"
        return 1
    fi
    chmod 644 "${AETHER_SYS_ROOT}/etc/sddm.conf"
    assert_absent "${HOME}/.config/aether/backups/latest" "no dirty latest symlink created on backup failure"
    assert_absent "${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether" "install halted before copying theme"
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf" $'[Theme]\nCurrent=orig' "original sddm.conf untouched"
}

run_case "01. No existing Hyprlock config" test_01_no_existing_hyprlock
run_case "02. Existing regular Hyprlock config" test_02_existing_regular_hyprlock
run_case "03. Existing Hyprlock symlink" test_03_existing_hyprlock_symlink
run_case "04. Existing SDDM theme directory preserved" test_04_existing_sddm_theme
run_case "05. No existing SDDM theme removed" test_05_no_existing_sddm_theme
run_case "06. Existing SDDM main config scoped & restored" test_06_existing_sddm_main_conf
run_case "07. Existing AETHER drop-in restored" test_07_existing_aether_dropin
run_case "08. No existing AETHER drop-in removed" test_08_no_existing_dropin
run_case "09. Existing color config restored (hyprlock-colors safe)" test_09_existing_color_config
run_case "10. Interrupted/partial install recovery" test_10_interrupted_install
run_case "11. Uninstall without restoration (no broken refs)" test_11_uninstall_without_restore
run_case "12. Repeated uninstall safety" test_12_repeated_uninstall
run_case "13. Paths containing spaces" test_13_paths_with_spaces
run_case "14. Symlink edge cases (dangling, relative, sddm.conf)" test_14_symlink_edge_cases
run_case "15. Missing backup directories" test_15_missing_backup_dirs
run_case "16. Invalid & incomplete manifests" test_16_invalid_manifests
run_case "17. Permission failure aborts cleanly" test_17_permission_failures

echo ""
echo "Summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed."
[ "${FAIL_COUNT}" -eq 0 ]