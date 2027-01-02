#!/usr/bin/env bash
# Interactive installer for the Maya XWayland GLX fix.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)

DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}
DATA_DIR=${MAYA_XWAYLAND_FIX_DATA_DIR:-$DATA_HOME/maya-xwayland-fix}
BIN_DIR=${MAYA_XWAYLAND_FIX_BIN_DIR:-${XDG_BIN_HOME:-$HOME/.local/bin}}
APPS_DIR=${MAYA_XWAYLAND_FIX_APPS_DIR:-$DATA_HOME/applications}
LIB_NAME=libmaya-xwayland-fix.so
LIB_PATH=$DATA_DIR/$LIB_NAME
MANIFEST=$DATA_DIR/install.manifest
BACKUP_DIR=$DATA_DIR/backups
VERIFIED_VERSIONS=(2024 2025 2026 2027)

ASSUME_YES=0
FORCE_DESKTOP=""
FORCE_PATH=""
LOW_LATENCY=""
REQUESTED_VERSIONS=()

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'
else
    B=""; G=""; Y=""; R=""; N=""
fi

usage() {
    cat <<EOF
Usage: ./install.sh [options]

Install the Maya XWayland GLX fix.

  -y, --yes             accept defaults without prompting
      --maya-version V  install only for Maya V (repeatable)
      --desktop         override/create desktop launchers without prompting
      --no-desktop      do not touch desktop launchers
      --path            add ~/.local/bin to PATH if needed
      --no-path         do not modify shell startup files
  -h, --help            show this help

Maya 2024-2027 are verified; other detected versions are offered
interactively or with --maya-version.

Installed files:
  library:   $DATA_DIR
  wrappers:  $BIN_DIR/maya<version>
  desktops:  $APPS_DIR

Environment overrides:
  MAYA_XWAYLAND_FIX_DATA_DIR  library/install directory
  MAYA_XWAYLAND_FIX_BIN_DIR   wrapper directory
  MAYA_XWAYLAND_FIX_APPS_DIR  desktop-entry directory
  MAYA_XWAYLAND_FIX_PROFILE   shell startup file for the optional PATH block
EOF
}

msg() { printf '%s\n' "$*"; }
warn() { printf '%sWarning:%s %s\n' "$Y" "$N" "$*" >&2; }
err() { printf '%sError:%s %s\n' "$R" "$N" "$*" >&2; }
die() { err "$*"; exit 1; }
step() { printf '\n%s[%s]%s %s\n' "$B" "$1" "$N" "$2"; }

ask() {
    local prompt=$1 def=${2:-y} hint='[y/N]' a
    if [[ $def == y ]]; then hint='[Y/n]'; fi
    if (( ASSUME_YES )); then
        [[ $def == y ]]
        return
    fi
    while :; do
        printf '%s %s ' "$prompt" "$hint"
        if ! IFS= read -r a; then
            printf '\n'
            [[ $def == y ]]
            return
        fi
        a=${a//[[:space:]]/}
        case "${a,,}" in
            "") [[ $def == y ]]; return ;;
            y|yes) return 0 ;;
            n|no) return 1 ;;
            *) printf 'Please answer y or n.\n' ;;
        esac
    done
}

shq() {
    local s=${1//\'/\'\\\'\'}
    printf "'%s'" "$s"
}

dq() {
    local s=${1//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//\`/\\\`}
    s=${s//\$/\\\$}
    printf '"%s"' "$s"
}

replace_exec_path() {
    local value=$1 path=$2 quoted=$3
    local prefix="" rest=$value before after
    [[ -n $path ]] || { printf '%s' "$value"; return 1; }

    if [[ $value == *"\"$path\""* ]]; then
        before=${value%%"\"$path\""*}
        after=${value#*"\"$path\""}
        printf '%s%s%s' "$before" "$quoted" "$after"
        return 0
    fi
    if [[ $value == *"'$path'"* ]]; then
        before=${value%%"'$path'"*}
        after=${value#*"'$path'"}
        printf '%s%s%s' "$before" "$quoted" "$after"
        return 0
    fi

    while [[ $rest == *"$path"* ]]; do
        before=${rest%%"$path"*}
        after=${rest#*"$path"}
        if [[ ( -z $before || $before == *[[:space:]\;] ) && ( -z $after || $after == [[:space:]\;]* ) ]]; then
            printf '%s%s%s%s' "$prefix" "$before" "$quoted" "$after"
            return 0
        fi
        prefix+="${before}${path}"
        rest=$after
    done
    printf '%s' "$value"
    return 1
}

rewrite_exec() {
    local value=$1 base=$2 ver=$3 real=$4 wrapper=$5 quoted cand out
    quoted=$(dq "$wrapper")
    for cand in "$base/bin/maya$ver" "$base/bin/maya.bin" "$base/bin/maya" "$real"; do
        [[ -n $cand ]] || continue
        if out=$(replace_exec_path "$value" "$cand" "$quoted"); then
            printf '%s' "$out"
            return 0
        fi
    done
    printf '%s' "$value"
    return 1
}

desktop_matches_maya() {
    local file=$1 ver=$2
    local base=${MAYA_BASE[$ver]} real=${MAYA_BIN[$ver]} wrapper=$BIN_DIR/maya$ver
    local line raw_val cand
    while IFS= read -r line || [[ -n $line ]]; do
        [[ $line =~ ^Exec(\[[^]]+\])?[[:space:]]*=(.*)$ ]] || continue
        raw_val=${BASH_REMATCH[2]}
        for cand in "$base/bin/maya$ver" "$base/bin/maya.bin" "$base/bin/maya" "$real" "$wrapper"; do
            [[ -n $cand ]] || continue
            if replace_exec_path "$raw_val" "$cand" "" >/dev/null; then
                return 0
            fi
        done
    done < "$file"
    return 1
}

while (( $# )); do
    case "$1" in
        -y|--yes) ASSUME_YES=1 ;;
        --desktop) FORCE_DESKTOP=yes ;;
        --no-desktop) FORCE_DESKTOP=no ;;
        --path) FORCE_PATH=yes ;;
        --no-path) FORCE_PATH=no ;;
        --maya-version|--maya-version=*)
            if [[ $1 == --maya-version=* ]]; then
                v=${1#--maya-version=}
            else
                (( $# >= 2 )) || die "--maya-version requires a version number"
                v=$2
                shift
            fi
            [[ $v =~ ^[0-9]{4}$ ]] || die "Invalid Maya version: $v"
            REQUESTED_VERSIONS+=("$v")
            ;;
        -h|--help) usage; exit 0 ;;
        --) shift; break ;;
        -*) die "Unknown option: $1 (try --help)" ;;
        *) die "Unexpected argument: $1 (try --help)" ;;
    esac
    shift
done

[[ ${EUID:-$(id -u)} -ne 0 ]] || die "Run this installer as your normal user, not root."
[[ $(uname -s) == Linux ]] || die "This fix applies to Linux only."
[[ -f $SCRIPT_DIR/maya-xwayland-fix.c ]] || die "Missing source: $SCRIPT_DIR/maya-xwayland-fix.c"

case $DATA_DIR in
    *[[:space:]]*|*:*)
        die "Install data directory '$DATA_DIR' contains whitespace or ':'. LD_PRELOAD cannot load libraries from such paths. Set MAYA_XWAYLAND_FIX_DATA_DIR to a path without spaces or colons."
        ;;
esac

TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/maya-xwayland-fix.XXXXXX")
trap 'rm -rf -- "$TMP_DIR"' EXIT
MANIFEST_TMP=$TMP_DIR/install.manifest
: > "$MANIFEST_TMP"

record() {
    local IFS=$'\t'
    printf '%s\n' "$*" >> "$MANIFEST_TMP"
}

if [[ ${XDG_SESSION_TYPE:-} == wayland || -n ${WAYLAND_DISPLAY:-} ]]; then
    msg "${G}Wayland session detected.${N}"
else
    msg "${Y}This session does not look like Wayland.${N}"
    msg "The wrapper only preloads in Wayland sessions, or with MAYA_XWAYLAND_FIX_FORCE=1."
fi

step "1/5" "Detecting Maya installations"

declare -A MAYA_BIN=() MAYA_BASE=()
bases=()
if [[ -n ${MAYA_LOCATION:-} ]]; then
    bases+=("$MAYA_LOCATION")
fi
bases+=(/usr/autodesk/maya20?? /opt/autodesk/maya20?? "$HOME"/autodesk/maya20??)

for base in "${bases[@]}"; do
    [[ -d $base ]] || continue
    base=${base%/}
    [[ $(basename -- "$base") =~ ^maya([0-9]{4})$ ]] || continue
    ver=${BASH_REMATCH[1]}
    [[ -z ${MAYA_BIN[$ver]:-} ]] || continue
    for cand in "$base/bin/maya" "$base/bin/maya$ver" "$base/bin/maya.bin"; do
        if [[ -x $cand ]]; then
            MAYA_BIN[$ver]=$cand
            MAYA_BASE[$ver]=$base
            break
        fi
    done
done

if [[ ${#MAYA_BIN[@]} -eq 0 ]]; then
    die "No Maya installations found under /usr/autodesk, /opt/autodesk, or \$HOME/autodesk. Set MAYA_LOCATION=/path/to/maya2025 and rerun."
fi
for v in "${REQUESTED_VERSIONS[@]}"; do
    [[ -n ${MAYA_BIN[$v]:-} ]] || die "Requested Maya $v was not found in the detected installations."
done

declare -A REQUESTED=()
for v in "${REQUESTED_VERSIONS[@]}"; do
    REQUESTED[$v]=1
done
mapfile -t versions < <(printf '%s\n' "${!MAYA_BIN[@]}" | sort -rn)

SELECTED=()
for v in "${versions[@]}"; do
    if [[ ${#REQUESTED[@]} -gt 0 ]]; then
        [[ -n ${REQUESTED[$v]:-} ]] || continue
    else
        case " ${VERIFIED_VERSIONS[*]} " in
            *" $v "*) label="Maya $v (verified)"; default=y ;;
            *) label="Maya $v"; default=y ;;
        esac
        ask "Install XWayland wrapper for $label?" "$default" || continue
    fi
    SELECTED+=("$v")
    real=${MAYA_BIN[$v]}
    base=${MAYA_BASE[$v]}
    msg "  Selected Maya $v: $real"
    if [[ $real == "$base/bin/maya.bin" ]]; then
        warn "Maya $v has no launcher at $base/bin/maya or $base/bin/maya$v; using maya.bin directly."
    fi
done

if [[ ${#SELECTED[@]} -eq 0 ]]; then
    die "No Maya version selected; nothing installed. Pass --maya-version VER or answer yes."
fi

if ask "Enable low-latency viewport mode (disables GLX vblank sync)?" y; then
    LOW_LATENCY=1
else
    LOW_LATENCY=0
fi

step "2/5" "Building the GLX preload library"

compiler_hint() {
    cat >&2 <<'EOF'
Install a C compiler and GL/X11 headers, then rerun:
  Debian/Ubuntu: sudo apt install build-essential libglvnd-dev libx11-dev
  Fedora/RHEL:   sudo dnf install gcc glvnd-devel libX11-devel
  Arch:          sudo pacman -S base-devel libglvnd libx11
EOF
}

CC_BIN=${CC:-cc}
if ! command -v "$CC_BIN" >/dev/null 2>&1; then
    err "No C compiler found (${CC_BIN})."
    compiler_hint
    exit 1
fi

LIB_TMP=$TMP_DIR/$LIB_NAME
if ! "$CC_BIN" -shared -fPIC -O2 -Wall -Wextra \
    "$SCRIPT_DIR/maya-xwayland-fix.c" -o "$LIB_TMP" -ldl 2>"$TMP_DIR/build.err"; then
    cat "$TMP_DIR/build.err" >&2
    err "Failed to compile the preload library."
    compiler_hint
    exit 1
fi
[[ -s $LIB_TMP ]] || die "Compiler produced an empty library."
if command -v nm >/dev/null 2>&1; then
    for sym in glXChooseVisual glXChooseFBConfig; do
        nm -D --defined-only "$LIB_TMP" 2>/dev/null | grep -Eq "[[:space:]]${sym}\$" \
            || die "Built library is missing symbol $sym."
    done
fi
msg "  Compiled $LIB_PATH"

mkdir -p -- "$DATA_DIR" "$BACKUP_DIR"
install -m 0644 -- "$LIB_TMP" "$LIB_PATH"
record lib "$LIB_PATH"

step "3/5" "Installing Maya launcher wrappers"

write_wrapper() {
    local ver=$1 real=$2 tmp=$TMP_DIR/wrapper-$1
    {
        printf '#!/bin/sh\n# maya-xwayland-fix wrapper for Maya %s\nLIB=%s\nREAL=%s\n' \
            "$ver" "$(shq "$LIB_PATH")" "$(shq "$real")"
        cat <<'EOF'
if [ "${XDG_SESSION_TYPE:-}" = "wayland" ] || [ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${MAYA_XWAYLAND_FIX_FORCE:-}" ]; then
    if [ -f "$LIB" ]; then
        export LD_PRELOAD="$LIB${LD_PRELOAD:+:$LD_PRELOAD}"
EOF
        if (( LOW_LATENCY )); then
            printf '%s\n' '        export __GL_SYNC_TO_VBLANK="${__GL_SYNC_TO_VBLANK:-0}"'
        fi
        cat <<'EOF'
    else
        printf 'maya-xwayland-fix: warning: %s is missing; launching Maya without the GLX fix\n' "$LIB" >&2
    fi
fi
exec "$REAL" "$@"
EOF
    } > "$tmp"
    chmod 0755 -- "$tmp"
    mv -f -- "$tmp" "$BIN_DIR/maya$ver"
}

mkdir -p -- "$BIN_DIR"
installed_wrappers=0
for v in "${SELECTED[@]}"; do
    target=$BIN_DIR/maya$v
    backup=$BACKUP_DIR/$(basename -- "$target").maya-xwayland-fix-backup
    if [[ -e $target ]] && ! grep -q '^# maya-xwayland-fix wrapper' "$target" 2>/dev/null; then
        if ! ask "Existing wrapper $target found. Overwrite it (a backup will be saved)?" y; then
            warn "Skipping existing file: $target"
            continue
        fi
        cp -p -- "$target" "$backup"
        record wrapper_backup "$target" "$backup"
    fi
    write_wrapper "$v" "${MAYA_BIN[$v]}"
    record wrapper "$target"
    msg "  Installed wrapper: $target"
    installed_wrappers=$((installed_wrappers + 1))
done
if [[ $installed_wrappers -eq 0 ]]; then
    die "No wrappers were installed (existing files were not overwritten)."
fi

step "4/5" "Desktop launchers"

DESK_BASE=()
DESK_SRC=()
DESK_VER=()
declare -A seen_desktop=()
desktop_dirs=("$APPS_DIR")
IFS=: read -r -a xdg_dirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
for d in "${xdg_dirs[@]}"; do
    if [[ -n $d ]]; then
        desktop_dirs+=("${d%/}/applications")
    fi
done

for dir in "${desktop_dirs[@]}"; do
    [[ -d $dir ]] || continue
    for file in "$dir"/*.desktop; do
        [[ -f $file ]] || continue
        base_name=$(basename -- "$file")
        if [[ -n ${seen_desktop[$base_name]:-} ]]; then
            continue
        fi
        seen_desktop[$base_name]=1
        grep -qi 'maya' "$file" 2>/dev/null || continue
        for v in "${SELECTED[@]}"; do
            if desktop_matches_maya "$file" "$v"; then
                DESK_BASE+=("$base_name")
                DESK_SRC+=("$file")
                DESK_VER+=("$v")
                break
            fi
        done
    done
done

install_desktop_override() {
    local base=$1 src=$2 ver=$3
    local maya_base=${MAYA_BASE[$ver]}
    local real=${MAYA_BIN[$ver]}
    local wrapper=$BIN_DIR/maya$ver
    local target=$APPS_DIR/$base
    local backup=$BACKUP_DIR/$base.maya-xwayland-fix-backup
    local tmp=$TMP_DIR/desktop-$base
    local found=0 line key value

    mkdir -p -- "$APPS_DIR"
    if [[ -f $target ]] && ! grep -q '^# Installed by maya-xwayland-fix' "$target" 2>/dev/null; then
        cp -p -- "$target" "$backup"
    fi
    if [[ -f $target && -f $backup ]] && grep -q '^# Installed by maya-xwayland-fix' "$target" 2>/dev/null; then
        src=$backup
    fi

    : > "$tmp"
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line == '# Installed by maya-xwayland-fix' ]]; then
            continue
        elif [[ $line =~ ^(Exec(\[[^]]+\])?[[:space:]]*=)(.*)$ ]]; then
            key=${BASH_REMATCH[1]}
            value=$(rewrite_exec "${BASH_REMATCH[3]}" "$maya_base" "$ver" "$real" "$wrapper" || true)
            printf '%s%s\n' "$key" "$value" >> "$tmp"
            found=1
        else
            printf '%s\n' "$line" >> "$tmp"
        fi
    done < "$src"

    if [[ $found -eq 0 ]]; then
        warn "Desktop entry $base has no Exec= line; skipping."
        rm -f -- "$tmp"
        return 1
    fi
    printf '# Installed by maya-xwayland-fix\n' >> "$tmp"
    chmod 0644 -- "$tmp"
    mv -f -- "$tmp" "$target"
    record desktop "$target"
    if [[ -f $backup ]]; then
        record desktop_backup "$target" "$backup"
    fi
    msg "  Overrode desktop launcher: $base (Maya $ver)"
}

install_desktop_new() {
    local ver=$1
    local base=${MAYA_BASE[$ver]}
    local wrapper=$BIN_DIR/maya$ver
    local name=maya${ver}-xwayland.desktop
    local target=$APPS_DIR/$name
    local backup=$BACKUP_DIR/$name.maya-xwayland-fix-backup
    local tmp=$TMP_DIR/desktop-new-$ver
    local icon="" cand

    mkdir -p -- "$APPS_DIR"
    if [[ -f $target ]] && ! grep -q '^# Installed by maya-xwayland-fix' "$target" 2>/dev/null; then
        cp -p -- "$target" "$backup"
    fi
    for cand in "$base/desktop/Maya.png" "$base/icons/hsMaya.png" "$base/icons/Maya.png"; do
        if [[ -f $cand ]]; then
            icon=$cand
            break
        fi
    done
    {
        printf '[Desktop Entry]\n# Installed by maya-xwayland-fix\n'
        printf 'Type=Application\n'
        printf 'Name=Autodesk Maya %s (XWayland GLX fix)\n' "$ver"
        printf 'Comment=Run Autodesk Maya %s with the XWayland GLX workaround\n' "$ver"
        printf 'Exec=%s\n' "$(dq "$wrapper")"
        if [[ -n $icon ]]; then
            printf 'Icon=%s\n' "$icon"
        fi
        printf 'Terminal=false\nCategories=Graphics;3DGraphics;\nStartupNotify=true\n'
    } > "$tmp"
    chmod 0644 -- "$tmp"
    mv -f -- "$tmp" "$target"
    record desktop "$target"
    if [[ -f $backup ]]; then
        record desktop_backup "$target" "$backup"
    fi
    msg "  Created desktop launcher: $name"
}

desktop_changed=0
if [[ ${#DESK_BASE[@]} -gt 0 ]]; then
    msg "Found desktop launcher(s) for the selected Maya version(s):"
    for i in "${!DESK_BASE[@]}"; do
        msg "  - ${DESK_BASE[$i]} (${DESK_SRC[$i]})"
    done
    do_desktop=0
    if [[ $FORCE_DESKTOP != no ]]; then
        if [[ $FORCE_DESKTOP == yes ]] || ask "Override these desktop launcher(s) to use the wrapper (backups kept)?" y; then
            do_desktop=1
        fi
    fi
    if [[ $do_desktop -eq 1 ]]; then
        for i in "${!DESK_BASE[@]}"; do
            if install_desktop_override "${DESK_BASE[$i]}" "${DESK_SRC[$i]}" "${DESK_VER[$i]}"; then
                desktop_changed=1
            fi
        done
    else
        msg "  Desktop launchers left unchanged."
    fi
else
    if [[ $FORCE_DESKTOP == no ]]; then
        msg "  Desktop launcher changes skipped."
    elif [[ $FORCE_DESKTOP == yes ]] || ask "No matching desktop launcher found. Create an application menu entry for Maya?" y; then
        for v in "${SELECTED[@]}"; do
            install_desktop_new "$v"
            desktop_changed=1
        done
    else
        msg "  No desktop launcher created."
    fi
fi
if (( desktop_changed )); then
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    fi
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        kbuildsycoca6 >/dev/null 2>&1 || true
    elif command -v kbuildsycoca5 >/dev/null 2>&1; then
        kbuildsycoca5 >/dev/null 2>&1 || true
    fi
fi

step "5/5" "Shell PATH"

case ${SHELL:-} in
    */zsh) default_profile=$HOME/.zshrc ;;
    */bash) default_profile=$HOME/.bashrc ;;
    *) default_profile=$HOME/.profile ;;
esac
PROFILE_FILE=${MAYA_XWAYLAND_FIX_PROFILE:-$default_profile}
PATH_OK=0
ADDED_PATH=0
if [[ :$PATH: == *":$BIN_DIR:"* ]]; then
    msg "  $BIN_DIR is already in PATH."
    PATH_OK=1
else
    do_path=0
    if [[ $FORCE_PATH == yes ]]; then
        do_path=1
    elif [[ $FORCE_PATH == no ]]; then
        do_path=0
    elif ask "$BIN_DIR is not in PATH. Add it to $PROFILE_FILE?" y; then
        do_path=1
    fi
    if [[ $do_path -eq 1 ]]; then
        mkdir -p -- "$(dirname -- "$PROFILE_FILE")"
        if grep -qF '# >>> maya-xwayland-fix >>>' "$PROFILE_FILE" 2>/dev/null; then
            msg "  PATH block already present in $PROFILE_FILE."
        else
            if [[ -s $PROFILE_FILE ]] && [[ -n $(tail -c 1 -- "$PROFILE_FILE") ]]; then
                printf '\n' >> "$PROFILE_FILE"
            fi
            {
                printf '# >>> maya-xwayland-fix >>>\n'
                printf 'case ":$PATH:" in\n'
                printf '    *:%s:*) ;;\n' "$(shq "$BIN_DIR")"
                printf '    *) export PATH=%s:"$PATH" ;;\n' "$(shq "$BIN_DIR")"
                printf 'esac\n'
                printf '# <<< maya-xwayland-fix <<<\n'
            } >> "$PROFILE_FILE"
            msg "  Added $BIN_DIR to PATH in $PROFILE_FILE."
            ADDED_PATH=1
        fi
        PATH_OK=1
        record pathblock "$PROFILE_FILE"
    else
        msg "  Left PATH unchanged."
    fi
fi

if [[ -f $MANIFEST ]]; then
    cat "$MANIFEST_TMP" "$MANIFEST" | awk -F'\t' '!seen[$1 FS $2]++' > "$TMP_DIR/manifest.merged"
else
    cp -- "$MANIFEST_TMP" "$TMP_DIR/manifest.merged"
fi
chmod 0644 -- "$TMP_DIR/manifest.merged"
mv -f -- "$TMP_DIR/manifest.merged" "$MANIFEST"

printf '\n%sInstallation complete.%s\n' "$G" "$N"
msg "  Preload library: $LIB_PATH"
for v in "${SELECTED[@]}"; do
    msg "  Wrapper:         $BIN_DIR/maya$v -> ${MAYA_BIN[$v]}"
done
if (( LOW_LATENCY )); then
    msg "  Low-latency mode: enabled (disables GLX vblank sync)"
else
    msg "  Low-latency mode: disabled"
fi
printf '\nRun Maya with: %s or just launch from desktop normally.\n' "$BIN_DIR/maya${SELECTED[0]}"
if [[ $PATH_OK -eq 0 ]]; then
    printf 'Note: %s is not in your PATH. Add it with:\n' "$BIN_DIR"
    printf '  export PATH=%s:"$PATH"\n' "$(shq "$BIN_DIR")"
elif [[ $ADDED_PATH -eq 1 ]]; then
    printf 'Open a new terminal or source %s to use the short "maya%s" command.\n' "$PROFILE_FILE" "${SELECTED[0]}"
fi
msg "The wrapper only activates the GLX preload in Wayland sessions; set MAYA_XWAYLAND_FIX_FORCE=1 to force it elsewhere."
