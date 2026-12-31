#!/usr/bin/env bash
# Yoran-Dotfiles setup
#   ./setup.sh           back up your files, then install the dotfiles
#   ./setup.sh revert    undo the most recent install
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUPS="$HOME/.local/share/yoran-dotfiles/backups"

# Everything the installer touches (relative to your home folder)
TARGETS=(
    .config/hypr
    .config/waybar
    .config/quickshell
    .local/bin/qs-toggle
)

# Copies $1/<target> to $2/<target>, if it exists
copy_target() {
    local from="$1/$3" to="$2/$3"
    [[ -e "$from" ]] || return 0
    mkdir -p "$(dirname "$to")"
    cp -a "$from" "$to"
}

backup() {
    local dir
    dir="$BACKUPS/$(date +%Y%m%d-%H%M%S-%N)"
    mkdir -p "$dir"
    for target in "${TARGETS[@]}"; do
        copy_target "$HOME" "$dir" "$target"
    done
    echo "Backup saved to $dir"
}

install_dotfiles() {
    # Symlinked configs can't be backed up safely by copying, so stop early
    for target in "${TARGETS[@]}"; do
        if [[ -L "$HOME/$target" ]]; then
            echo "~/$target is a symlink. Move it aside first, then run this again." >&2
            exit 1
        fi
    done

    backup

    for name in hypr waybar quickshell; do
        mkdir -p "$HOME/.config/$name"
        cp -a "$REPO/$name/." "$HOME/.config/$name/"
    done

    # Waybar would load an old "config" file instead of config.jsonc
    rm -f "$HOME/.config/waybar/config"

    chmod +x "$HOME/.config/waybar/scripts/hub.py"

    # The Super key runs this script to open the launcher
    mkdir -p "$HOME/.local/bin"
    printf '#!/bin/sh\nexec qs ipc call launcher toggle\n' > "$HOME/.local/bin/qs-toggle"
    chmod +x "$HOME/.local/bin/qs-toggle"

    for cmd in hyprctl waybar qs kitty rofi python3 playerctl; do
        command -v "$cmd" > /dev/null || echo "Warning: '$cmd' is not installed"
    done

    echo "Done. Log out and back in to apply everything."
    echo "To undo: ./setup.sh revert"
}

revert() {
    local latest
    latest="$(find "$BACKUPS" -mindepth 1 -maxdepth 1 -type d ! -name '*.reverted' 2> /dev/null | sort | tail -n 1)"
    if [[ -z "$latest" ]]; then
        echo "No backup to restore." >&2
        exit 1
    fi

    for target in "${TARGETS[@]}"; do
        # Keep the current files too, in case you edited them after installing
        copy_target "$HOME" "$latest/replaced" "$target"
        rm -rf "${HOME:?}/$target"
        copy_target "$latest" "$HOME" "$target"
    done

    mv "$latest" "$latest.reverted"
    echo "Restored. The files that were replaced are in $latest.reverted/replaced"
}

case "${1:-install}" in
    install) install_dotfiles ;;
    revert)  revert ;;
    *)       echo "Usage: $0 [install|revert]" >&2; exit 1 ;;
esac