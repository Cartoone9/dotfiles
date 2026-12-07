#!/bin/bash
# Set the active border color from the focused window state:
# - fullscreen: Monokai purple (0xffae81ff) as a clue that other windows may be behind
# - floating:   cyan (0xff00ffff; Monokai cyan: 0xff66d9ef)
# - tiled:      Monokai pink (0xfff92672)
# Also tracks per-workspace fullscreen state in /tmp/aerospace-fs so dwindle.sh
# can keep fullscreen active when a new tiling window opens (AeroSpace exits
# fullscreen on focus change before async on-window-detected scripts run).
# Called from AeroSpace's on-focus-changed, layout floating/tiling, and fullscreen bindings.

A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
B=$HOME/.local/bin/borders
CACHE=/tmp/aerospace-border-color
FS_DIR=/tmp/aerospace-fs

info=$("$A" list-windows --focused --format '%{window-is-fullscreen}|%{window-layout}|%{workspace}|%{window-id}' 2>/dev/null)
IFS='|' read -r is_fs layout ws wid <<<"$info"

if [ -n "$ws" ] && [ -n "$wid" ]; then
	ws_key=${ws//[^a-zA-Z0-9._-]/_}
	fs_file="$FS_DIR/$ws_key"
	if [ "$is_fs" = true ]; then
		prev_state=
		prev_wid=
		[ -r "$fs_file" ] && IFS=' ' read -r prev_state prev_wid _ <"$fs_file"
		if [ "$prev_state" != active ] || [ "$prev_wid" != "$wid" ]; then
			[ -d "$FS_DIR" ] || mkdir -p "$FS_DIR"
			tmp="$FS_DIR/.$ws_key.$$"
			printf 'active %s\n' "$wid" >"$tmp" && mv -f "$tmp" "$fs_file"
		fi
	elif [ -r "$fs_file" ]; then
		IFS=' ' read -r prev_state prev_wid prev_by _ <"$fs_file"
		if [ "$layout" = floating ]; then
			# Floating windows over a fullscreen window do not exit fullscreen;
			# only clear if the fullscreen window itself became floating.
			[ "$prev_wid" = "$wid" ] && rm -f "$fs_file"
		elif [ "$prev_state" = active ]; then
			if [ "$prev_wid" = "$wid" ]; then
				rm -f "$fs_file"
			else
				# Keep a short grace record in case focus moved to a newly opened
				# window before dwindle.sh runs.
				tmp="$FS_DIR/.$ws_key.$$"
				printf 'cleared %s %s %s\n' "$prev_wid" "$wid" "$(date +%s)" >"$tmp" && mv -f "$tmp" "$fs_file"
			fi
		elif [ "$prev_state" = cleared ] && [ "$prev_by" != "$wid" ]; then
			rm -f "$fs_file"
		fi
	fi
fi

case "$is_fs|$layout" in
	true\|*) color=0xffae81ff ;;
	*\|floating) color=0xff00ffff ;;
	*) color=0xfff92672 ;;
esac

prev=
[ -r "$CACHE" ] && IFS= read -r prev <"$CACHE"
[ "$color" = "$prev" ] && exit 0

printf '%s\n' "$color" >"$CACHE"
"$B" "active_color=$color"
