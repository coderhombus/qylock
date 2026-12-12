#!/usr/bin/env bash
# Install a qylock theme as the SDDM login screen.
#   ./sddm.sh                     pick a theme interactively
#   ./sddm.sh --theme osu         install a theme without the picker (clockwork/tape for a variant)
#   ./sddm.sh --update            re-copy installed qylock themes from this repo (keeps your choices)
#   ./sddm.sh --test              preview the active login theme in a window
#   ./sddm.sh --qt5 | --qt6       force the Qt version instead of detecting it
#   ./sddm.sh --skip-deps         don't check for missing packages
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

: "${SYSTEM_THEMES_DIR:=/usr/share/sddm/themes}"
: "${SDDM_CONF_DIR:=/etc/sddm.conf.d}"
: "${SDDM_MAIN_CONF:=/etc/sddm.conf}"
: "${SDDM_VENDOR_DIR:=/usr/lib/sddm/sddm.conf.d}"
SDDM_CONF="$SDDM_CONF_DIR/theme.conf"          # name kept for compatibility with older installs
KEYBOARD_CONF="$SDDM_CONF_DIR/virtualkeyboard.conf"
MARKER=.qylock                                   # inside each installed theme: where it came from

PRESET="" MODE=install QT="" SKIP_DEPS=0
while (( $# )); do
    case $1 in
        --theme)     shift; PRESET=${1:-}; [[ -n $PRESET ]] || die "--theme needs a name" ;;
        --theme=*)   PRESET=${1#*=} ;;
        --update)    MODE=update ;;
        --test)      MODE="test" ;;
        --qt5)       QT=5 ;;
        --qt6)       QT=6 ;;
        --skip-deps) SKIP_DEPS=1 ;;
        -h|--help)   sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "Unknown option: $1 (see --help)" ;;
    esac
    shift
done

if [[ $EUID -eq 0 ]]; then SUDO=(); else SUDO=(sudo); fi
as_root () { "${SUDO[@]}" "$@"; }

# Value of <key> in [<section>] of an INI file; last occurrence wins, like SDDM.
ini_get () {
    [[ -r $1 ]] || return 0
    awk -v s="[$2]" -v k="$3" '
        /^[[:space:]]*\[/ { in_s = ($0 == s); next }
        in_s && $0 ~ "^[[:space:]]*" k "[[:space:]]*=" { sub(/^[^=]*=[[:space:]]*/, ""); v = $0; f = 1 }
        END { if (f) print v }' "$1"
}
# True if [<section>] of an INI file sets <key> (even to an empty value).
ini_has () {
    [[ -r $1 ]] && awk -v s="[$2]" -v k="$3" '
        /^[[:space:]]*\[/ { i = ($0 == s); next }
        i && $0 ~ "^[[:space:]]*" k "[[:space:]]*=" { f = 1 }
        END { exit !f }' "$1"
}
# The value SDDM will use, following its load order. Sets EFFECTIVE_VALUE and
# EFFECTIVE_SOURCE (the file it comes from); not meant to be called in $(...).
effective_get () {
    local f
    EFFECTIVE_VALUE="" EFFECTIVE_SOURCE=""
    for f in "$SDDM_VENDOR_DIR"/*.conf "$SDDM_CONF_DIR"/*.conf "$SDDM_MAIN_CONF"; do
        if [[ ! -f $f ]] || ! ini_has "$f" "$1" "$2"; then continue; fi
        EFFECTIVE_VALUE=$(ini_get "$f" "$1" "$2"); EFFECTIVE_SOURCE=$f
    done
}

greeter_bin () {
    if [[ ${1:-} == 5 ]]; then command -v sddm-greeter; else command -v sddm-greeter-qt6 || command -v sddm-greeter; fi
}

detect_qt () {
    [[ -n $QT ]] && return
    if command -v sddm-greeter-qt6 &>/dev/null; then
        QT=6
    elif command -v sddm-greeter &>/dev/null && ldd "$(command -v sddm-greeter)" 2>/dev/null | grep -q libQt5; then
        QT=5
    else
        QT=6
    fi
}

themes_dir_for () {
    if [[ $1 == 5 ]]; then
        if [[ ! -d "$SCRIPT_DIR/themes-qt5" || ${QT5_FRESH:-0} -eq 0 ]]; then
            command -v perl &>/dev/null || die "The Qt5 conversion needs perl (sudo pacman -S perl)."
            "$SCRIPT_DIR/qt5.sh" >/dev/null
            QT5_FRESH=1
        fi
        echo "$SCRIPT_DIR/themes-qt5"
    else
        echo "$SCRIPT_DIR/themes"
    fi
}

check_deps () {
    command -v sddm &>/dev/null || die "SDDM is not installed. Install it with: sudo pacman -S sddm"
    (( SKIP_DEPS )) && return
    command -v pacman &>/dev/null || { substep "Not an Arch-based system: check the README's dependency list."; return; }
    local -a want missing
    if [[ $QT == 5 ]]; then
        want=(qt5-declarative qt5-graphicaleffects qt5-quickcontrols2 qt5-multimedia perl)
    else
        want=(qt6-declarative qt6-5compat qt6-svg qt6-multimedia qt6-multimedia-ffmpeg)
    fi
    mapfile -t missing < <(pacman -T "${want[@]}" || true)
    if (( ${#missing[@]} )); then
        warn "Missing packages: ${C_ACCENT}${missing[*]}${C_RESET} (themes will fail to load without them)"
        ask "Install them now? [Y/n]:"
        if [[ ! $REPLY =~ ^[Nn]$ ]]; then
            as_root pacman -S --needed "${missing[@]}" || warn "Package install failed; continuing."
        fi
    else
        substep "Qt$QT packages present"
    fi
}

# sync_theme <src_dir> <dest_name>  — copy a theme, keeping the installed theme.conf.user
sync_theme () {
    local src=$1 dest="$SYSTEM_THEMES_DIR/$2"
    [[ -n $2 && $2 != */* ]] || die "Bad theme name '$2'"
    as_root mkdir -p -- "$dest"
    if command -v rsync &>/dev/null; then
        as_root rsync -rlt --delete --chmod=go-w,go+rX \
            --exclude=/theme.conf.user --exclude="/$MARKER" "$src/" "$dest/"
    else
        local keep=""
        [[ -f "$dest/theme.conf.user" ]] && keep=$(mktemp) && cp -- "$dest/theme.conf.user" "$keep"
        as_root rm -rf -- "$dest"
        as_root cp -r -- "$src" "$dest"
        as_root rm -f -- "$dest/theme.conf.user"
        [[ -n $keep ]] && as_root cp -- "$keep" "$dest/theme.conf.user" && rm -f -- "$keep"
        as_root chmod -R go-w,go+rX -- "$dest"
    fi
}

set_current () {
    local name=$1 f
    as_root mkdir -p -- "$SDDM_CONF_DIR"
    if [[ -f $SDDM_CONF ]] && grep -q '^\[Theme\]' "$SDDM_CONF"; then
        if sed -n '/^\[Theme\]/,/^\[/p' "$SDDM_CONF" | grep -qE '^[#[:space:]]*Current[[:space:]]*='; then
            as_root sed -i -E "/^\[Theme\]/,/^\[/ s|^[#[:space:]]*Current[[:space:]]*=.*|Current=$name|" "$SDDM_CONF"
        else
            as_root sed -i "/^\[Theme\]/a Current=$name" "$SDDM_CONF"
        fi
    else
        printf '\n[Theme]\nCurrent=%s\n' "$name" | as_root tee -a "$SDDM_CONF" >/dev/null
    fi
    # /etc/sddm.conf is read last, so it must agree too.
    if [[ -n $(ini_get "$SDDM_MAIN_CONF" Theme Current) ]]; then
        as_root sed -i -E "/^\[Theme\]/,/^\[/ s|^[[:space:]]*Current[[:space:]]*=.*|Current=$name|" "$SDDM_MAIN_CONF"
        substep "Also updated Current= in $SDDM_MAIN_CONF"
    fi
    # Files that sort after theme.conf override it.
    for f in "$SDDM_CONF_DIR"/*.conf; do
        [[ -f $f && $f > $SDDM_CONF ]] || continue
        local cur
        cur=$(ini_get "$f" Theme Current)
        [[ -n $cur && $cur != "$name" ]] && warn "$f sets Current=$cur, which overrides this. Edit or remove that line."
    done
    [[ -f "$SDDM_CONF_DIR/silent.conf" ]] && substep "SilentSDDM's config is present; qylock's theme wins. Run SilentSDDM's install.sh to switch back."
    return 0
}

keyboard_question () {
    local im src
    effective_get General InputMethod; im=$EFFECTIVE_VALUE src=$EFFECTIVE_SOURCE
    [[ $im == *virtualkeyboard* ]] || return 0
    info "SDDM's virtual keyboard is enabled"
    substep "It can pop up over the theme on its own. Keep it for touchscreens or accessibility."
    ask "Turn it off? [y/N]:"
    [[ $REPLY =~ ^[Yy]$ ]] || { substep "Virtual keyboard left as it is."; return 0; }
    if [[ $src == "$SDDM_MAIN_CONF" ]]; then
        as_root sed -i -E "/^\[General\]/,/^\[/ s|^[[:space:]]*InputMethod[[:space:]]*=.*|InputMethod=|" "$src"
        substep "Disabled in $src"
    else
        # A file of our own, rewritten each time (sorts after kde_settings.conf and silent.conf).
        printf '[General]\nInputMethod=\n' | as_root tee "$KEYBOARD_CONF" >/dev/null
        substep "Disabled in $KEYBOARD_CONF"
    fi
    effective_get General GreeterEnvironment
    if [[ $EFFECTIVE_VALUE == *QT_IM_MODULE=qtvirtualkeyboard* ]]; then
        warn "$EFFECTIVE_SOURCE still sets QT_IM_MODULE=qtvirtualkeyboard in GreeterEnvironment, so the keyboard may still appear."
    fi
}

preview () {
    local name dir greeter
    effective_get Theme Current; name=$EFFECTIVE_VALUE
    [[ -n $name ]] || die "No SDDM theme is set."
    dir="$SYSTEM_THEMES_DIR/$name"
    [[ -d $dir ]] || die "Theme '$name' is set but not installed in $SYSTEM_THEMES_DIR."
    local qt=6
    [[ -f "$dir/$MARKER" ]] && qt=$(ini_get "$dir/$MARKER" qylock qt)
    greeter=$(greeter_bin "$qt") || die "sddm-greeter not found."
    info "Previewing '$name' (close the window to finish; logging in is disabled in test mode)"
    "$greeter" --test-mode --theme "$dir"
}

update_installed () {
    info "Updating installed qylock themes from $SCRIPT_DIR..."
    local m dir src qt n=0
    for m in "$SYSTEM_THEMES_DIR"/*/"$MARKER"; do
        [[ -f $m ]] || continue
        dir=$(dirname "$m")
        src=$(ini_get "$m" qylock source); qt=$(ini_get "$m" qylock qt)
        local from
        from="$(themes_dir_for "${qt:-6}")/$src"
        if [[ ! -d $from ]]; then warn "$(basename "$dir"): source '$src' no longer exists, skipped."; continue; fi
        sync_theme "$from" "$(basename "$dir")"
        substep "$(basename "$dir") ${C_DIM}← $src (Qt${qt:-6})${C_RESET}"
        n=$((n + 1))
    done
    (( n )) || die "No qylock themes installed by this script were found in $SYSTEM_THEMES_DIR."
    success "Updated $n theme(s). Your theme.conf.user choices were kept."
}

# ---------------------------------------------------------------------------
header "           󱓞 SDDM THEME SETUP 󱓞           "

case $MODE in
    test)   preview; exit ;;
    update) detect_qt; update_installed; exit ;;
esac

info "Checking dependencies..."
detect_qt
substep "SDDM greeter uses Qt$QT"
check_deps
success "Dependencies checked"

THEMES_DIR=$(themes_dir_for "$QT")
info "Selecting a theme..."
pick_theme "$THEMES_DIR" "$PRESET"

CHOICES_DIR=$(mktemp -d)
trap 'rm -rf -- "$CHOICES_DIR"; echo -ne "\033[0m"' EXIT
CHOICES="$CHOICES_DIR/theme.conf.user"
variant=""
[[ $PRESET == */* ]] && variant=${PRESET#*/}
configure_theme "$THEMES_DIR" "$CHOICES" "$variant"
INSTALL_NAME=$(basename "$THEME_PATH")
substep "Selected: ${C_ACCENT}${THEME_PATH}${C_RESET}"
font_check "$THEMES_DIR/$THEME_PATH"

info "Applying configuration changes..."
sync_theme "$THEMES_DIR/$THEME_PATH" "$INSTALL_NAME"
DEST="$SYSTEM_THEMES_DIR/$INSTALL_NAME"
printf '[qylock]\nsource=%s\nqt=%s\n' "$THEME_PATH" "$QT" | as_root tee "$DEST/$MARKER" >/dev/null
if [[ -f $CHOICES ]]; then
    as_root install -m 644 -- "$CHOICES" "$DEST/theme.conf.user"
    substep "Saved your choices to $DEST/theme.conf.user"
fi
substep "Installed to $DEST"
set_current "$INSTALL_NAME"
success "Theme '$INSTALL_NAME' is now active"

keyboard_question
echo
substep "Preview it with ${C_ACCENT}./sddm.sh --test${C_RESET}. After editing themes in this repo, run ${C_ACCENT}./sddm.sh --update${C_RESET}."
