#!/bin/bash
# Set the active border color from the focused window state:
# - fullscreen: Monokai purple (0xffae81ff) as a clue that other windows may be behind
# - floating:   cyan (0xff00ffff; Monokai cyan: 0xff66d9ef)
# - tiled:      Monokai pink (0xfff92672)
# Called from AeroSpace's on-focus-changed, layout floating/tiling, and fullscreen bindings.

A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
B=$HOME/.local/bin/borders
CACHE=/tmp/aerospace-border-color

info=$("$A" list-windows --focused --format '%{window-is-fullscreen}|%{window-layout}' 2>/dev/null)
case $info in
	true\|*) color=0xffae81ff ;;
	*\|floating) color=0xff00ffff ;;
	*) color=0xfff92672 ;;
esac

prev=
[ -r "$CACHE" ] && IFS= read -r prev <"$CACHE"
[ "$color" = "$prev" ] && exit 0

printf '%s\n' "$color" >"$CACHE"
"$B" "active_color=$color"
