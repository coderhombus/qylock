#!/usr/bin/env bash
# Lock the screen with qylock's Quickshell lockscreen.
#   lock.sh [theme]          lock now; returns when you unlock
#   lock.sh -b [theme]       start the lock and return straight away (for idle daemons)
# The theme comes from the argument, else ~/.config/qylock/theme, else nier-automata.
# Output goes to ~/.local/state/qylock/lock.log when not run from a terminal.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_THEME="nier-automata"
CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/qylock/theme"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/qylock"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/qylock-$(id -u).lock"

BACKGROUND=0 THEME_ARG=""
for arg in "$@"; do
    case $arg in
        -b|--background) BACKGROUND=1 ;;
        -h|--help) sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) THEME_ARG=$arg ;;
    esac
done

mkdir -p "$STATE_DIR"
LOG="$STATE_DIR/lock.log"
if [[ ! -t 1 ]]; then
    exec >>"$LOG" 2>&1
    echo "---- $(date '+%F %T') lock.sh $*"
fi

# Only one qylock at a time: idle daemons often fire twice (timeout + before-sleep).
# The lock is held by the quickshell process itself (it inherits fd 9).
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    echo "qylock is already running."
    exit 0
fi

# Another lock screen already holds the session: nothing to do. (Killing it instead,
# as earlier versions did with killall -9, can leave the session in a broken locked state.)
for other in hyprlock swaylock gtklock waylock; do
    if pgrep -u "$(id -u)" -x "$other" >/dev/null; then
        echo "$other is already locking the session."
        exit 0
    fi
done
pkill -u "$(id -u)" -x wlogout 2>/dev/null || true

# Themes: the symlink made by quickshell.sh, or ../themes when run from the repo.
if [[ -d "$DIR/themes_link" ]]; then
    THEMES_ROOT="$DIR/themes_link"
else
    THEMES_ROOT="$DIR/../themes"
fi

THEME=$THEME_ARG
[[ -z $THEME && -f $CONFIG_FILE ]] && THEME=$(head -n1 "$CONFIG_FILE" | tr -d '[:space:]')
THEME=${THEME:-$DEFAULT_THEME}
# A missing or broken theme would leave a black, locked screen you can't type into,
# so fall back before locking rather than after.
if [[ $THEME == *..* || ! -f "$THEMES_ROOT/$THEME/Main.qml" ]]; then
    echo "Theme '$THEME' not found in $THEMES_ROOT; using $DEFAULT_THEME."
    THEME=$DEFAULT_THEME
fi
[[ -f "$THEMES_ROOT/$THEME/Main.qml" ]] || { echo "No usable theme in $THEMES_ROOT; not locking."; exit 1; }

export QS_THEME="$THEME"
export QS_THEME_PATH="$THEMES_ROOT/$THEME"
export QML2_IMPORT_PATH="$DIR/imports${QML2_IMPORT_PATH:+:$QML2_IMPORT_PATH}"
export QML_XHR_ALLOW_FILE_READ=1

# Use the real Wayland session lock whenever a Wayland display exists. The X11 code path
# is only a fullscreen window, so never fall into it by mistake on Wayland.
if [[ -n ${WAYLAND_DISPLAY:-} ]]; then
    export XDG_SESSION_TYPE=wayland
elif [[ -n ${DISPLAY:-} ]]; then
    export XDG_SESSION_TYPE=x11
    echo "Warning: on X11 qylock is a fullscreen window, not a real session lock."
else
    echo "No WAYLAND_DISPLAY or DISPLAY set; can't lock."
    exit 1
fi

QS=$(command -v quickshell || command -v qs) || { echo "quickshell is not installed."; exit 1; }
echo "Locking with theme '$QS_THEME' ($QS_THEME_PATH)"

if (( BACKGROUND )); then
    setsid "$QS" -p "$DIR/lock_shell.qml" </dev/null >>"$LOG" 2>&1 &
    pid=$!
    # Give it a moment to take the lock; report an immediate crash.
    sleep 1
    if ! kill -0 "$pid" 2>/dev/null; then
        echo "quickshell exited straight away; see $LOG"
        exit 1
    fi
    exit 0
fi
exec "$QS" -p "$DIR/lock_shell.qml"
