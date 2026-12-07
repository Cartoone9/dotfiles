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
# 3. If the workspace was in AeroSpace fullscreen mode (Cmd+F), keep fullscreen
#    active and transfer focus and fullscreen to the new tiling window instead of
#    exiting fullscreen (matching Hyprland's on_focus_under_fullscreen = 1).

A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
FS_DIR=/tmp/aerospace-fs
wid=${AEROSPACE_WINDOW_ID:-}
[ -n "$wid" ] || exit 0

ws=${AEROSPACE_WORKSPACE:-}
fmt='%{window-id}|%{workspace}|%{window-layout}|%{workspace-root-container-layout}|%{window-is-fullscreen}|%{workspace-is-focused}'
if [ -n "$ws" ]; then
	list=$("$A" list-windows --workspace "$ws" --format "$fmt" 2>/dev/null) || exit 0
else
	list=$("$A" list-windows --all --format "$fmt" 2>/dev/null) || exit 0
fi

# Read the new window's workspace, layout, root layout, and focus state in one pass.
win_layout=
root_layout=
ws_focused=
while IFS='|' read -r id w layout root _ focused; do
	if [ "$id" = "$wid" ]; then
		ws=$w
		win_layout=$layout
		root_layout=$root
		ws_focused=$focused
		break
	fi
done <<<"$list"

[ -n "$win_layout" ] && [ "$win_layout" != floating ] || exit 0

ws_key=${ws//[^a-zA-Z0-9._-]/_}
fs_file="$FS_DIR/$ws_key"

fs_state=
fs_wid=
fs_cleared_by=
fs_ts=
if [ "$ws_focused" = true ] && [ -r "$fs_file" ]; then
	IFS=' ' read -r fs_state fs_wid fs_cleared_by fs_ts <"$fs_file"
fi

# Count tiled windows on this workspace and check fullscreen state without another IPC call.
tiled=0
other_fs=0
fs_wid_present=0
while IFS='|' read -r id w layout _ is_fs _; do
	if [ "$w" = "$ws" ] && [ "$layout" != floating ]; then
		tiled=$((tiled + 1))
		if [ "$id" != "$wid" ]; then
			[ "$is_fs" = true ] && other_fs=1
			[ -n "$fs_wid" ] && [ "$id" = "$fs_wid" ] && fs_wid_present=1
		fi
	fi
done <<<"$list"

want_fs=0
if [ "$ws_focused" = true ]; then
	if [ "$other_fs" = 1 ]; then
		want_fs=1
	elif [ "$fs_wid_present" = 1 ]; then
		case $fs_state in
			active)
				want_fs=1
				;;
			cleared)
				if [ "$fs_cleared_by" = "$wid" ] && [ -n "$fs_ts" ]; then
					now=$(date +%s)
					if [ $((now - fs_ts)) -le 2 ]; then
						want_fs=1
					else
						rm -f "$fs_file"
					fi
				else
					rm -f "$fs_file"
				fi
				;;
		esac
	elif [ -n "$fs_wid" ] && [ "$fs_wid" != "$wid" ]; then
		# Previous fullscreen window is no longer tiled on this workspace.
		rm -f "$fs_file"
	fi
fi

if [ "$root_layout" != h_tiles ]; then
	"$A" layout --workspace "$ws" --root h_tiles
	if [ "$tiled" -ge 3 ]; then
		# The root change above can turn the new window's parent, so read it again.
		win_layout=
		while IFS='|' read -r id layout; do
			if [ "$id" = "$wid" ]; then
				win_layout=$layout
				break
			fi
		done < <("$A" list-windows --workspace "$ws" --format '%{window-id}|%{window-layout}' 2>/dev/null)
	fi
fi

join_cmd=
if [ "$tiled" -ge 3 ]; then
	case $win_layout in
		h_tiles) join_cmd="join-with --window-id $wid left" ;;
		v_tiles) join_cmd="join-with --window-id $wid up" ;;
	esac
fi

if [ "$want_fs" = 1 ]; then
	fs_cmd="focus --window-id $wid && fullscreen on --window-id $wid && run-callback on-focus-changed"
	if [ -n "$join_cmd" ]; then
		"$A" eval "$join_cmd; $fs_cmd"
	else
		"$A" eval "$fs_cmd"
	fi
	[ -d "$FS_DIR" ] || mkdir -p "$FS_DIR"
	tmp="$FS_DIR/.$ws_key.$$"
	printf 'active %s\n' "$wid" >"$tmp" && mv -f "$tmp" "$fs_file"
elif [ -n "$join_cmd" ]; then
	# shellcheck disable=SC2086
	"$A" $join_cmd
fi
