#!/bin/bash
# Set the active border color from the focused window state:
# - macos_native_fullscreen: transparent (0x00000000) so native fullscreen shows no border
# - floating:                cyan (0xff00ffff; Monokai cyan: 0xff66d9ef)
# - fullscreen (AeroSpace):  Monokai purple (0xffae81ff) as a clue that other windows may be behind
# - tiled:                   Monokai pink (0xfff92672)
# Also:
# - Tracks per-workspace fullscreen state in /tmp/aerospace-fs so dwindle.sh keeps
#   fullscreen active when a new tiling window opens.
# - Restores floating windows recorded in /tmp/aerospace-fs-float when they exit
#   AeroSpace Cmd+F full mode.
# - Tracks floating windows entering macos_native_fullscreen in /tmp/aerospace-native-float
#   and restores them to floating on exit (workaround for AeroSpace #878).
# Called from AeroSpace's on-focus-changed, layout floating/tiling, fullscreen, and
# Hammerspoon's space watcher.

A=/opt/homebrew/bin/aerospace # GUI apps do not have Homebrew in their PATH
B=$HOME/.local/bin/borders
HS=/opt/homebrew/bin/hs
CACHE=/tmp/aerospace-border-color
FS_DIR=/tmp/aerospace-fs
FLOAT_DIR=/tmp/aerospace-fs-float
NATIVE_FLOAT_DIR=/tmp/aerospace-native-float
UNMANAGED_FS_DIR=/tmp/aerospace-unmanaged-fs
ax_wid=${1:-}

set_border_color() {
	local color=$1 prev=
	[ -r "$CACHE" ] && IFS= read -r prev <"$CACHE"
	if [ "$color" != "$prev" ]; then
		printf '%s\n' "$color" >"$CACHE"
		"$B" "active_color=$color"
	fi
}

info=$("$A" list-windows --focused --format '%{window-is-fullscreen}|%{window-layout}|%{workspace}|%{window-id}|%{app-bundle-id}' 2>/dev/null)
if [ -z "$info" ]; then
	# Native macOS fullscreen windows do not belong to an AeroSpace workspace, so
	# %{workspace} fails to expand. Query again without %{workspace}.
	info=$("$A" list-windows --focused --format '%{window-is-fullscreen}|%{window-layout}||%{window-id}|%{app-bundle-id}' 2>/dev/null)
fi
IFS='|' read -r is_fs layout ws wid app_id <<<"$info"

# If Hammerspoon passed the real macOS focused window ID and it differs from
# AeroSpace's focused window, check whether AeroSpace manages that window at all.
# Unmanaged windows (e.g. menubar/accessory apps like Tailscale) float by default
# (cyan border) unless toggled into Hammerspoon full mode (purple border).
if [ -n "$ax_wid" ] && [ "$ax_wid" != "$wid" ]; then
	managed_match=
	all_info=$("$A" list-windows --all --format '%{window-is-fullscreen}|%{window-layout}|%{workspace}|%{window-id}|%{app-bundle-id}' 2>/dev/null)
	while IFS='|' read -r m_fs m_layout m_ws m_wid m_app; do
		if [ "$m_wid" = "$ax_wid" ]; then
			managed_match="$m_fs|$m_layout|$m_ws|$m_wid|$m_app"
			break
		fi
	done <<<"$all_info"
	if [ -n "$managed_match" ]; then
		IFS='|' read -r is_fs layout ws wid app_id <<<"$managed_match"
	else
		if [ -r "$UNMANAGED_FS_DIR/$ax_wid" ]; then
			set_border_color 0xffae81ff
		else
			set_border_color 0xff00ffff
		fi
		exit 0
	fi
fi

# Workaround for AeroSpace #878: floating windows turn into tiled windows when they
# exit macos_native_fullscreen. Track floating windows across native fullscreen and
# restore floating layout (and saved frame) on exit.
if [ -n "$wid" ]; then
	nf_file="$NATIVE_FLOAT_DIR/$wid"
	if [ "$layout" = floating ]; then
		if [ ! -r "$nf_file" ]; then
			[ -d "$NATIVE_FLOAT_DIR" ] || mkdir -p "$NATIVE_FLOAT_DIR"
			printf 'floating\n' >"$nf_file"
		else
			IFS=' ' read -r nf_state nf_x nf_y nf_w nf_h <"$nf_file"
			if [ "$nf_state" != floating ]; then
				printf 'floating %s %s %s %s\n' "$nf_x" "$nf_y" "$nf_w" "$nf_h" >"$nf_file"
			fi
		fi
		# Refresh the pre-fullscreen floating frame asynchronously (0ms added latency).
		"$HS" -c "saveFloatingFrame($wid)" >/dev/null 2>&1 &
	elif [ "$layout" = macos_native_fullscreen ]; then
		if [ -r "$nf_file" ]; then
			IFS=' ' read -r nf_state nf_x nf_y nf_w nf_h <"$nf_file"
			if [ "$nf_state" != native_fs ]; then
				printf 'native_fs %s %s %s %s\n' "$nf_x" "$nf_y" "$nf_w" "$nf_h" >"$nf_file"
			fi
		elif [ "$app_id" = org.videolan.vlc ]; then
			[ -d "$NATIVE_FLOAT_DIR" ] || mkdir -p "$NATIVE_FLOAT_DIR"
			printf 'native_fs\n' >"$nf_file"
		fi
	elif [ -r "$nf_file" ]; then
		IFS=' ' read -r nf_state nf_x nf_y nf_w nf_h <"$nf_file"
		if [ "$nf_state" = native_fs ]; then
			# Window just exited macos_native_fullscreen and AeroSpace tiled it; restore floating.
			printf 'floating %s %s %s %s\n' "$nf_x" "$nf_y" "$nf_w" "$nf_h" >"$nf_file"
			restored_under_fs=0
			if [ -n "$ws" ]; then
				ws_key=${ws//[^a-zA-Z0-9._-]/_}
				fs_file="$FS_DIR/$ws_key"
				if [ -r "$fs_file" ]; then
					IFS=' ' read -r prev_state prev_wid _ <"$fs_file"
					if [ "$prev_state" = active ] && [ -n "$prev_wid" ] && [ "$prev_wid" != "$wid" ]; then
						"$A" eval "layout floating --window-id $wid && focus --window-id $prev_wid && fullscreen on --window-id $prev_wid && focus --window-id $wid" 2>/dev/null && restored_under_fs=1
					fi
				fi
			fi
			if [ "$restored_under_fs" = 0 ]; then
				"$A" layout floating --window-id "$wid" 2>/dev/null || true
			fi
			layout=floating
			is_fs=false
			if [ -n "$nf_x" ] && [ -n "$nf_y" ] && [ -n "$nf_w" ] && [ -n "$nf_h" ]; then
				"$HS" -c "restoreFloatingFrame($wid, $nf_x, $nf_y, $nf_w, $nf_h)" >/dev/null 2>&1 &
			fi
		else
			# Window was explicitly tiled (e.g. Ctrl+Option+V or Cmd+F); stop tracking.
			rm -f "$nf_file"
		fi
	fi
fi

if [ -n "$ws" ] && [ -n "$wid" ]; then
	ws_key=${ws//[^a-zA-Z0-9._-]/_}
	fs_file="$FS_DIR/$ws_key"
	if [ "$is_fs" = true ] && [ "$layout" != floating ] && [ "$layout" != macos_native_fullscreen ]; then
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
		if [ "$layout" = floating ] || [ "$layout" = macos_native_fullscreen ]; then
			# Floating or native-fullscreen windows do not exit workspace full mode;
			# only clear if the fullscreen window itself changed layout.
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

case "$layout|$is_fs" in
	macos_native_fullscreen\|*) color=0x00000000 ;;
	floating\|*) color=0xff00ffff ;;
	*\|true) color=0xffae81ff ;;
	*) color=0xfff92672 ;;
esac

set_border_color "$color"

# Restore any originally-floating window that was temporarily tiled for Cmd+F
# full mode once it is no longer fullscreen (e.g. after Cmd+Tab, new window, or click).
if [ -d "$FLOAT_DIR" ]; then
	shopt -s nullglob
	float_files=("$FLOAT_DIR"/*)
	shopt -u nullglob
	if [ "${#float_files[@]}" -gt 0 ]; then
		all_wins=$("$A" list-windows --all --format '%{window-id}|%{window-layout}|%{window-is-fullscreen}|%{workspace}' 2>/dev/null)
		for f in "${float_files[@]}"; do
			fwid=${f##*/}
			[ "$fwid" = "$wid" ] && [ "$is_fs" = true ] && [ "$layout" != floating ] && continue
			found=0
			fw_layout=
			fw_fs=
			fw_ws=
			while IFS='|' read -r id ly fs w; do
				if [ "$id" = "$fwid" ]; then
					found=1
					fw_layout=$ly
					fw_fs=$fs
					fw_ws=$w
					break
				fi
			done <<<"$all_wins"

			if [ "$found" = 0 ] || [ "$fw_layout" = floating ]; then
				rm -f "$f"
			elif [ "$fw_fs" != true ] && [ "$fw_layout" != macos_native_fullscreen ]; then
				IFS=' ' read -r fx fy fw fh <"$f"
				rm -f "$f"
				"$A" layout floating --window-id "$fwid" 2>/dev/null || true
				if [ -n "$fx" ] && [ -n "$fy" ] && [ -n "$fw" ] && [ -n "$fh" ] && [ "$fw_ws" = "$ws" ]; then
					"$HS" -c "restoreFloatingFrame($fwid, $fx, $fy, $fw, $fh)" >/dev/null 2>&1 &
				fi
			fi
		done
	fi
fi
