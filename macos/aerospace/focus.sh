#!/bin/bash
# The focus keys (Cmd+H/J/K/L and Ctrl+Option+H/J/K/L), like Hyprland with
# misc:on_focus_under_fullscreen = 1: when the focused window is fullscreen, the next
# window takes the fullscreen. AeroSpace's own focus ends the fullscreen instead.
#
# Usage: focus.sh left|down|up|right
A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
dir=$1

# Not fullscreen: a plain focus. --fail-if-fullscreen makes it fail only on a
# fullscreen window (with no window in that direction it does nothing and succeeds).
"$A" focus "$dir" --fail-if-fullscreen 2>/dev/null && exit 0

# Fullscreen: the window in that direction, else the next (J, L) or previous (K, H)
# window of the workspace, so J/K also work when the windows are side by side.
case $dir in
	down | right) cycle=dfs-next ;;
	*) cycle=dfs-prev ;;
esac
"$A" focus "$dir" --boundaries-action fail 2>/dev/null ||
	"$A" focus "$cycle" --boundaries-action wrap-around-the-workspace 2>/dev/null ||
	exit 0
"$A" fullscreen on
"${0%/*}/border-color.sh"
