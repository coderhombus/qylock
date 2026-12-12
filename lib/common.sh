#!/usr/bin/env bash
# Shared helpers for sddm.sh and quickshell.sh. Source it; don't run it.
# shellcheck disable=SC2034  # colours are used by the scripts that source this file

C_MAIN='\033[38;2;202;169;224m'
C_ACCENT='\033[38;2;145;177;240m'
C_DIM='\033[38;2;129;122;150m'
C_GREEN='\033[38;2;166;209;137m'
C_YELLOW='\033[38;2;229;200;144m'
C_RED='\033[38;2;231;130;132m'
C_BOLD='\033[1m'
C_RESET='\033[0m'

trap 'echo -ne "\033[0m"' EXIT

header () {
    [[ -t 1 ]] && clear
    echo -e "${C_MAIN}${C_BOLD}"
    echo " ╭──────────────────────────────────────────╮"
    echo " │$1│"   # pass the padded title line; printf can't pad multi-byte glyphs
    echo " ╰──────────────────────────────────────────╯"
    echo -e "${C_RESET}"
}
info ()    { echo -e "${C_MAIN}${C_BOLD} ╭─ 󰓅 $1${C_RESET}"; }
substep () { echo -e "${C_MAIN}${C_BOLD} │  ${C_DIM}❯ ${C_RESET}$1"; }
warn ()    { echo -e "${C_MAIN}${C_BOLD} │  ${C_YELLOW}! ${C_RESET}$1"; }
success () { echo -e "${C_MAIN}${C_BOLD} ╰─ ${C_GREEN}✔ ${C_RESET}$1\n"; }
error ()   { echo -e "${C_MAIN}${C_BOLD} ╰─ ${C_RED}✘ ${C_RESET}$1\n" >&2; }
die ()     { error "$1"; exit 1; }

# ask "<prompt>" -> reply in $REPLY (empty when there is no terminal, so defaults apply)
ask () {
    REPLY=""
    echo -ne "${C_MAIN}${C_BOLD} ╰─ ${C_YELLOW}$1 ${C_RESET}"
    if [[ -t 0 ]]; then read -r REPLY || REPLY=""; else echo; fi
}
option () { echo -e "${C_MAIN}${C_BOLD} │  ${C_ACCENT}$1 ${C_DIM}❯ ${C_RESET}$2"; }

# List themes in <dir> (one per line). clockwork is a folder of variants.
list_themes () {
    find "$1" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -f
}

# pick_theme <themes_dir> [preset] -> THEME (top-level name)
pick_theme () {
    local dir=$1 preset=${2:-}
    local -a themes
    mapfile -t themes < <(list_themes "$dir")
    (( ${#themes[@]} )) || die "No themes found in $dir"

    if [[ -n $preset ]]; then
        THEME=${preset%%/*}
        [[ -d "$dir/$THEME" ]] || die "Unknown theme '$THEME'. Available: ${themes[*]}"
        return
    fi
    if command -v fzf &>/dev/null && [[ -t 0 ]]; then
        THEME=$(printf '%s\n' "${themes[@]}" | fzf --prompt="Select theme: " --height=15 --reverse --border \
            --header="Use arrow keys/Enter to select" || true)
    else
        local i
        for i in "${!themes[@]}"; do option "$((i+1))" "${themes[$i]}"; done
        ask "Choice:"
        if [[ $REPLY =~ ^[0-9]+$ ]] && (( REPLY >= 1 && REPLY <= ${#themes[@]} )); then
            THEME=${themes[$((REPLY-1))]}
        else
            THEME=""
        fi
    fi
    [[ -n $THEME ]] || die "No theme selected."
}

# set_option <theme.conf.user> <key> <value>
# Writes per-install choices to theme.conf.user, which SDDM reads on top of theme.conf
# (and qylock's Quickshell shim does too), so the tracked theme.conf files stay untouched.
set_option () {
    local file=$1 key=$2 value=$3
    [[ -f $file ]] || printf '[General]\n' > "$file"
    if grep -q "^${key}=" "$file"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "$file"
    else
        printf '%s=%s\n' "$key" "$value" >> "$file"
    fi
}

# configure_theme <themes_dir> <conf_user_file> [variant]
# Asks theme-specific questions (or uses [variant] for clockwork) and writes the answers
# to <conf_user_file>. Sets THEME_PATH (e.g. "clockwork/orbital").
configure_theme () {
    local dir=$1 conf=$2 variant=${3:-}
    THEME_PATH=$THEME

    case $THEME in
        terraria|Genshin)
            local label="Terraria" fallback=random
            local -a names=("Forest mountains" "Tall mountains, flying islands" \
                "Halloween lands with skull" "Midnight scary" "Icy cold mountains")
            if [[ $THEME == Genshin ]]; then
                label="Genshin Impact"; names=("Day (bright sky)" "Night (dark stars)" \
                    "Dawn (golden sunrise)" "Dusk (sunset orange)"); fallback="time"
            fi
            info "Customizing $label background..."
            option 1 "Time-based (changes with the time of day)"
            option 2 "Random (new background each time)"
            option 3 "Manual selection"
            ask "Choice [1-3]:"
            case $REPLY in
                1) set_option "$conf" background_mode time;   substep "Time-based mode." ;;
                2) set_option "$conf" background_mode random; substep "Random mode." ;;
                3)
                    local i
                    for i in "${!names[@]}"; do option "$((i+1))" "${names[$i]}"; done
                    ask "Choice [1-${#names[@]}]:"
                    if [[ $REPLY =~ ^[0-9]+$ ]] && (( REPLY >= 1 && REPLY <= ${#names[@]} )); then
                        set_option "$conf" background_mode static
                        set_option "$conf" background_index "$REPLY"
                        substep "Background $REPLY selected."
                    else
                        set_option "$conf" background_mode "$fallback"; substep "Invalid choice, using $fallback mode."
                    fi ;;
                *) set_option "$conf" background_mode "$fallback"; substep "Using $fallback mode." ;;
            esac ;;

        clockwork)
            if [[ -z $variant ]]; then
                info "Clockwork — select a clock variant..."
                option 1 "Orbital"; option 2 "Tape"; option 3 "Neo-Brutalism"
                ask "Choice [1-3]:"
                case $REPLY in 2) variant=tape ;; 3) variant=neo-orbital ;; *) variant=orbital ;; esac
            fi
            [[ -d "$dir/clockwork/$variant" ]] || die "Unknown clockwork variant '$variant'."
            THEME_PATH="clockwork/$variant"
            substep "Variant: ${C_ACCENT}$variant${C_RESET}"
            if [[ $variant == orbital ]]; then
                option 1 "Dark mode (default)"; option 2 "Light mode"
                ask "Choice [1/2]:"
                if [[ $REPLY == 2 ]]; then set_option "$conf" themeMode light; else set_option "$conf" themeMode dark; fi
            fi
            if [[ $variant == orbital || $variant == neo-orbital ]]; then
                ask "Enable windup animation on login? [Y/n]:"
                if [[ $REPLY =~ ^[Nn]$ ]]; then set_option "$conf" enableWindup false; else set_option "$conf" enableWindup true; fi
            fi ;;

        osu|osumania)
            info "Customizing $THEME login mode..."
            option 1 "Main menu only"; option 2 "Main menu + rhythm game gate"
            ask "Choice [1/2]:"
            if [[ $REPLY == 1 ]]; then set_option "$conf" gameMode menu; else set_option "$conf" gameMode game; fi ;;
    esac
}

# font_check <theme_dir>
font_check () {
    if ! compgen -G "$1/font/*.[ot]tf" >/dev/null && ! compgen -G "$1/font/*.[OT]TF" >/dev/null && [[ -d "$1/font" ]]; then
        echo -e "${C_YELLOW}${C_BOLD} ╭─   MISSING FONT${C_RESET}"
        echo -e "${C_YELLOW}${C_BOLD} │${C_RESET}  ${C_DIM}This theme looks better with its own font. Put the .ttf/.otf in:${C_RESET}"
        echo -e "${C_YELLOW}${C_BOLD} │${C_RESET}  ${C_ACCENT}$1/font/${C_RESET}"
        echo -e "${C_YELLOW}${C_BOLD} ╰─ ${C_DIM}See README.md for which font each theme uses.${C_RESET}\n"
    fi
}
