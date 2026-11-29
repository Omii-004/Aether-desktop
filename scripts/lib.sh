#!/usr/bin/env bash
# ==============================================================================
# AETHER — Shared Lifecycle Helpers (Backup, Install, Restore, Uninstall)
# ==============================================================================

aether_init_paths() {
    AETHER_SYS_ROOT="${AETHER_SYS_ROOT:-}"
    AETHER_SYS_ROOT="${AETHER_SYS_ROOT%/}"

    SDDM_CONF="${AETHER_SYS_ROOT}/etc/sddm.conf"
    SDDM_CONF_D="${AETHER_SYS_ROOT}/etc/sddm.conf.d"
    SDDM_DROPIN="${SDDM_CONF_D}/10-theme-aether.conf"
    SDDM_THEME_DIR="${AETHER_SYS_ROOT}/usr/share/sddm/themes/aether"

    HYPR_DIR="${HOME}/.config/hypr"
    HYPR_SCRIPTS_DIR="${HYPR_DIR}/scripts"
    HYPR_CONF="${HYPR_DIR}/hyprlock.conf"
    AETHER_HYPR_CONF="${HYPR_DIR}/aether-hyprlock.conf"
    AETHER_COLORS_CONF="${HYPR_DIR}/aether-colors.conf"
    AETHER_MEDIA_SCRIPT="${HYPR_SCRIPTS_DIR}/aether-media-status.sh"

    AETHER_STATE_DIR="${HOME}/.config/aether"
    BACKUP_ROOT="${AETHER_STATE_DIR}/backups"
    BASELINE_LINK="${BACKUP_ROOT}/baseline"
    LATEST_LINK="${BACKUP_ROOT}/latest"
    MANIFEST_LOG="${AETHER_STATE_DIR}/install_manifest.txt"
}

run_sys() {
    if [ "${EUID}" -eq 0 ]; then
        "$@"
    elif [ -n "${AETHER_SYS_ROOT:-}" ] && [ -n "${AETHER_TEST_SUDO_SHIM:-}" ]; then
        "${AETHER_TEST_SUDO_SHIM}" "$@"
    elif [ -n "${AETHER_SYS_ROOT:-}" ] && [ "${AETHER_TEST_NO_SUDO:-0}" = "1" ]; then
        "$@"
    else
        sudo "$@"
    fi
}

_priv_exec() {
    local use_sys="$1"
    shift
    if [ "$use_sys" = "1" ]; then
        run_sys "$@"
    else
        "$@"
    fi
}

get_kv() {
    local file="$1" key="$2"
    [ -f "$file" ] || { printf ''; return 0; }
    awk -v k="$key" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$file"
}

set_kv() {
    local file="$1" key="$2" val="$3" tmp
    mkdir -p -- "$(dirname -- "$file")"
    tmp="$(mktemp "${file}.XXXXXX")"
    if [ -f "$file" ]; then
        awk -v k="$key" 'index($0, k "=") != 1 { print }' "$file" > "$tmp"
    fi
    printf '%s=%s\n' "$key" "$val" >> "$tmp"
    mv -f -- "$tmp" "$file"
}

encode_b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
decode_b64() { printf '%s' "$1" | base64 -d; }
canon_path() { readlink -m -- "$1"; }

is_aether_owned_target() {
    local resolved p theme_canon
    resolved="$(canon_path "$1")"
    for p in "${SDDM_CONF}" "${SDDM_DROPIN}" "${AETHER_HYPR_CONF}" "${AETHER_COLORS_CONF}" "${AETHER_MEDIA_SCRIPT}"; do
        if [ "$resolved" = "$(canon_path "$p")" ]; then
            return 0
        fi
    done
    theme_canon="$(canon_path "${SDDM_THEME_DIR}")"
    case "$resolved" in
        "${theme_canon}" | "${theme_canon}/"*)
            return 0
            ;;
    esac
    return 1
}

needs_priv_read() {
    local target="$1" unpriv
    [ -r "$target" ] || return 0
    if [ -d "$target" ] && [ ! -L "$target" ]; then
        [ -x "$target" ] || return 0
        if ! unpriv="$(find "$target" \( ! -readable -o \( -type d ! -executable \) \) -print -quit 2>/dev/null)" || [ -n "$unpriv" ]; then
            return 0
        fi
    fi
    return 1
}

check_path_inspectable() {
    local target="$1" use_sys="${2:-0}" cur
    cur="$(dirname -- "$target")"
    while [ "$cur" != "/" ] && [ "$cur" != "." ]; do
        if [ -e "$cur" ]; then
            if [ ! -r "$cur" ] || [ ! -x "$cur" ]; then
                if [ "$use_sys" = "1" ] && { [ "${EUID}" -eq 0 ] || [ -n "${AETHER_TEST_SUDO_SHIM:-}" ] || [ "${AETHER_TEST_NO_SUDO:-0}" != "1" ]; }; then
                    _priv_exec "$use_sys" test -r "$cur" -a -x "$cur" && return 0
                fi
                echo "[ERROR] Permission denied inspecting directory: ${cur}" >&2
                return 1
            fi
            return 0
        fi
        cur="$(dirname -- "$cur")"
    done
    return 0
}

# Snapshot any entry (file, dir, valid/dangling symlink, or absent) without chmod on source
snapshot_entry() {
    local prefix="$1" src="$2" bdir="$3" mf="$4" use_sys="${5:-0}"
    local use_priv=0
    check_path_inspectable "$src" "$use_sys" || return 1

    if [ "$use_sys" = "1" ] && { [ "${EUID}" -ne 0 ] && { [ "${AETHER_TEST_NO_SUDO:-0}" != "1" ] || [ -n "${AETHER_TEST_SUDO_SHIM:-}" ]; }; }; then
        use_priv=1
    fi

    if [ -L "$src" ]; then
        local raw_target target_type="dangling" ownership="user_external"
        raw_target="$(readlink -- "$src")" || return 1
        set_kv "$mf" "${prefix}_STATE" "symlink" || return 1
        set_kv "$mf" "${prefix}_TARGET_B64" "$(encode_b64 "$raw_target")" || return 1
        if [ "$use_priv" = "1" ] && [ ! -r "$src" ]; then
            run_sys cp -P -- "$src" "${bdir}/${prefix}.symlink" || return 1
        else
            cp -P -- "$src" "${bdir}/${prefix}.symlink" || return 1
        fi

        if [ -e "$src" ]; then
            if [ -d "$src" ]; then
                local resolved_dir
                target_type="dir"
                resolved_dir="$(readlink -f -- "$src")" || return 1
                set_kv "$mf" "${prefix}_RESOLVED_B64" "$(encode_b64 "$resolved_dir")" || return 1
                if is_aether_owned_target "$resolved_dir"; then ownership="aether_owned"; fi
            elif [ -f "$src" ]; then
                local resolved sha
                target_type="regular"
                resolved="$(readlink -f -- "$src")" || return 1
                set_kv "$mf" "${prefix}_RESOLVED_B64" "$(encode_b64 "$resolved")" || return 1
                if is_aether_owned_target "$resolved"; then ownership="aether_owned"; fi
                if [ "$use_priv" = "1" ] && needs_priv_read "$resolved"; then
                    run_sys cp -a -- "$resolved" "${bdir}/${prefix}.target_file" || return 1
                    sha="$(run_sys sha256sum -- "${bdir}/${prefix}.target_file" | awk '{print $1}')" || return 1
                else
                    cp -a -- "$resolved" "${bdir}/${prefix}.target_file" || return 1
                    sha="$(sha256sum -- "${bdir}/${prefix}.target_file" | awk '{print $1}')" || return 1
                fi
                set_kv "$mf" "${prefix}_TARGET_SHA256" "$sha" || return 1
            fi
        fi
        set_kv "$mf" "${prefix}_TARGET_TYPE" "$target_type" || return 1
        set_kv "$mf" "${prefix}_TARGET_OWNERSHIP" "$ownership" || return 1
    elif [ -d "$src" ]; then
        set_kv "$mf" "${prefix}_STATE" "dir" || return 1
        if [ "$use_priv" = "1" ] && needs_priv_read "$src"; then
            run_sys cp -a -- "$src" "${bdir}/${prefix}.dir" || return 1
        else
            cp -a -- "$src" "${bdir}/${prefix}.dir" || return 1
        fi
    elif [ -e "$src" ]; then
        set_kv "$mf" "${prefix}_STATE" "file" || return 1
        if [ "$use_priv" = "1" ] && needs_priv_read "$src"; then
            run_sys cp -a -- "$src" "${bdir}/${prefix}.file" || return 1
        else
            cp -a -- "$src" "${bdir}/${prefix}.file" || return 1
        fi
    else
        set_kv "$mf" "${prefix}_STATE" "none" || return 1
    fi
}

_tx_write_journal() {
    local tx_file="$1" use_sys="$2" phase="$3" stage_path="$4" bak_path="$5" tmp
    tmp="$(mktemp)" || return 1
    if ! cat <<EOF > "$tmp"; then
AETHER_TX=1
TX_PHASE=${phase}
STAGE_PATH=${stage_path}
BAK_PATH=${bak_path}
EOF
        rm -f -- "$tmp" 2>/dev/null || true
        return 1
    fi
    if ! _priv_exec "$use_sys" cp -- "$tmp" "$tx_file"; then
        rm -f -- "$tmp" 2>/dev/null || true
        return 1
    fi
    rm -f -- "$tmp"
}

# Detect incomplete previous AETHER transactions without touching unknown temp paths
_tx_check_or_recover() {
    local dest="$1" use_sys="$2"
    local tx_file="${dest}.aether_tx"
    local stage_path="${dest}.aether_stage"
    local bak_path="${dest}.aether_bak"

    if [ -e "$tx_file" ] || [ -L "$tx_file" ]; then
        if [ ! -f "$tx_file" ] || [ "$(get_kv "$tx_file" "AETHER_TX")" != "1" ]; then
            echo "[ERROR] Invalid AETHER transaction journal at ${tx_file}; inspect manually." >&2
            return 1
        fi
        local phase
        phase="$(get_kv "$tx_file" "TX_PHASE")"
        case "$phase" in
            staging)
                if [ -L "$dest" ] || [ -e "$dest" ]; then
                    echo "  ! Cleaning abandoned staging artifact for ${dest}"
                    _priv_exec "$use_sys" rm -rf -- "$stage_path" "$tx_file"
                else
                    echo "[ERROR] Ambiguous staging state for ${dest}; inspect ${tx_file}" >&2
                    return 1
                fi
                ;;
            swapping)
                if [ ! -L "$dest" ] && [ ! -e "$dest" ] && { [ -L "$bak_path" ] || [ -e "$bak_path" ]; }; then
                    echo "  ! Recovering interrupted swap for ${dest} from ${bak_path}"
                    _priv_exec "$use_sys" mv -f -- "$bak_path" "$dest"
                    _priv_exec "$use_sys" rm -rf -- "$stage_path" "$tx_file"
                else
                    echo "[ERROR] Incomplete swap detected for ${dest}; inspect ${bak_path} and ${stage_path}" >&2
                    return 1
                fi
                ;;
            committed)
                if { [ -L "$dest" ] || [ -e "$dest" ]; } && [ ! -L "$stage_path" ] && [ ! -e "$stage_path" ]; then
                    echo "  ! Finishing interrupted transaction cleanup for ${dest}"
                    _priv_exec "$use_sys" rm -rf -- "$bak_path" "$tx_file"
                else
                    echo "[ERROR] Ambiguous committed transaction for ${dest}; inspect ${tx_file}" >&2
                    return 1
                fi
                ;;
            *)
                echo "[ERROR] Unknown TX_PHASE '${phase}' in ${tx_file}" >&2
                return 1
                ;;
        esac
    elif [ -L "$stage_path" ] || [ -e "$stage_path" ] || [ -L "$bak_path" ] || [ -e "$bak_path" ]; then
        echo "[ERROR] Unexpected temporary path alongside ${dest} without ${tx_file}; refusing automatic deletion." >&2
        return 1
    fi
    return 0
}

# Crash-safe staged two-phase replacement with automatic rollback on rename failure
_tx_staged_swap() {
    local kind="$1" src_or_target="$2" dest="$3" use_sys="$4"
    local parent_dir tx_file stage_path bak_path
    parent_dir="$(dirname -- "$dest")"
    tx_file="${dest}.aether_tx"
    stage_path="${dest}.aether_stage"
    bak_path="${dest}.aether_bak"

    _priv_exec "$use_sys" mkdir -p -- "$parent_dir" || return 1
    _tx_check_or_recover "$dest" "$use_sys" || return 1

    _tx_write_journal "$tx_file" "$use_sys" "staging" "$stage_path" "$bak_path" || return 1
    if [ "$kind" = "symlink" ]; then
        if ! _priv_exec "$use_sys" ln -sfn -- "$src_or_target" "$stage_path"; then
            _priv_exec "$use_sys" rm -rf -- "$stage_path" "$tx_file" || true
            return 1
        fi
    else
        if ! _priv_exec "$use_sys" cp -a -- "$src_or_target" "$stage_path"; then
            _priv_exec "$use_sys" rm -rf -- "$stage_path" "$tx_file" || true
            return 1
        fi
    fi

    if ! _tx_write_journal "$tx_file" "$use_sys" "swapping" "$stage_path" "$bak_path"; then
        _priv_exec "$use_sys" rm -rf -- "$stage_path" "$tx_file" || true
        return 1
    fi
    if [ -L "$dest" ] || [ -e "$dest" ]; then
        if ! _priv_exec "$use_sys" mv -f -- "$dest" "$bak_path"; then
            _priv_exec "$use_sys" rm -rf -- "$stage_path" "$tx_file" || true
            return 1
        fi
    fi

    local swap_ok=1
    if [ -n "${AETHER_SYS_ROOT:-}" ] && [ -n "${AETHER_TEST_FAIL_RENAME_DEST:-}" ] && [ "$dest" = "${AETHER_TEST_FAIL_RENAME_DEST}" ]; then
        swap_ok=0
    elif ! _priv_exec "$use_sys" mv -f -- "$stage_path" "$dest"; then
        swap_ok=0
    fi

    if [ "$swap_ok" -eq 0 ]; then
        echo "[ERROR] Swap rename failed for ${dest}; rolling back preserved original." >&2
        if [ -L "$bak_path" ] || [ -e "$bak_path" ]; then
            _priv_exec "$use_sys" mv -f -- "$bak_path" "$dest" || true
        fi
        _priv_exec "$use_sys" rm -rf -- "$stage_path" "$tx_file" || true
        return 1
    fi

    _tx_write_journal "$tx_file" "$use_sys" "committed" "$stage_path" "$bak_path" || return 1
    _priv_exec "$use_sys" rm -rf -- "$bak_path" "$tx_file" || return 1
}

restore_entry() {
    local prefix="$1" dest="$2" bdir="$3" mf="$4" use_sys="${5:-0}" install_mf="${6:-}"
    local state
    state="$(get_kv "$mf" "${prefix}_STATE")"

    case "$state" in
        symlink)
            local raw_target_b64 raw_target target_type ownership resolved_b64 resolved target_src modified_flag=""
            raw_target_b64="$(get_kv "$mf" "${prefix}_TARGET_B64")"
            [ -n "$raw_target_b64" ] || { echo "[ERROR] Missing symlink target metadata for ${prefix}" >&2; return 1; }
            raw_target="$(decode_b64 "$raw_target_b64")" || return 1
            target_type="$(get_kv "$mf" "${prefix}_TARGET_TYPE")"
            ownership="$(get_kv "$mf" "${prefix}_TARGET_OWNERSHIP")"
            resolved_b64="$(get_kv "$mf" "${prefix}_RESOLVED_B64")"
            target_src="${bdir}/${prefix}.target_file"

            if [ -n "$install_mf" ] && [ -f "$install_mf" ]; then
                modified_flag="$(get_kv "$install_mf" "TARGET_MODIFIED_${prefix}")"
            fi

            if [ "$target_type" = "regular" ] && [ -n "$resolved_b64" ]; then
                resolved="$(decode_b64 "$resolved_b64")" || return 1
                if [ "$ownership" = "aether_owned" ] || [ "$modified_flag" = "true" ] || [ "${AETHER_RESTORE_EXTERNAL_TARGETS:-0}" = "1" ]; then
                    [ -f "$target_src" ] || [ "$use_sys" = "1" ] || { echo "[ERROR] Missing symlink target payload: ${target_src}" >&2; return 1; }
                    _tx_staged_swap "file" "$target_src" "$resolved" "$use_sys" || return 1
                else
                    echo "  [INFO] Preserving user-owned symlink target (${ownership}): ${resolved}"
                fi
            fi

            _tx_staged_swap "symlink" "$raw_target" "$dest" "$use_sys" || return 1
            ;;
        file)
            local src="${bdir}/${prefix}.file"
            if [ ! -f "$src" ]; then
                [ "$use_sys" = "1" ] && run_sys test -f "$src" || { echo "[ERROR] Missing backup file payload: ${src}" >&2; return 1; }
            fi
            _tx_staged_swap "file" "$src" "$dest" "$use_sys" || return 1
            ;;
        dir)
            local src="${bdir}/${prefix}.dir"
            if [ ! -d "$src" ]; then
                [ "$use_sys" = "1" ] && run_sys test -d "$src" || { echo "[ERROR] Missing backup directory payload: ${src}" >&2; return 1; }
            fi
            _tx_staged_swap "dir" "$src" "$dest" "$use_sys" || return 1
            ;;
        none)
            _tx_check_or_recover "$dest" "$use_sys" || return 1
            if [ -L "$dest" ] || [ -e "$dest" ]; then
                _priv_exec "$use_sys" rm -rf -- "$dest" || return 1
            fi
            ;;
        *)
            echo "[ERROR] Invalid state '${state}' for ${prefix} in backup manifest" >&2
            return 1
            ;;
    esac
}

validate_backup_dir() {
    local bdir="$1" mf state p b64 ttype town tfile tsha got_sha
    [ -d "$bdir" ] || { echo "[ERROR] Backup directory not found: ${bdir}" >&2; return 1; }
    mf="${bdir}/manifest.txt"
    [ -f "$mf" ] && [ -r "$mf" ] || { echo "[ERROR] Backup manifest missing or unreadable: ${mf}" >&2; return 1; }
    [ "$(get_kv "$mf" "BACKUP_COMPLETE")" = "true" ] || { echo "[ERROR] Incomplete backup manifest: ${mf}" >&2; return 1; }

    for p in SDDM_CONF SDDM_CONF_D SDDM_DROPIN AETHER_THEME HYPRLOCK_CONF AETHER_HYPR_CONF AETHER_COLORS_CONF AETHER_MEDIA_SCRIPT; do
        state="$(get_kv "$mf" "${p}_STATE")"
        case "$state" in
            file)
                if [ ! -r "${bdir}/${p}.file" ]; then
                    run_sys test -f "${bdir}/${p}.file" -a -r "${bdir}/${p}.file" || { echo "[ERROR] Missing or unreadable payload ${p}.file" >&2; return 1; }
                fi
                ;;
            dir)
                if [ ! -d "${bdir}/${p}.dir" ]; then
                    run_sys test -d "${bdir}/${p}.dir" || { echo "[ERROR] Missing payload ${p}.dir" >&2; return 1; }
                fi
                ;;
            symlink)
                b64="$(get_kv "$mf" "${p}_TARGET_B64")"
                [ -n "$b64" ] && decode_b64 "$b64" >/dev/null 2>&1 || { echo "[ERROR] Invalid symlink metadata for ${p}" >&2; return 1; }
                ttype="$(get_kv "$mf" "${p}_TARGET_TYPE")"
                town="$(get_kv "$mf" "${p}_TARGET_OWNERSHIP")"
                [ -n "$ttype" ] && [ -n "$town" ] || { echo "[ERROR] Missing ownership metadata for symlink ${p}" >&2; return 1; }
                if [ "$ttype" = "regular" ]; then
                    tfile="${bdir}/${p}.target_file"
                    tsha="$(get_kv "$mf" "${p}_TARGET_SHA256")"
                    if [ -r "$tfile" ]; then
                        got_sha="$(sha256sum -- "$tfile" | awk '{print $1}')"
                    else
                        run_sys test -f "$tfile" -a -r "$tfile" || { echo "[ERROR] Missing symlink target payload ${p}.target_file" >&2; return 1; }
                        got_sha="$(run_sys sha256sum -- "$tfile" | awk '{print $1}')"
                    fi
                    [ -n "$tsha" ] && [ "$got_sha" = "$tsha" ] || { echo "[ERROR] Checksum mismatch for ${p}.target_file" >&2; return 1; }
                fi
                ;;
            none) ;;
            *) echo "[ERROR] Missing or invalid ${p}_STATE in manifest: '${state}'" >&2; return 1 ;;
        esac
    done
    return 0
}

validate_install_manifest() {
    local mf="$1" status base
    [ -f "$mf" ] && [ -r "$mf" ] || return 1
    status="$(get_kv "$mf" "INSTALL_STATUS")"
    base="$(get_kv "$mf" "BASELINE_BACKUP_PATH")"
    { [ "$status" = "in_progress" ] || [ "$status" = "complete" ]; } && [ -n "$base" ]
}

verify_baseline_authority() {
    local mf="$1" auth_base auth_real ptr_real
    auth_base="$(get_kv "$mf" "BASELINE_BACKUP_PATH")"
    [ -n "$auth_base" ] || { echo "[ERROR] Missing BASELINE_BACKUP_PATH in ${mf}" >&2; return 1; }
    auth_real="$(readlink -f -- "$auth_base" 2>/dev/null || true)"
    if [ -L "${BASELINE_LINK}" ] || [ -e "${BASELINE_LINK}" ]; then
        ptr_real="$(readlink -f -- "${BASELINE_LINK}" 2>/dev/null || true)"
        if [ -z "$ptr_real" ] || [ "$ptr_real" != "$auth_real" ]; then
            echo "[ERROR] Baseline mismatch: manifest BASELINE_BACKUP_PATH (${auth_base}) disagrees with ${BASELINE_LINK} (${ptr_real:-dangling})." >&2
            echo "  Refusing automatic restore. Inspect backups and invoke ./scripts/restore.sh \"${auth_base}\" explicitly if verified." >&2
            return 1
        fi
    fi
    validate_backup_dir "$auth_base"
}

_stream_sddm_cfg() {
    local cfg="$1"
    local -a content_cmd=(cat)
    if [ ! -r "$cfg" ]; then
        content_cmd=(run_sys cat)
    fi
    "${content_cmd[@]}" "$cfg"
}

sddm_get_theme_current() {
    local cfg="$1"
    [ -f "$cfg" ] || return 1
    (
        set -o pipefail
        _stream_sddm_cfg "$cfg" | awk '
            BEGIN { in_theme = 0; found = 0; last_val = "" }
            /^[[:space:]]*[#;]/ { next }
            /^[[:space:]]*\[/ {
                line = $0
                sub(/^[[:space:]]*\[[[:space:]]*/, "", line)
                sub(/[[:space:]]*\].*$/, "", line)
                in_theme = (line == "Theme")
                next
            }
            in_theme && /^[[:space:]]*Current[[:space:]]*=/ {
                val = $0
                sub(/^[[:space:]]*Current[[:space:]]*=[[:space:]]*/, "", val)
                sub(/[[:space:]]*([#;].*)?$/, "", val)
                gsub(/\r$/, "", val)
                c1 = substr(val, 1, 1); c2 = substr(val, length(val), 1)
                if ((c1 == "\"" && c2 == "\"") || (c1 == "\047" && c2 == "\047")) {
                    val = substr(val, 2, length(val) - 2)
                }
                last_val = val
                found = 1
            }
            END { if (found) { print last_val; exit 0 } exit 1 }
        '
    )
}

sddm_has_theme_current() {
    sddm_get_theme_current "$1" >/dev/null 2>&1
}

# Staged-output contract: $out MUST be a separate caller-managed staging path
# (never $cfg itself or an alias/symlink to $cfg). Uses an internal temp file
# before moving to $out and routes unreadable configs through run_sys safely.
sddm_set_theme_current() {
    local cfg="$1" new_theme="$2" out="$3" stage_out=""
    if [ -z "$cfg" ] || [ -z "$out" ]; then
        echo "[ERROR] sddm_set_theme_current requires input and output paths." >&2
        return 1
    fi
    if [ ! -f "$cfg" ]; then
        echo "[ERROR] SDDM config not found: ${cfg}" >&2
        return 1
    fi
    if { [ -e "$out" ] && [ "$cfg" -ef "$out" ]; } || [ "$(canon_path "$cfg")" = "$(canon_path "$out")" ]; then
        echo "[ERROR] Refusing in-place overwrite in sddm_set_theme_current: out aliases cfg (${cfg})." >&2
        return 1
    fi

    stage_out="$(mktemp "${out}.XXXXXX")" || return 1
    if ! (
        set -o pipefail
        _stream_sddm_cfg "$cfg" | awk -v theme="$new_theme" '
            BEGIN { in_theme = 0; updated = 0 }
            /^[[:space:]]*[#;]/ { print; next }
            /^[[:space:]]*\[/ {
                line = $0
                sub(/^[[:space:]]*\[[[:space:]]*/, "", line)
                sub(/[[:space:]]*\].*$/, "", line)
                in_theme = (line == "Theme")
                print
                next
            }
            in_theme && /^[[:space:]]*Current[[:space:]]*=/ && !updated {
                print "Current=" theme
                updated = 1
                next
            }
            { print }
        '
    ) > "$stage_out"; then
        rm -f -- "$stage_out" 2>/dev/null || true
        return 1
    fi

    if ! mv -f -- "$stage_out" "$out"; then
        rm -f -- "$stage_out" 2>/dev/null || true
        return 1
    fi
}