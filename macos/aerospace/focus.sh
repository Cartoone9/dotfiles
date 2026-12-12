#!/bin/bash
# Focus helper for fullscreen and floating windows (Cmd+H/J/K/L, Ctrl+Option+H/J/K/L,
# and Cmd+Tab / Cmd+Shift+Tab):
# - Preserves workspace full mode (Cmd+F) when moving focus between tiled windows
#   (like Hyprland's misc:on_focus_under_fullscreen = 1).
# - Keeps floating ("hover") windows floating (never setting window-is-fullscreen)
#   while keeping the fullscreen tiled window underneath intact.
# - Restores fullscreen when leaving a floating window back onto a tiled window.
#
# Usage: focus.sh left|down|up|right|dfs-next|dfs-prev
A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
dir=$1

# Fast path for directional focus on a normal (non-floating, non-fullscreen) tiled window.
if [ "$dir" != dfs-next ] && [ "$dir" != dfs-prev ]; then
	"$A" eval "test-not %{window-layout} = floating && focus $dir --fail-if-fullscreen" 2>/dev/null && exit 0
fi

info=$("$A" list-windows --focused --format '%{window-id}|%{window-layout}|%{window-is-fullscreen}|%{workspace}' 2>/dev/null)
[ -n "$info" ] || exit 0
IFS='|' read -r cur_wid cur_layout cur_fs ws <<<"$info"
[ -n "$ws" ] && [ -n "$cur_wid" ] || exit 0

list=$("$A" list-windows --workspace "$ws" --format '%{window-id}|%{window-layout}|%{window-is-fullscreen}' 2>/dev/null) || exit 0

fs_wid=
wids=()
layouts=()
cur_idx=-1
idx=0
while IFS='|' read -r id layout is_fs; do
	[ -n "$id" ] || continue
	wids+=("$id")
	layouts+=("$layout")
	[ "$id" = "$cur_wid" ] && cur_idx=$idx
	if [ "$layout" != floating ] && [ "$layout" != macos_native_fullscreen ] && [ "$is_fs" = true ]; then
		fs_wid=$id
	fi
	idx=$((idx + 1))
done <<<"$list"

# Clear stale isFullscreen on a floating window if it ever occurred.
if [ "$cur_layout" = floating ] && [ "$cur_fs" = true ]; then
	"$A" fullscreen off --window-id "$cur_wid" 2>/dev/null || true
fi

count=${#wids[@]}
[ "$count" -gt 1 ] || exit 0

if [ "$dir" = dfs-next ] || [ "$dir" = dfs-prev ]; then
	[ "$cur_idx" -ge 0 ] || exit 0
	if [ "$dir" = dfs-next ]; then
		next_idx=$(((cur_idx + 1) % count))
	else
		next_idx=$(((cur_idx - 1 + count) % count))
	fi
	next_wid=${wids[$next_idx]}
	next_layout=${layouts[$next_idx]}

	if [ -n "$fs_wid" ]; then
		if [ "$next_layout" = floating ]; then
			# Keep the tiled window fullscreen underneath and focus the hover window
			# directly by ID so AeroSpace never runs makeFloatingWindowsSeenAsTiling.
			"$A" eval "focus --window-id $fs_wid && fullscreen on --window-id $fs_wid && focus --window-id $next_wid && run-callback on-focus-changed"
		else
			"$A" eval "focus --window-id $next_wid && fullscreen on --window-id $next_wid && run-callback on-focus-changed"
		fi
	else
		"$A" eval "focus --window-id $next_wid && run-callback on-focus-changed"
	fi
	exit 0
fi

# Directional focus (left|down|up|right)
if [ -z "$fs_wid" ]; then
	"$A" focus "$dir" 2>/dev/null || true
	exit 0
fi

case $dir in
	down | right) cycle=dfs-next ;;
	*) cycle=dfs-prev ;;
esac

out=$("$A" eval "(focus $dir --boundaries-action fail || focus $cycle --boundaries-action wrap-around-the-workspace) && ((test %{window-layout} = floating && echo -- FLOAT:%{window-id}) || (fullscreen on && echo -- TILED:%{window-id})) && run-callback on-focus-changed" 2>/dev/null) || exit 0

# If directional focus landed on a floating window, re-assert the underlying tiled
# window's fullscreen state and focus the floating window directly by ID.
if [[ $out == FLOAT:* ]]; then
	new_wid=${out#FLOAT:}
	new_wid=${new_wid%%$'\n'*}
	if [ -n "$new_wid" ]; then
		"$A" eval "focus --window-id $fs_wid && fullscreen on --window-id $fs_wid && focus --window-id $new_wid && run-callback on-focus-changed"
	fi
fi
