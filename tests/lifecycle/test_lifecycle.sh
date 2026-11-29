#!/usr/bin/env bash
# ==============================================================================
# AETHER — Isolated Lifecycle & Reliability Regression Suite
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
    unset AETHER_TEST_SUDO_SHIM AETHER_TEST_FAIL_RENAME_DEST AETHER_RESTORE_EXTERNAL_TARGETS \
          AETHER_STATE_DIR BACKUP_ROOT BASELINE_LINK LATEST_LINK MANIFEST_LOG \
          SDDM_CONF SDDM_CONF_D SDDM_DROPIN SDDM_THEME_DIR \
          HYPR_DIR HYPR_SCRIPTS_DIR HYPR_CONF AETHER_HYPR_CONF AETHER_COLORS_CONF AETHER_MEDIA_SCRIPT || true
    export AETHER_QT_MULTIMEDIA_DIR="${CASE_DIR}/qtmm"
    mkdir -p -- "${HOME}" "${AETHER_SYS_ROOT}/etc" "${AETHER_SYS_ROOT}/usr/share/sddm/themes" "${AETHER_QT_MULTIMEDIA_DIR}"
    case "${HOME}:${AETHER_SYS_ROOT}" in
        "${SANDBOX_ROOT}/"*:"${SANDBOX_ROOT}/"*) ;;
        *) echo "[FATAL] Unsafe sandbox path" >&2; exit 2 ;;
    esac
}

run_case() {
    local label="$1" fn="$2" rc=0
    set +e
    ( set -euo pipefail; "$fn" )
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then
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
    assert_absent "${HOME}/.config/hypr/aether-hyprlock.conf" "aether-hyprlock.conf removed"
}

# 3. Existing Hyprlock symlink -> original symlink and target preserved
test_03_existing_hyprlock_symlink() {
    setup_case "t03"
    mkdir -p -- "${HOME}/.config/hypr" "${CASE_DIR}/dotfiles"
    printf '# dotfiles master\n' > "${CASE_DIR}/dotfiles/hyprlock.conf"
    ln -s -- "${CASE_DIR}/dotfiles/hyprlock.conf" "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    printf '# user edited dotfiles later\n' > "${CASE_DIR}/dotfiles/hyprlock.conf"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${CASE_DIR}/dotfiles/hyprlock.conf" "symlink target restored"
    assert_file_content "${CASE_DIR}/dotfiles/hyprlock.conf" "# user edited dotfiles later" "external dotfiles edits preserved"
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

# 10. Interrupted installation + partial install recovery -> original baseline recovered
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
    ln -sfn -- "${bpath}" "${HOME}/.config/aether/backups/baseline"
    mkdir -p -- "${HOME}/.config/aether"
    cat <<EOF > "${HOME}/.config/aether/install_manifest.txt"
INSTALL_STATUS=in_progress
BASELINE_BACKUP_PATH=${bpath}
BACKUP_PATH=${bpath}
EOF
    rm -rf -- "${tdir}" && mkdir -p -- "${tdir}" && printf 'partial aether\n' > "${tdir}/Main.qml"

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

    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${HOME}/.config/hypr/aether-hyprlock.conf" "symlink intact"
    [ -f "${HOME}/.config/hypr/aether-hyprlock.conf" ]
    [ -f "${HOME}/.config/hypr/aether-colors.conf" ]
    [ -x "${HOME}/.config/hypr/scripts/aether-media-status.sh" ]
    assert_file_content "${AETHER_SYS_ROOT}/etc/sddm.conf.d/10-theme-aether.conf" $'[Theme]\nCurrent=maya' "pre-existing dropin kept"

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

# 13. Paths containing spaces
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

# 16. Invalid & incomplete manifests + target checksum tamper detection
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

    rm -f -- "${HOME}/.config/aether/install_manifest.txt"
    rm -f -- "${HOME}/.config/hypr/aether-hyprlock.conf"
    ln -s -- "${CASE_DIR}/target.conf" "${HOME}/.config/hypr/hyprlock.conf"
    printf 'orig_target\n' > "${CASE_DIR}/target.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    local bdir
    bdir="$(readlink -f -- "${HOME}/.config/aether/backups/baseline")"
    # Tamper target payload checksum
    printf 'corrupted_payload\n' > "${bdir}/HYPRLOCK_CONF.target_file"
    if "${SCRIPTS_DIR}/restore.sh" "${bdir}" >/dev/null 2>&1; then
        fail_msg "restore.sh accepted corrupted target payload checksum"
        return 1
    fi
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

# 18. Symlink target ownership: user-owned in ~/.config/hypr preserved; AETHER-owned restored
test_18_symlink_ownership() {
    setup_case "t18"
    mkdir -p -- "${HOME}/.config/hypr"
    printf 'user custom file\n' > "${HOME}/.config/hypr/my-custom.conf"
    ln -s -- "my-custom.conf" "${HOME}/.config/hypr/hyprlock.conf"

    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    local bdir bmf
    bdir="$(readlink -f -- "${HOME}/.config/aether/backups/baseline")"
    bmf="${bdir}/manifest.txt"
    source "${SCRIPTS_DIR}/lib.sh"
    aether_init_paths
    assert_eq "$(get_kv "${bmf}" "HYPRLOCK_CONF_TARGET_OWNERSHIP")" "user_external" "user file inside ~/.config/hypr not inferred AETHER-owned"

    # Simulate user modifying their own file while AETHER is installed
    printf 'user edited custom\n' > "${HOME}/.config/hypr/my-custom.conf"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "my-custom.conf" "relative link restored"
    assert_file_content "${HOME}/.config/hypr/my-custom.conf" "user edited custom" "user-owned local file preserved"

    # AETHER-owned symlink target + explicit --restore-external-targets opt-in check
    setup_case "t18b"
    mkdir -p -- "${HOME}/.config/hypr" "${CASE_DIR}/original"
    printf 'preexisting aether target\n' > "${HOME}/.config/hypr/aether-hyprlock.conf"
    ln -s -- "${HOME}/.config/hypr/aether-hyprlock.conf" "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_file_content "${HOME}/.config/hypr/aether-hyprlock.conf" "preexisting aether target" "AETHER-owned symlink target restored"
}

# 19. Mandatory relative/absolute/external target restoration opt-in (--restore-external-targets)
test_19_external_target_opt_in() {
    setup_case "t19"
    source "${SCRIPTS_DIR}/lib.sh"
    aether_init_paths
    local orig="${CASE_DIR}/original" bdir="${CASE_DIR}/backup" ext="${CASE_DIR}/external"
    mkdir -p -- "${orig}" "${bdir}" "${ext}"
    local mf="${bdir}/manifest.txt"

    printf 'ORIG_REL\n' > "${orig}/target.conf"
    chmod 0640 "${orig}/target.conf"
    ln -s -- "target.conf" "${orig}/link_rel.conf"

    printf 'ORIG_ABS\n' > "${orig}/abs_target.conf"
    ln -s -- "${orig}/abs_target.conf" "${orig}/link_abs.conf"

    printf 'ORIG_EXT\n' > "${ext}/ext_target.conf"
    ln -s -- "${ext}/ext_target.conf" "${orig}/link_ext.conf"

    # Initialize manifest with all 8 standard keys + ENTRY_* keys
    "${SCRIPTS_DIR}/backup.sh" >/dev/null
    cp -a -- "$(readlink -f -- "${LATEST_LINK}")/." "${bdir}/"
    snapshot_entry "REL" "${orig}/link_rel.conf" "${bdir}" "${mf}" 0
    snapshot_entry "ABS" "${orig}/link_abs.conf" "${bdir}" "${mf}" 0
    snapshot_entry "EXT" "${orig}/link_ext.conf" "${bdir}" "${mf}" 0

    printf 'MODIFIED_REL\n' > "${orig}/target.conf"
    printf 'MODIFIED_ABS\n' > "${orig}/abs_target.conf"
    printf 'MODIFIED_EXT\n' > "${ext}/ext_target.conf"
    ln -sfn -- "/bad" "${orig}/link_rel.conf"
    ln -sfn -- "/bad" "${orig}/link_abs.conf"
    ln -sfn -- "/bad" "${orig}/link_ext.conf"

    # Default restore_entry preserves user targets
    AETHER_RESTORE_EXTERNAL_TARGETS=0 restore_entry "REL" "${orig}/link_rel.conf" "${bdir}" "${mf}" 0
    assert_symlink_target "${orig}/link_rel.conf" "target.conf" "raw rel link restored"
    assert_file_content "${orig}/target.conf" "MODIFIED_REL" "default preserves user rel target"

    # Explicit opt-in restores all external targets & modes
    AETHER_RESTORE_EXTERNAL_TARGETS=1 restore_entry "REL" "${orig}/link_rel.conf" "${bdir}" "${mf}" 0
    AETHER_RESTORE_EXTERNAL_TARGETS=1 restore_entry "ABS" "${orig}/link_abs.conf" "${bdir}" "${mf}" 0
    AETHER_RESTORE_EXTERNAL_TARGETS=1 restore_entry "EXT" "${orig}/link_ext.conf" "${bdir}" "${mf}" 0
    assert_symlink_target "${orig}/link_rel.conf" "target.conf" "raw rel link intact"
    assert_symlink_target "${orig}/link_abs.conf" "${orig}/abs_target.conf" "raw abs link intact"
    assert_symlink_target "${orig}/link_ext.conf" "${ext}/ext_target.conf" "raw ext link intact"
    assert_file_content "${orig}/target.conf" "ORIG_REL" "opt-in restores rel target"
    assert_eq "$(stat -c '%a' "${orig}/target.conf")" "640" "opt-in preserves target mode"
    assert_file_content "${orig}/abs_target.conf" "ORIG_ABS" "opt-in restores abs target"
    assert_file_content "${ext}/ext_target.conf" "ORIG_EXT" "opt-in restores external target"
}

# 20. Repeated installation + baseline restoration + mismatch guard
test_20_reinstall_and_baseline_authority() {
    setup_case "t20"
    mkdir -p -- "${HOME}/.config/hypr" "${CASE_DIR}/dots"
    printf '[Theme]\nCurrent=genshin-sddm-theme\n' > "${AETHER_SYS_ROOT}/etc/sddm.conf"
    printf '# dots\n' > "${CASE_DIR}/dots/hyprlock.conf"
    ln -s -- "${CASE_DIR}/dots/hyprlock.conf" "${HOME}/.config/hypr/hyprlock.conf"
    source "${SCRIPTS_DIR}/lib.sh"
    aether_init_paths

    printf 'y\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    local b1
    b1="$(get_kv "${MANIFEST_LOG}" "BASELINE_BACKUP_PATH")"

    # 2nd installation + manual backup shifting 'latest'
    printf 'y\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    assert_eq "$(get_kv "${MANIFEST_LOG}" "BASELINE_BACKUP_PATH")" "${b1}" "baseline preserved on reinstall"
    "${SCRIPTS_DIR}/backup.sh" >/dev/null

    # Simulate baseline symlink mismatch -> must stop safely!
    ln -sfn -- "${CASE_DIR}/wrong_target" "${BASELINE_LINK}"
    if "${SCRIPTS_DIR}/restore.sh" >/dev/null 2>&1; then
        fail_msg "restore.sh did not abort on baseline pointer mismatch"
        return 1
    fi
    if printf 'y\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null 2>&1; then
        fail_msg "uninstall.sh did not abort on baseline pointer mismatch"
        return 1
    fi

    # Fix pointer back to b1 -> full restoration succeeds & clears baseline link/manifest
    ln -sfn -- "${b1}" "${BASELINE_LINK}"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_eq "$(sddm_get_theme_current "${AETHER_SYS_ROOT}/etc/sddm.conf")" "genshin-sddm-theme" "sddm baseline restored"
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${CASE_DIR}/dots/hyprlock.conf" "hyprlock baseline restored"
    assert_absent "${BASELINE_LINK}" "baseline pointer cleaned after full restore"
    assert_absent "${MANIFEST_LOG}" "manifest cleaned after full restore"
}

# 21. Declined uninstall with overwritten pre-existing file preserves manifest & recovers later
test_21_declined_uninstall_preexisting_manifest() {
    setup_case "t21"
    mkdir -p -- "${HOME}/.config/hypr"
    printf 'user_orig_colors\n' > "${HOME}/.config/hypr/aether-colors.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    rm -f -- "${HOME}/.config/hypr/hyprlock.conf"

    printf 'n\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    [ -f "${HOME}/.config/aether/install_manifest.txt" ] || { fail_msg "manifest deleted while overwritten pre-existing file kept"; return 1; }
    [ -L "${HOME}/.config/aether/backups/baseline" ] || { fail_msg "baseline pointer deleted prematurely"; return 1; }

    printf 'y\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    assert_file_content "${HOME}/.config/hypr/aether-colors.conf" "user_orig_colors" "later uninstall recovered original file"
    assert_absent "${HOME}/.config/aether/install_manifest.txt" "manifest cleared after final restore"
}

# 22. Installer EOF at both prompts
test_22_installer_eof() {
    setup_case "t22a"
    "${SCRIPTS_DIR}/install.sh" </dev/null >/dev/null
    source "${SCRIPTS_DIR}/lib.sh" && aether_init_paths
    assert_eq "$(get_kv "${MANIFEST_LOG}" "INSTALL_STATUS")" "complete" "EOF on prompt 1 completes safely"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null

    setup_case "t22b"
    printf 'n\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    source "${SCRIPTS_DIR}/lib.sh" && aether_init_paths
    assert_eq "$(get_kv "${MANIFEST_LOG}" "INSTALL_STATUS")" "complete" "EOF on prompt 2 completes safely"
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
}

# 23. Quoted SDDM INI values
test_23_quoted_sddm_ini() {
    setup_case "t23"
    source "${SCRIPTS_DIR}/lib.sh"
    aether_init_paths
    cat <<'EOF' > "${AETHER_SYS_ROOT}/etc/sddm.conf"
[Autologin]
Current="keep_quoted"

[Theme]
Current="genshin-sddm-theme"
EOF
    assert_eq "$(sddm_get_theme_current "${AETHER_SYS_ROOT}/etc/sddm.conf")" "genshin-sddm-theme" "double quotes stripped"
    printf '[Theme]\nCurrent='\''aether'\'' # inline comment\n' > "${CASE_DIR}/single.conf"
    assert_eq "$(sddm_get_theme_current "${CASE_DIR}/single.conf")" "aether" "single quotes stripped"

    printf 'y\nn\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    printf '[Theme]\nCurrent="aether"\n' > "${AETHER_SYS_ROOT}/etc/sddm.conf"
    printf 'n\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    [ -d "${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether" ] || { fail_msg "theme removed despite quoted Current=\"aether\""; return 1; }
    "${SCRIPTS_DIR}/restore.sh" >/dev/null
    grep -q '^Current="genshin-sddm-theme"$' "${AETHER_SYS_ROOT}/etc/sddm.conf"
}

# 24. Crash-safe swap rollback, interrupted swap recovery, and unknown temp safety
test_24_crash_safe_swaps() {
    setup_case "t24"
    source "${SCRIPTS_DIR}/lib.sh"
    aether_init_paths
    local orig="${CASE_DIR}/orig" bdir="${CASE_DIR}/bak" mf="${CASE_DIR}/bak/manifest.txt"
    mkdir -p -- "${orig}" "${bdir}"
    printf 'OLD_CONTENT\n' > "${orig}/item.conf"
    snapshot_entry "ITEM" "${orig}/item.conf" "${bdir}" "${mf}" 0

    # Case A: Fail rename step -> must roll back active dest intact
    printf 'ACTIVE_CONTENT\n' > "${orig}/item.conf"
    export AETHER_TEST_FAIL_RENAME_DEST="${orig}/item.conf"
    if restore_entry "ITEM" "${orig}/item.conf" "${bdir}" "${mf}" 0 2>/dev/null; then
        fail_msg "expected simulated swap rename failure"
        return 1
    fi
    unset AETHER_TEST_FAIL_RENAME_DEST
    assert_file_content "${orig}/item.conf" "ACTIVE_CONTENT" "failed swap rolled back active dest"
    assert_absent "${orig}/item.conf.aether_tx" "journal cleaned after rollback"

    # Case B: Simulated crash during TX_PHASE=swapping (dest moved to .aether_bak, dest absent)
    mv -- "${orig}/item.conf" "${orig}/item.conf.aether_bak"
    printf 'staged_garbage\n' > "${orig}/item.conf.aether_stage"
    cat <<EOF > "${orig}/item.conf.aether_tx"
AETHER_TX=1
TX_PHASE=swapping
STAGE_PATH=${orig}/item.conf.aether_stage
BAK_PATH=${orig}/item.conf.aether_bak
EOF
    restore_entry "ITEM" "${orig}/item.conf" "${bdir}" "${mf}" 0
    assert_file_content "${orig}/item.conf" "OLD_CONTENT" "crashed swap recovered and restored"

    # Case C: Unknown temporary file without .aether_tx -> refuse to touch
    printf 'DO_NOT_DELETE\n' > "${orig}/item.conf.aether_bak"
    if restore_entry "ITEM" "${orig}/item.conf" "${bdir}" "${mf}" 0 2>/dev/null; then
        fail_msg "restore_entry deleted unknown temp path without journal"
        return 1
    fi
    assert_file_content "${orig}/item.conf.aether_bak" "DO_NOT_DELETE" "unknown temp file preserved"
}

# 25. Nested unreadable directories: source never chmod-ed + privileged shim routing verified
test_25_nested_root_simulation() {
    if [ "${EUID}" -eq 0 ]; then
        return 0
    fi
    setup_case "t25"
    local tdir="${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether"
    mkdir -p -- "${tdir}/nested_secret"
    printf '// root file\n' > "${tdir}/nested_secret/secret.qml"
    chmod 000 "${tdir}/nested_secret"

    # Unprivileged backup without shim must fail cleanly without altering source perms
    if "${SCRIPTS_DIR}/backup.sh" >/dev/null 2>&1; then
        chmod 755 "${tdir}/nested_secret"
        fail_msg "unprivileged backup should fail on nested 000 dir"
        return 1
    fi
    assert_eq "$(stat -c '%a' "${tdir}/nested_secret")" "0" "source nested dir permissions never modified"
    assert_eq "$(find "${HOME}/.config/aether/backups" -name '*.staging' | wc -l)" "0" "staging cleaned on nested failure"

    # With isolated privilege shim: verify needs_priv_read triggers run_sys (without chmod on source!)
    cat <<EOF > "${CASE_DIR}/sudo_shim.sh"
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "${CASE_DIR}/shim_calls.log"
exit 42
EOF
    chmod +x "${CASE_DIR}/sudo_shim.sh"
    export AETHER_TEST_SUDO_SHIM="${CASE_DIR}/sudo_shim.sh"
    if "${SCRIPTS_DIR}/backup.sh" >/dev/null 2>&1; then
        fail_msg "expected shim exit 42"
        return 1
    fi
    chmod 755 "${tdir}/nested_secret"
    grep -q "cp -a -- ${tdir}" "${CASE_DIR}/shim_calls.log"
    ! grep -q "chmod" "${CASE_DIR}/shim_calls.log"
}

# 26. Missing manifest with validated backup -> requires positive confirmation
test_26_missing_manifest_confirmation() {
    setup_case "t26"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    rm -f -- "${HOME}/.config/aether/install_manifest.txt"

    # Declined -> exit non-zero, zero files changed
    if printf 'n\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null 2>&1; then
        fail_msg "missing-manifest decline should abort safely"
        return 1
    fi
    assert_symlink_target "${HOME}/.config/hypr/hyprlock.conf" "${HOME}/.config/hypr/aether-hyprlock.conf" "not auto-restored on decline"

    # Explicitly confirmed ('y') -> restores validated backup cleanly
    printf 'y\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    assert_absent "${HOME}/.config/hypr/hyprlock.conf" "restored only after explicit confirmation"
    assert_absent "${HOME}/.config/aether/backups/baseline" "baseline link cleared"
}

# 27. L5: Restore/uninstall never delete baseline or manifest on empty AUTH_REAL / fallback
test_27_restore_auth_real_guards() {
    # Subcase A: Corrupted manifest + explicit restore of non-baseline retains manifest & baseline
    setup_case "t27a"
    mkdir -p -- "${HOME}/.config/hypr"
    printf 'orig\n' > "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    "${SCRIPTS_DIR}/backup.sh" >/dev/null
    local latest_snap
    latest_snap="$(readlink -f -- "${HOME}/.config/aether/backups/latest")"
    sed -i 's/^INSTALL_STATUS=.*/INSTALL_STATUS=corrupted/' "${HOME}/.config/aether/install_manifest.txt"
    "${SCRIPTS_DIR}/restore.sh" "${latest_snap}" >/dev/null
    [ -f "${HOME}/.config/aether/install_manifest.txt" ] || { fail_msg "corrupt manifest deleted on non-baseline restore"; return 1; }
    [ -L "${HOME}/.config/aether/backups/baseline" ] || { fail_msg "baseline deleted on corrupt manifest + explicit restore"; return 1; }

    # Subcase B: Valid manifest with unresolvable BASELINE_BACKUP_PATH parent + explicit restore
    setup_case "t27b"
    mkdir -p -- "${HOME}/.config/hypr"
    printf 'orig\n' > "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    "${SCRIPTS_DIR}/backup.sh" >/dev/null
    latest_snap="$(readlink -f -- "${HOME}/.config/aether/backups/latest")"
    sed -i "s|^BASELINE_BACKUP_PATH=.*|BASELINE_BACKUP_PATH=${CASE_DIR}/missing_parent/base|" "${HOME}/.config/aether/install_manifest.txt"
    "${SCRIPTS_DIR}/restore.sh" "${latest_snap}" >/dev/null
    [ -f "${HOME}/.config/aether/install_manifest.txt" ] || { fail_msg "manifest deleted when baseline parent unreachable"; return 1; }
    [ -L "${HOME}/.config/aether/backups/baseline" ] || { fail_msg "baseline deleted when baseline parent unreachable"; return 1; }

    # Subcase C: Missing manifest + unavailable baseline falls back to latest (restore.sh & uninstall.sh)
    setup_case "t27c"
    mkdir -p -- "${HOME}/.config/hypr"
    printf 'orig\n' > "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    "${SCRIPTS_DIR}/backup.sh" >/dev/null
    ln -sfn -- "${CASE_DIR}/offline/base" "${HOME}/.config/aether/backups/baseline"
    rm -f -- "${HOME}/.config/aether/install_manifest.txt"
    printf 'y\n' | "${SCRIPTS_DIR}/restore.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/aether/backups/baseline" "${CASE_DIR}/offline/base" "restore fallback kept baseline pointer"
    printf 'y\n' | "${SCRIPTS_DIR}/uninstall.sh" >/dev/null
    assert_symlink_target "${HOME}/.config/aether/backups/baseline" "${CASE_DIR}/offline/base" "uninstall fallback kept baseline pointer"

    # Subcase D: Missing manifest + explicit non-baseline restore keeps existing valid baseline link
    setup_case "t27d"
    mkdir -p -- "${HOME}/.config/hypr"
    printf 'orig\n' > "${HOME}/.config/hypr/hyprlock.conf"
    printf 'n\ny\n' | "${SCRIPTS_DIR}/install.sh" >/dev/null
    "${SCRIPTS_DIR}/backup.sh" >/dev/null
    local orig_base
    orig_base="$(readlink -f -- "${HOME}/.config/aether/backups/baseline")"
    latest_snap="$(readlink -f -- "${HOME}/.config/aether/backups/latest")"
    rm -f -- "${HOME}/.config/aether/install_manifest.txt"
    "${SCRIPTS_DIR}/restore.sh" "${latest_snap}" >/dev/null
    assert_eq "$(readlink -f -- "${HOME}/.config/aether/backups/baseline")" "${orig_base}" "explicit non-baseline restore kept baseline pointer"

    # Restoring the actual baseline clears baseline pointer cleanly
    "${SCRIPTS_DIR}/restore.sh" "${orig_base}" >/dev/null
    assert_absent "${HOME}/.config/aether/backups/baseline" "restoring baseline clears baseline link"
}

# 28. M-2 & M-3: sddm_set_theme_current aliasing guard & array-based privileged reads
test_28_sddm_ini_safety_and_priv() {
    setup_case "t28"
    source "${SCRIPTS_DIR}/lib.sh"
    local cfg="${CASE_DIR}/sddm with spaces.conf"
    local link_alias="${CASE_DIR}/alias.conf"
    printf '[Theme]\nCurrent=breeze\n' > "${cfg}"
    ln -s -- "${cfg}" "${link_alias}"

    if sddm_set_theme_current "${cfg}" "aether" "${cfg}" 2>/dev/null; then
        fail_msg "sddm_set_theme_current accepted out == cfg"
        return 1
    fi
    if sddm_set_theme_current "${cfg}" "aether" "${link_alias}" 2>/dev/null; then
        fail_msg "sddm_set_theme_current accepted symlink alias"
        return 1
    fi
    assert_file_content "${cfg}" $'[Theme]\nCurrent=breeze' "rejected self-overwrite left cfg byte-identical"

    local out="${CASE_DIR}/staged.conf"
    (
        IFS=":"
        assert_eq "$(sddm_get_theme_current "${cfg}")" "breeze" "array read preserves spaces under custom IFS"
        sddm_set_theme_current "${cfg}" "aether" "${out}"
    )
    assert_file_content "${out}" $'[Theme]\nCurrent=aether' "staged write succeeded under custom IFS"

    # Unreadable 000 file routed via run_sys cat array under custom IFS
    if [ "${EUID}" -ne 0 ]; then
        local priv_cfg="${CASE_DIR}/priv_sddm.conf"
        local priv_out="${CASE_DIR}/priv_out.conf"
        printf '[Theme]\nCurrent="priv_breeze"\n' > "${priv_cfg}"
        cat <<EOF > "${CASE_DIR}/cat_shim.sh"
#!/usr/bin/env bash
if [ "\$1" = "cat" ]; then
    printf '[Theme]\nCurrent="priv_breeze"\n'
    exit 0
fi
exit 1
EOF
        chmod +x "${CASE_DIR}/cat_shim.sh"
        chmod 000 "${priv_cfg}"
        export AETHER_TEST_SUDO_SHIM="${CASE_DIR}/cat_shim.sh"
        (
            IFS=":"
            assert_eq "$(sddm_get_theme_current "${priv_cfg}")" "priv_breeze" "privileged sddm_get_theme_current array works under custom IFS"
            sddm_set_theme_current "${priv_cfg}" "aether" "${priv_out}"
        )
        chmod 644 "${priv_cfg}"
        assert_file_content "${priv_out}" $'[Theme]\nCurrent=aether' "privileged sddm_set_theme_current works"
    fi
}

# 29. L7: _tx_write_journal cleans up temp files on write/copy failures
test_29_journal_temp_cleanup() {
    if [ "${EUID}" -eq 0 ]; then
        return 0
    fi
    setup_case "t29"
    source "${SCRIPTS_DIR}/lib.sh"
    local iso_tmp="${CASE_DIR}/iso_tmp" ro_dir="${CASE_DIR}/ro_dir"
    mkdir -p -- "${iso_tmp}" "${ro_dir}"
    chmod 555 "${ro_dir}"
    (
        export TMPDIR="${iso_tmp}"
        if _tx_write_journal "${ro_dir}/item.aether_tx" 0 "staging" "a" "b" 2>/dev/null; then
            exit 2
        fi
    )
    local rc=$?
    chmod 755 "${ro_dir}"
    assert_eq "${rc}" "0" "_tx_write_journal failure handled cleanly"
    assert_eq "$(find "${iso_tmp}" -mindepth 1 | wc -l)" "0" "no orphaned temp files leaked on journal error"
}

# 30. L3 & L4: media-status shebang + UTF-8 marquee handling across C/POSIX/UTF-8 locales
test_30_media_status_utf8_marquee() {
    setup_case "t30"
    local media_script="${PROJECT_ROOT}/hyprlock/scripts/media-status.sh"
    assert_eq "$(head -n 1 "${media_script}")" "#!/usr/bin/env bash" "media-status.sh uses env bash shebang"

    # Graceful exit when playerctl is absent
    local empty_bin="${CASE_DIR}/no_playerctl_bin" out
    mkdir -p -- "${empty_bin}"
    ln -s -- "$(command -v bash)" "${empty_bin}/bash"
    ln -s -- "$(command -v date)" "${empty_bin}/date"
    out="$(PATH="${empty_bin}" "${media_script}")"
    assert_eq "${out}" "" "media-status exits cleanly without output when playerctl absent"

    # Verify UTF-8 marquee slicing across locales and scripts (Japanese, Arabic, Emoji, Accented)
    source "${media_script}"
    local samples=(
        $'君の名は・夢灯籠|RADWIMPS 音楽テスト文字列タイトルサンプル'
        $'موسيقى هادئة في سماء الليل|فنان عربي معروف جداً للتجربة'
        $'Midnight Voyage 🌙✨🎶🚀|Astral Synthwave Soundtrack Mix'
        $'Café Lumière — Chansons d’été|Élodie & Chloé Sérénade'
    )
    local loc entry title artist epoch rendered
    for loc in C POSIX C.UTF-8 en_US.UTF-8; do
        LC_ALL="$loc" locale >/dev/null 2>&1 || continue
        for entry in "${samples[@]}"; do
            title="${entry%%|*}"
            artist="${entry#*|}"
            for epoch in 0 1 2 5 11 19 27 43; do
                rendered="$(LC_ALL="$loc" bash -c 'source "$1"; _aether_format_marquee "$2" "$3" "$4"' _ "${media_script}" "${title}" "${artist}" "${epoch}")"
                [ -n "${rendered}" ] || { fail_msg "empty marquee output (loc=${loc}, title=${title})"; return 1; }
                printf '%s' "${rendered}" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || {
                    fail_msg "invalid UTF-8 output for loc=${loc} epoch=${epoch}: ${title}"
                    return 1
                }
            done
        done
    done

    # Mock playerctl end-to-end under LC_ALL=C
    local mock_bin="${CASE_DIR}/mock_bin"
    mkdir -p -- "${mock_bin}"
    cat <<'EOF' > "${mock_bin}/playerctl"
#!/usr/bin/env bash
case "$*" in
    "-l") echo "mockplayer" ;;
    *" status") echo "Playing" ;;
    *"{{ title }}"*) echo "君の名は・夢灯籠 🌙" ;;
    *"{{ artist }}"*) echo "موسيقى — Café" ;;
esac
EOF
    chmod +x "${mock_bin}/playerctl"
    rendered="$(LC_ALL=C PATH="${mock_bin}:${PATH}" "${media_script}")"
    printf '%s' "${rendered}" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || {
        fail_msg "end-to-end mock playerctl produced invalid UTF-8"
        return 1
    }
    assert_eq "$(LC_ALL=C PATH="${mock_bin}:${PATH}" "${media_script}" icon-play)" "Ⅱ" "icon-play reflects Playing state"
}

run_case "01. No existing Hyprlock config" test_01_no_existing_hyprlock
run_case "02. Existing regular Hyprlock config" test_02_existing_regular_hyprlock
run_case "03. Existing Hyprlock symlink (external preserved)" test_03_existing_hyprlock_symlink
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
run_case "16. Invalid, incomplete, & checksum-tampered manifests" test_16_invalid_manifests
run_case "17. Permission failure aborts cleanly" test_17_permission_failures
run_case "18. Symlink target ownership (user local preserved vs AETHER owned)" test_18_symlink_ownership
run_case "19. Mandatory target restoration opt-in (--restore-external-targets)" test_19_external_target_opt_in
run_case "20. Repeated install, baseline preservation, & mismatch guard" test_20_reinstall_and_baseline_authority
run_case "21. Declined uninstall retains manifest for overwritten files" test_21_declined_uninstall_preexisting_manifest
run_case "22. Installer EOF safe handling at both prompts" test_22_installer_eof
run_case "23. Quoted SDDM INI values normalized & protected" test_23_quoted_sddm_ini
run_case "24. Crash-safe swap rollback, recovery, & unknown temp protection" test_24_crash_safe_swaps
run_case "25. Nested unreadable dirs preserve perms & route privileged read" test_25_nested_root_simulation
run_case "26. Missing manifest requires explicit confirmation" test_26_missing_manifest_confirmation
run_case "27. Empty AUTH_REAL / missing-manifest fallback guards (L5)" test_27_restore_auth_real_guards
run_case "28. SDDM INI aliasing guard & array privileged reads (M-2/M-3)" test_28_sddm_ini_safety_and_priv
run_case "29. Journal write failure cleans temp file (L7)" test_29_journal_temp_cleanup
run_case "30. Media status shebang & UTF-8 marquee across locales (L3/L4)" test_30_media_status_utf8_marquee

echo ""
echo "Summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed."
[ "${FAIL_COUNT}" -eq 0 ]