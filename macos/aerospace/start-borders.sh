#!/bin/bash
# Start or restart a single JankyBorders daemon and wait until its Mach IPC port
# (git.felix.borders) is ready before allowing border-color.sh to send updates.
#
# Without this readiness gate, border-color.sh can invoke `borders active_color=...`
# during login/startup before the main daemon registers git.felix.borders, causing
# JankyBorders to spawn a second daemon with default settings (order=below, width=4.0)
# that steals the Mach port while the configured daemon stays stuck on the default color.
#
# Usage: start-borders.sh [--reset-state]

B=$HOME/.local/bin/borders
MSG=$HOME/.local/bin/borders-msg
BORDER_COLOR="$(dirname "$0")/border-color.sh"
LOCK_DIR=/tmp/aerospace-borders-start.lock
READY_FILE=/tmp/aerospace-borders-ready
CACHE=/tmp/aerospace-border-color

reset_state=0
if [ "${1:-}" = --reset-state ]; then
	reset_state=1
fi

acquire_lock() {
	local attempts=0 holder=
	while ! mkdir "$LOCK_DIR" 2>/dev/null; do
		holder=
		[ -r "$LOCK_DIR/pid" ] && IFS= read -r holder <"$LOCK_DIR/pid"
		if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
			attempts=$((attempts + 1))
			if [ "$attempts" -ge 100 ]; then
				return 1
			fi
			sleep 0.05
		else
			rm -rf "$LOCK_DIR" 2>/dev/null || true
		fi
	done
	printf '%s\n' "$$" >"$LOCK_DIR/pid"
	return 0
}

cleanup() {
	rm -rf "$LOCK_DIR" 2>/dev/null || true
}

wait_for_borders_ipc() {
	local pid=$1 waited=0
	if [ -x "$MSG" ]; then
		while [ "$waited" -lt 150 ]; do
			kill -0 "$pid" 2>/dev/null || return 1
			"$MSG" --ping >/dev/null 2>&1 && return 0
			sleep 0.02
			waited=$((waited + 1))
		done
		return 1
	fi
	if command -v python3 >/dev/null 2>&1; then
		python3 - "$pid" <<'PY'
import ctypes, os, sys, time

pid = int(sys.argv[1])
libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
bs = ctypes.c_uint32(0)
if libc.task_get_special_port(libc.mach_task_self(), 4, ctypes.byref(bs)) != 0:
    sys.exit(2)

deadline = time.monotonic() + 3.0
port = ctypes.c_uint32(0)
while time.monotonic() < deadline:
    try:
        os.kill(pid, 0)
    except OSError:
        sys.exit(1)
    if libc.bootstrap_look_up(bs, b"git.felix.borders", ctypes.byref(port)) == 0:
        sys.exit(0)
    time.sleep(0.02)
sys.exit(1)
PY
		local rc=$?
		[ "$rc" -eq 0 ] && return 0
		[ "$rc" -eq 1 ] && return 1
	fi
	sleep 0.25
	kill -0 "$pid" 2>/dev/null
}

acquire_lock || exit 0
trap cleanup EXIT

# Prevent border-color.sh from talking to (or accidentally spawning) borders
# while we tear down and start the single configured daemon.
rm -f "$READY_FILE" "$CACHE"

if [ "$reset_state" = 1 ]; then
	rm -rf \
		/tmp/aerospace-fs \
		/tmp/aerospace-fs-float \
		/tmp/aerospace-native-float \
		/tmp/aerospace-unmanaged-fs
fi

# Stop any running or duplicate borders daemons and color watchers so the old
# Mach port is gone before starting fresh instances.
if pgrep -x borders-msg >/dev/null 2>&1; then
	pkill -x borders-msg 2>/dev/null || true
fi
if pgrep -x borders >/dev/null 2>&1; then
	pkill -x borders 2>/dev/null || true
	waited=0
	while pgrep -x borders >/dev/null 2>&1 && [ "$waited" -lt 40 ]; do
		sleep 0.05
		waited=$((waited + 1))
	done
	if pgrep -x borders >/dev/null 2>&1; then
		pkill -9 -x borders 2>/dev/null || true
		sleep 0.05
	fi
fi

nohup "$B" \
	active_color=0xfff92672 \
	inactive_color=0xff454545 \
	width=2.0 \
	order=above \
	blacklist="App Store,System Settings,Réglages Système" \
	</dev/null >/dev/null 2>&1 &
daemon_pid=$!
disown "$daemon_pid" 2>/dev/null || true

if wait_for_borders_ipc "$daemon_pid"; then
	tmp="$READY_FILE.$$"
	printf '%s\n' "$daemon_pid" >"$tmp" && mv -f "$tmp" "$READY_FILE"
	if [ -x "$MSG" ]; then
		nohup "$MSG" --watch </dev/null >/dev/null 2>&1 &
		disown "$!" 2>/dev/null || true
	fi
fi

cleanup
trap - EXIT

if [ -r "$READY_FILE" ] && [ -x "$BORDER_COLOR" ]; then
	"$BORDER_COLOR" >/dev/null 2>&1 || true
fi
