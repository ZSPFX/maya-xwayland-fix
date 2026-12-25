#!/usr/bin/env bash
# Uninstaller for the Maya XWayland GLX fix.
set -euo pipefail

DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}
DATA_DIR=${MAYA_XWAYLAND_FIX_DATA_DIR:-$DATA_HOME/maya-xwayland-fix}
MANIFEST=$DATA_DIR/install.manifest
ASSUME_YES=0

warn() { printf 'Warning: %s\n' "$*" >&2; }
err() { printf 'Error: %s\n' "$*" >&2; }

usage() {
    cat <<'EOF'
Usage: uninstall.sh [--yes]

Remove files installed by install.sh, restoring backed-up wrappers and
desktop launchers.
EOF
}

while (( $# )); do
    case "$1" in
        -y|--yes) ASSUME_YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) err "Unknown option: $1 (try --help)"; exit 2 ;;
    esac
    shift
done

if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    err "Run this uninstaller as your normal user, not root."
    exit 1
fi

if [[ ! -f $MANIFEST ]]; then
    printf 'No maya-xwayland-fix installation found (%s missing).\n' "$MANIFEST"
    exit 0
fi

if (( ! ASSUME_YES )); then
    printf 'Remove maya-xwayland-fix installation from %s? [y/N] ' "$DATA_DIR"
    if ! IFS= read -r answer; then
        printf '\n'
        answer=""
    fi
    answer=${answer//[[:space:]]/}
    case "${answer,,}" in
        y|yes) ;;
        *) printf 'Aborted.\n'; exit 0 ;;
    esac
fi

LIBS=()
WRAPPERS=()
DESKTOPS=()
BACKUPS=()
PATHBLOCKS=()

while IFS=$'\t' read -r kind p1 p2 || [[ -n ${kind:-} ]]; do
    kind=${kind:-}
    [[ -n $kind ]] || continue
    p1=${p1:-}
    p2=${p2:-}
    case "$kind" in
        lib) LIBS+=("$p1") ;;
        wrapper) WRAPPERS+=("$p1") ;;
        desktop) DESKTOPS+=("$p1") ;;
        wrapper_backup|desktop_backup) BACKUPS+=("$kind"$'\t'"$p1"$'\t'"$p2") ;;
        pathblock) PATHBLOCKS+=("$p1") ;;
        *) warn "Unknown manifest entry ignored: $kind" ;;
    esac
done < "$MANIFEST"

remove_marked() {
    local target=$1 marker=$2 label=$3
    [[ -e $target ]] || return 0
    if grep -q "$marker" "$target" 2>/dev/null; then
        rm -f -- "$target"
        printf 'Removed %s: %s\n' "$label" "$target"
    else
        warn "$label was modified or replaced; leaving it: $target"
    fi
}

restore_backup() {
    local target=$1 backup=$2 marker=$3 label=$4
    [[ -f $backup ]] || return 0
    if [[ -e $target ]] && ! grep -q "$marker" "$target" 2>/dev/null; then
        warn "Keeping backup for modified $label: $target (backup: $backup)"
        return 0
    fi
    mkdir -p -- "$(dirname -- "$target")"
    cp -p -- "$backup" "$target"
    rm -f -- "$backup"
    printf 'Restored %s: %s\n' "$label" "$target"
}

for target in "${WRAPPERS[@]}"; do
    remove_marked "$target" '^# maya-xwayland-fix wrapper' wrapper
done
for target in "${DESKTOPS[@]}"; do
    remove_marked "$target" '^# Installed by maya-xwayland-fix' 'desktop launcher'
done

for entry in "${BACKUPS[@]}"; do
    IFS=$'\t' read -r kind target backup <<< "$entry"
    case "$kind" in
        wrapper_backup)
            restore_backup "$target" "$backup" '^# maya-xwayland-fix wrapper' wrapper
            ;;
        desktop_backup)
            restore_backup "$target" "$backup" '^# Installed by maya-xwayland-fix' 'desktop launcher'
            ;;
    esac
done

for file in "${LIBS[@]}"; do
    if [[ -f $file && $(dirname -- "$file") == "$DATA_DIR" ]]; then
        rm -f -- "$file"
        printf 'Removed library: %s\n' "$file"
    elif [[ -e $file ]]; then
        warn "Library is outside the install directory; leaving it: $file"
    fi
done

seen_pathblocks="|"
for file in "${PATHBLOCKS[@]}"; do
    case "$seen_pathblocks" in
        *"|$file|"*) continue ;;
    esac
    seen_pathblocks+="$file|"
    if [[ -f $file ]] && grep -qF '# >>> maya-xwayland-fix >>>' "$file" 2>/dev/null; then
        tmp=$(mktemp "$file.XXXXXX")
        if awk '
            /^# >>> maya-xwayland-fix >>>$/ { skip = 1; next }
            /^# <<< maya-xwayland-fix <<<$/ { skip = 0; next }
            !skip { print }
        ' "$file" > "$tmp"; then
            cat -- "$tmp" > "$file"
            printf 'Removed PATH block from: %s\n' "$file"
        else
            warn "Failed to update shell profile: $file"
        fi
        rm -f -- "$tmp"
    fi
done

rm -f -- "$MANIFEST"
rmdir -- "$DATA_DIR/backups" 2>/dev/null || true
rmdir -- "$DATA_DIR" 2>/dev/null || true
printf 'Uninstall complete.\n'
