#!/usr/bin/env bash
# Set up qylock's Quickshell lockscreen for your user.
#   ./quickshell.sh                  pick a theme interactively
#   ./quickshell.sh --theme osu      set the theme without the picker (clockwork/tape for a variant)
#   ./quickshell.sh -y               don't ask for confirmation
# Themes stay in this repo (linked, not copied), so edits here show up at the next lock.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$DIR/lib/common.sh"

TARGET_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/quickshell-lockscreen"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/qylock"
THEMES_DIR="$DIR/themes"
LOCK_CMD="$TARGET_DIR/lock.sh"

PRESET="" YES=0
while (( $# )); do
    case $1 in
        --theme)   shift; PRESET=${1:-}; [[ -n $PRESET ]] || die "--theme needs a name" ;;
        --theme=*) PRESET=${1#*=} ;;
        -y|--yes)  YES=1 ;;
        -h|--help) sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "Unknown option: $1 (see --help)" ;;
    esac
    shift
done

header "     🔒 QUICKSHELL LOCKSCREEN SETUP 🔒    "

info "Checking dependencies..."
command -v quickshell &>/dev/null || command -v qs &>/dev/null \
    || die "Quickshell is not installed. Install it with: sudo pacman -S quickshell"
substep "Quickshell found"
command -v flock &>/dev/null || die "flock (util-linux) is needed by lock.sh."
if command -v pacman &>/dev/null; then
    mapfile -t missing < <(pacman -T qt6-declarative qt6-5compat qt6-multimedia qt6-multimedia-ffmpeg || true)
    if (( ${#missing[@]} )); then
        warn "Missing packages: ${C_ACCENT}${missing[*]}${C_RESET} — install with: sudo pacman -S ${missing[*]}"
    fi
fi
if [[ ${XDG_CURRENT_DESKTOP:-} == *KDE* ]]; then
    warn "KDE Plasma doesn't support the Wayland session-lock protocol, so this lockscreen won't work there."
fi
success "Dependencies checked"

info "Installing to $TARGET_DIR"
if (( ! YES )); then
    ask "Proceed? [Y/n]:"
    [[ $REPLY =~ ^[Nn]$ ]] && die "Installation aborted."
fi
mkdir -p "$(dirname "$TARGET_DIR")"
rm -rf -- "$TARGET_DIR"
cp -r -- "$DIR/quickshell-lockscreen" "$TARGET_DIR"
ln -sfn "$THEMES_DIR" "$TARGET_DIR/themes_link"
chmod +x "$LOCK_CMD"
success "Installed (themes linked to $THEMES_DIR)"

info "Selecting the lockscreen theme..."
pick_theme "$THEMES_DIR" "$PRESET"
CHOICES_DIR=$(mktemp -d)
trap 'rm -rf -- "$CHOICES_DIR"; echo -ne "\033[0m"' EXIT
variant=""
[[ $PRESET == */* ]] && variant=${PRESET#*/}
configure_theme "$THEMES_DIR" "$CHOICES_DIR/theme.conf.user" "$variant"
# Choices go to theme.conf.user (ignored by git), so the tracked theme.conf stays clean.
if [[ -f "$CHOICES_DIR/theme.conf.user" ]]; then
    cp -- "$CHOICES_DIR/theme.conf.user" "$THEMES_DIR/$THEME_PATH/theme.conf.user"
    substep "Saved your choices to themes/$THEME_PATH/theme.conf.user"
fi
font_check "$THEMES_DIR/$THEME_PATH"

mkdir -p "$CONFIG_DIR"
echo "$THEME_PATH" > "$CONFIG_DIR/theme"
success "Theme '$THEME_PATH' set (saved in $CONFIG_DIR/theme)"

# ---- how to trigger it -------------------------------------------------------
info "Binding it to a key and to idle"
if [[ -n ${NIRI_SOCKET:-} ]] || command -v niri &>/dev/null; then
    substep "niri — in ~/.config/niri/config.kdl, inside binds { } (replace any existing Mod+Alt+L):"
    echo -e "      ${C_YELLOW}Mod+Alt+L hotkey-overlay-title=\"Lock the screen\" { spawn \"$LOCK_CMD\"; }${C_RESET}"
fi
if [[ ${XDG_CURRENT_DESKTOP:-} == *Hyprland* ]]; then
    substep "Hyprland — in hyprland.conf: ${C_YELLOW}bind = SUPER, L, exec, $LOCK_CMD${C_RESET}"
fi
substep "Idle and before-sleep locking with swayidle (use -b so sleep isn't held up until you unlock):"
echo -e "      ${C_YELLOW}swayidle -w timeout 300 '$LOCK_CMD -b' before-sleep '$LOCK_CMD -b' lock '$LOCK_CMD -b'${C_RESET}"
if pgrep -f noctalia-shell >/dev/null 2>&1 || [[ -d ${XDG_CONFIG_HOME:-$HOME/.config}/noctalia ]]; then
    warn "Noctalia detected: it has its own lock screen and idle lock. Only one locker can hold the session,"
    substep "so either turn Noctalia's lock screen off, or use its idle 'command' action to run:"
    echo -e "      ${C_YELLOW}$LOCK_CMD -b${C_RESET}"
fi
substep "Try it now: ${C_ACCENT}$LOCK_CMD${C_RESET}   (log: ~/.local/state/qylock/lock.log)"
success "Setup complete. Stay secure!"
