#!/bin/bash
# Set the active border color from the focused window state:
# - fullscreen: Monokai purple (0xffae81ff) as a clue that other windows may be behind
# - floating:   cyan (0xff00ffff; Monokai cyan: 0xff66d9ef)
# - tiled:      Monokai pink (0xfff92672)
# Called from AeroSpace's on-focus-changed, layout floating/tiling and fullscreen bindings,
# and focus.sh.

A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
B=$HOME/.local/bin/borders

info=$("$A" list-windows --focused --format '%{window-is-fullscreen}|%{window-layout}' 2>/dev/null)
case $info in
	true\|*) "$B" active_color=0xffae81ff ;;
	*\|floating) "$B" active_color=0xff00ffff ;;
	*) "$B" active_color=0xfff92672 ;;
esac
