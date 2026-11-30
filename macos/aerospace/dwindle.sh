#!/bin/bash
# AeroSpace on-window-detected callback: dwindle ("snail") tiling, like Hyprland
# on a wide screen, always in the same order:
#   window 2 to the right of 1, 3 below 2, 4 to the right of 3, 5 below 4...
#
# 1. Keep the workspace root side by side (h_tiles). When windows close, AeroSpace
#    can flatten the tree and turn the root vertical; nested containers always get
#    the opposite orientation of their parent, so a side-by-side root restores the
#    order at every level.
# 2. AeroSpace puts a new tiling window right after the previously focused window,
#    in the same container (AeroSpace 0.21.3, unbindAndGetBindingDataForNewTilingWindow:
#    index = mruWindow.ownIndex + 1). From the 3rd tiled window on a workspace, join
#    the new window with that neighbour: join-with makes a container of the opposite
#    orientation, so every new window turns the split by 90 degrees.

A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
wid=${AEROSPACE_WINDOW_ID:-}
[ -n "$wid" ] || exit 0

window_info() {
	"$A" list-windows --all --format '%{window-id}|%{workspace}|%{window-layout}' | grep "^$wid|"
}

line=$(window_info) || exit 0
ws=${line#*|}
ws=${ws%%|*}
[ "${line##*|}" = floating ] && exit 0

"$A" layout --workspace "$ws" --root h_tiles

tiled=$("$A" list-windows --workspace "$ws" --format '%{window-layout}' | grep -vc floating)
[ "$tiled" -ge 3 ] || exit 0

# The root change above can turn the new window's parent, so read it again
line=$(window_info) || exit 0
case ${line##*|} in
	h_tiles) "$A" join-with --window-id "$wid" left ;;
	v_tiles) "$A" join-with --window-id "$wid" up ;;
esac
