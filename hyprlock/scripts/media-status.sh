#!/usr/bin/env bash
# ==============================================================================
# AETHER — Hyprlock Resilient Media Status & Controls
# ==============================================================================

# Ensure Bash evaluates string lengths and slices in UTF-8 codepoints instead of
# raw byte offsets (which corrupts multi-byte characters under C/POSIX locales).
# Limitation: locale-based Bash parameter slicing operates on Unicode codepoints,
# not extended grapheme clusters (combining marks or ZWJ emoji sequences may split),
# avoiding any mandatory external runtime dependency such as Python or ICU.
_aether_ensure_utf8_ctype() {
    local probe="—" loc
    [ "${#probe}" -eq 1 ] && return 0
    for loc in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
        LC_ALL="$loc"
        if [ "${#probe}" -eq 1 ]; then
            export LC_ALL="$loc"
            return 0
        fi
    done
    return 1
}

# Format scrolling marquee strictly cleanly on UTF-8 codepoint boundaries
_aether_format_marquee() {
    local title="$1" artist="${2:-}" epoch="${3:-$(date +%s)}"
    local max_chars=50 display_chars=28 text len pos visible

    [ -n "$title" ] || return 0
    if [ -n "$artist" ]; then
        text="${title} — ${artist}"
    else
        text="${title}"
    fi

    if ! _aether_ensure_utf8_ctype; then
        # Fallback if no UTF-8 locale is available: never byte-slice non-ASCII UTF-8
        case "$text" in
            *[![:ascii:]]*)
                printf '♪ %s\n' "$text"
                return 0
                ;;
        esac
    fi

    if [ "${#text}" -gt "$max_chars" ]; then
        text="${text:0:$((max_chars - 1))}…"
    fi

    text="${text}     "
    len=${#text}

    if [ "$len" -le "$display_chars" ]; then
        printf '♪ %s\n' "$text"
        return 0
    fi

    pos=$(( epoch % len ))
    visible="${text:$pos:$display_chars}"

    if [ "${#visible}" -lt "$display_chars" ]; then
        visible="${visible}${text:0:$((display_chars - ${#visible}))}"
    fi

    printf '♪ %s\n' "$visible"
}

_aether_media_main() {
    local action="${1:-}"

    # Graceful degradation if playerctl is not installed
    if ! command -v playerctl >/dev/null 2>&1; then
        exit 0
    fi

    # Detect active player (prioritizing Playing, falling back to Paused)
    local player="" paused_player="" p status
    while read -r p; do
        status="$(playerctl --player="$p" status 2>/dev/null || true)"
        if [ "$status" = "Playing" ]; then
            player="$p"
            break
        elif [ "$status" = "Paused" ] && [ -z "$paused_player" ]; then
            paused_player="$p"
        fi
    done < <(playerctl -l 2>/dev/null)

    # Fall back to paused player if nothing is currently playing
    if [ -z "$player" ]; then
        player="$paused_player"
    fi

    # Exit silently if no player is active
    [ -z "$player" ] && exit 0

    # Handle control action arguments
    case "$action" in
        previous)
            playerctl --player="$player" previous 2>/dev/null || true
            exit 0
            ;;
        play-pause|pause)
            playerctl --player="$player" play-pause 2>/dev/null || true
            exit 0
            ;;
        next)
            playerctl --player="$player" next 2>/dev/null || true
            exit 0
            ;;
        icon-prev)
            echo "⟨"
            exit 0
            ;;
        icon-play)
            status="$(playerctl --player="$player" status 2>/dev/null || true)"
            [ "$status" = "Playing" ] && echo "Ⅱ" || echo "▶"
            exit 0
            ;;
        icon-next)
            echo "⟩"
            exit 0
            ;;
    esac

    local title artist
    title="$(playerctl --player="$player" metadata --format '{{ title }}' 2>/dev/null || true)"
    artist="$(playerctl --player="$player" metadata --format '{{ artist }}' 2>/dev/null || true)"
    _aether_format_marquee "$title" "$artist"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    _aether_media_main "${1:-}"
fi