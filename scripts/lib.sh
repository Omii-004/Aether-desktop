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
    MANIFEST_LOG="${AETHER_STATE_DIR}/install_manifest.txt"
}

run_sys() {
    if [ "${EUID}" -eq 0 ] || { [ -n "${AETHER_SYS_ROOT:-}" ] && [ "${AETHER_TEST_NO_SUDO:-0}" = "1" ]; }; then
        "$@"
    else
        sudo "$@"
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

check_path_inspectable() {
    local cur
    cur="$(dirname -- "$1")"
    while [ "$cur" != "/" ] && [ "$cur" != "." ]; do
        if [ -e "$cur" ]; then
            if [ ! -r "$cur" ] || [ ! -x "$cur" ]; then
                echo "[ERROR] Permission denied inspecting directory: ${cur}" >&2
                return 1
            fi
            return 0
        fi
        cur="$(dirname -- "$cur")"
    done
    return 0
}

# Snapshot any entry (regular file, dir, valid/dangling symlink, or absent)
snapshot_entry() {
    local prefix="$1" src="$2" bdir="$3" mf="$4" use_sys="${5:-0}"
    check_path_inspectable "$src"

    if [ -L "$src" ]; then
        local raw_target
        raw_target="$(readlink -- "$src")"
        set_kv "$mf" "${prefix}_STATE" "symlink"
        set_kv "$mf" "${prefix}_TARGET_B64" "$(encode_b64 "$raw_target")"
        cp -P -- "$src" "${bdir}/${prefix}.symlink"

        if [ -e "$src" ] && [ -f "$src" ]; then
            local resolved
            resolved="$(readlink -f -- "$src" || true)"
            if [ -n "$resolved" ] && [ -r "$resolved" ]; then
                cp -p -- "$resolved" "${bdir}/${prefix}.target_file"
                set_kv "$mf" "${prefix}_RESOLVED_B64" "$(encode_b64 "$resolved")"
                set_kv "$mf" "${prefix}_TARGET_SHA256" "$(sha256sum -- "$resolved" | awk '{print $1}')"
            fi
        fi
    elif [ -d "$src" ]; then
        set_kv "$mf" "${prefix}_STATE" "dir"
        if [ "$use_sys" = "1" ] && [ ! -r "$src" ] && [ "${AETHER_TEST_NO_SUDO:-0}" != "1" ]; then
            run_sys cp -a -- "$src" "${bdir}/${prefix}.dir"
        else
            cp -a -- "$src" "${bdir}/${prefix}.dir"
        fi
    elif [ -e "$src" ]; then
        set_kv "$mf" "${prefix}_STATE" "file"
        if [ "$use_sys" = "1" ] && [ ! -r "$src" ] && [ "${AETHER_TEST_NO_SUDO:-0}" != "1" ]; then
            run_sys cp -a -- "$src" "${bdir}/${prefix}.file"
        else
            cp -a -- "$src" "${bdir}/${prefix}.file"
        fi
    else
        set_kv "$mf" "${prefix}_STATE" "none"
    fi
}

# Restore any entry exactly (never writes through pre-existing symlinks)
restore_entry() {
    local prefix="$1" dest="$2" bdir="$3" mf="$4" use_sys="${5:-0}"
    local state parent_dir
    state="$(get_kv "$mf" "${prefix}_STATE")"
    parent_dir="$(dirname -- "$dest")"

    case "$state" in
        symlink)
            local raw_target_b64 raw_target
            raw_target_b64="$(get_kv "$mf" "${prefix}_TARGET_B64")"
            [ -n "$raw_target_b64" ] || { echo "[ERROR] Missing symlink target metadata for ${prefix}" >&2; return 1; }
            raw_target="$(decode_b64 "$raw_target_b64")"
            if [ "$use_sys" = "1" ]; then
                run_sys mkdir -p -- "$parent_dir"
                if [ -L "$dest" ] || [ -e "$dest" ]; then run_sys rm -rf -- "$dest"; fi
                run_sys ln -sfn -- "$raw_target" "$dest"
            else
                mkdir -p -- "$parent_dir"
                if [ -L "$dest" ] || [ -e "$dest" ]; then rm -rf -- "$dest"; fi
                ln -sfn -- "$raw_target" "$dest"
            fi
            ;;
        file)
            local src="${bdir}/${prefix}.file"
            [ -f "$src" ] || { echo "[ERROR] Missing backup file payload: ${src}" >&2; return 1; }
            if [ "$use_sys" = "1" ]; then
                run_sys mkdir -p -- "$parent_dir"
                if [ -L "$dest" ] || [ -e "$dest" ]; then run_sys rm -rf -- "$dest"; fi
                run_sys cp -a -- "$src" "$dest"
            else
                mkdir -p -- "$parent_dir"
                if [ -L "$dest" ] || [ -e "$dest" ]; then rm -rf -- "$dest"; fi
                cp -a -- "$src" "$dest"
            fi
            ;;
        dir)
            local src="${bdir}/${prefix}.dir"
            [ -d "$src" ] || { echo "[ERROR] Missing backup directory payload: ${src}" >&2; return 1; }
            if [ "$use_sys" = "1" ]; then
                run_sys mkdir -p -- "$parent_dir"
                if [ -L "$dest" ] || [ -e "$dest" ]; then run_sys rm -rf -- "$dest"; fi
                run_sys cp -a -- "$src" "$dest"
            else
                mkdir -p -- "$parent_dir"
                if [ -L "$dest" ] || [ -e "$dest" ]; then rm -rf -- "$dest"; fi
                cp -a -- "$src" "$dest"
            fi
            ;;
        none)
            if [ -L "$dest" ] || [ -e "$dest" ]; then
                if [ "$use_sys" = "1" ]; then run_sys rm -rf -- "$dest"; else rm -rf -- "$dest"; fi
            fi
            ;;
        *)
            echo "[ERROR] Invalid state '${state}' for ${prefix} in backup manifest" >&2
            return 1
            ;;
    esac
}

validate_backup_dir() {
    local bdir="$1" mf state p b64
    [ -d "$bdir" ] || { echo "[ERROR] Backup directory not found: ${bdir}" >&2; return 1; }
    mf="${bdir}/manifest.txt"
    [ -f "$mf" ] && [ -r "$mf" ] || { echo "[ERROR] Backup manifest missing or unreadable: ${mf}" >&2; return 1; }
    [ "$(get_kv "$mf" "BACKUP_COMPLETE")" = "true" ] || { echo "[ERROR] Incomplete backup manifest: ${mf}" >&2; return 1; }

    for p in SDDM_CONF SDDM_CONF_D SDDM_DROPIN AETHER_THEME HYPRLOCK_CONF AETHER_HYPR_CONF AETHER_COLORS_CONF AETHER_MEDIA_SCRIPT; do
        state="$(get_kv "$mf" "${p}_STATE")"
        case "$state" in
            file)    [ -f "${bdir}/${p}.file" ] && [ -r "${bdir}/${p}.file" ] || { echo "[ERROR] Missing payload ${p}.file" >&2; return 1; } ;;
            dir)     [ -d "${bdir}/${p}.dir" ] || { echo "[ERROR] Missing payload ${p}.dir" >&2; return 1; } ;;
            symlink) b64="$(get_kv "$mf" "${p}_TARGET_B64")"; [ -n "$b64" ] && decode_b64 "$b64" >/dev/null 2>&1 || { echo "[ERROR] Invalid symlink metadata for ${p}" >&2; return 1; } ;;
            none)    ;;
            *)       echo "[ERROR] Missing or invalid ${p}_STATE in manifest: '${state}'" >&2; return 1 ;;
        esac
    done
    return 0
}

validate_install_manifest() {
    local mf="$1" status bpath
    [ -f "$mf" ] && [ -r "$mf" ] || return 1
    status="$(get_kv "$mf" "INSTALL_STATUS")"
    bpath="$(get_kv "$mf" "BACKUP_PATH")"
    { [ "$status" = "in_progress" ] || [ "$status" = "complete" ]; } && [ -n "$bpath" ]
}

# Section-scoped [Theme] Current= helpers
sddm_get_theme_current() {
    local cfg="$1"
    [ -f "$cfg" ] && [ -r "$cfg" ] || return 1
    awk '
        BEGIN { in_theme = 0; found = 0 }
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
            print val
            found = 1
            exit 0
        }
        END { exit (found ? 0 : 1) }
    ' "$cfg"
}

sddm_has_theme_current() {
    sddm_get_theme_current "$1" >/dev/null 2>&1
}

sddm_set_theme_current() {
    local cfg="$1" new_theme="$2" out="$3"
    awk -v theme="$new_theme" '
        BEGIN { in_theme = 0; updated = 0 }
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
    ' "$cfg" > "$out"
}