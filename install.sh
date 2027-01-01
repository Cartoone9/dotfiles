#!/usr/bin/env bash
# Bootstrap this dotfiles repo on a fresh Fedora machine.
#
#   ./install.sh              full install: packages, fonts, zsh, symlinks
#   ./install.sh --links-only only symlink the dotfiles into $HOME
#
# Symlinking backs up anything it would replace to *.bak — nothing is lost.
set -euo pipefail

DOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINKS_ONLY=${1:-}
IS_MAC=0
if [ "$(uname)" = Darwin ]; then IS_MAC=1; fi

msg() { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }

# --------------------------------------------------------------- wifi menu ---
# Clicking Waybar's network module opens a wifi menu. Two implementations ship
# with this repo; pick one at install time (see README, "The wifi menu trick").
WIFI_MENU=rofi

choose_wifi_menu() {
	if command -v gnome-control-center >/dev/null; then
		msg "GNOME Settings detected (Workstation base) — using it for the wifi menu"
		WIFI_MENU=gnome
		return
	fi
	if [ ! -t 0 ]; then
		msg "Non-interactive install — defaulting to the rofi wifi menu (no GNOME deps)"
		return
	fi
	cat <<-'EOF'

	Wifi menu — clicking the Waybar network module can open either:

	  1) GNOME Settings Wi-Fi panel (the trick this repo documents)
	       + full native UI: live rescan, password dialogs, captive portals,
	         enterprise auth — everything NetworkManager can do
	       + zero runtime cost: nothing resident, it only runs while open
	       - installs gnome-control-center: ~24 MB package plus GNOME libs,
	         on the order of ~120 MB on a minimal base

	  2) rofi wifi menu (pure nmcli + rofi, ships in this repo)
	       + zero extra dependencies, matches the rice's look
	       - basic by design: scan/connect/forget/hidden SSID only — no
	         captive-portal or enterprise-auth dialogs

	EOF
	local a
	read -rp "Pick your wifi menu [1=GNOME panel / 2=rofi] (default 2): " a
	if [ "${a:-2}" = 1 ]; then WIFI_MENU=gnome; else WIFI_MENU=rofi; fi
}

choose_main_mod() {
	[ -t 0 ] || return 0
	cat <<-'EOF'

	Main modifier: this config uses ALT as mainMod by design (window
	management on ALT, helpers like screenshots and the power menu on
	SUPER). If you prefer the traditional SUPER as main, the helper binds
	swap to ALT automatically, no collisions.

	EOF
	local a
	read -rp "Main modifier [1=ALT (default) / 2=SUPER]: " a
	if [ "${a:-1}" = 2 ]; then
		sed -i 's/^local mainMod = "ALT"/local mainMod = "SUPER"/' \
			"$DOT/.config/hypr/lua/binds.lua"
		msg "mainMod set to SUPER"
	fi
}

# ------------------------------------------------------------ git identity ---
# The tracked .gitconfig includes ~/.gitconfig.local for [user], so this repo
# carries no identity. Create that file here, prompting when we can.
setup_git_identity() {
	local f="$HOME/.gitconfig.local"
	if [ -e "$f" ]; then
		msg "Keeping your existing ~/.gitconfig.local"
		return
	fi

	local name='' email=''
	if [ -t 0 ] && [ "$LINKS_ONLY" != --links-only ]; then
		echo
		echo "Git identity — written to ~/.gitconfig.local, which stays out of"
		echo "this repo. Leave blank to fill it in yourself later."
		echo
		read -rp "  Name:  " name
		read -rp "  Email: " email
	fi

	local header='# Git identity for this machine. Not tracked by the dotfiles repo.'
	if [ -n "$name" ] || [ -n "$email" ]; then
		printf '%s\n[user]\n\tname = %s\n\temail = %s\n' \
			"$header" "$name" "$email" >"$f"
		msg "Wrote ~/.gitconfig.local for $name <$email>"
	else
		printf '%s\n# Fill these in — git will not commit until you do.\n[user]\n\tname =\n\temail =\n' \
			"$header" >"$f"
		msg "Wrote a ~/.gitconfig.local template — fill in [user] before committing"
	fi
}

wire_wifi_menu() {
	if [ "$WIFI_MENU" = rofi ]; then
		msg "Wiring the Waybar network click and the wifi keybinds to rofi-wifi.sh"
		# binds.lua too: mainMod+Z and auxMod+grave open the same menu, and
		# leaving them on wifi-settings.sh would launch a gnome-control-center
		# that the rofi path never installs.
		sed -i 's|scripts/wifi-settings.sh|scripts/rofi-wifi.sh|g' \
			"$DOT/.config/waybar/config.jsonc" \
			"$DOT/.config/hypr/lua/binds.lua"
	else
		msg "Keeping the GNOME Settings wifi panel (repo default)"
	fi
}

# ---------------------------------------------------------------- packages ---
install_packages() {
	msg "Enabling COPRs (Hyprland Lua build, SwayNC, lazygit)"
	sudo dnf copr enable -y sdegler/hyprland
	sudo dnf copr enable -y erikreider/SwayNotificationCenter
	sudo dnf copr enable -y atim/lazygit

	msg "Installing packages"
	sudo dnf install -y \
		hyprland hyprlock hypridle hyprpolkitagent waybar kitty swww \
		SwayNotificationCenter rofi wlogout gnome-keyring \
		grim slurp swappy wf-recorder wl-clipboard \
		playerctl brightnessctl pamixer libnotify jq \
		NetworkManager NetworkManager-tui bluez util-linux python3 \
		lm_sensors nmap-ncat tuned-ppd \
		zsh eza zoxide fzf fd-find atuin lazygit \
		cava btop htop mpv fastfetch \
		kvantum qt5ct qt6ct

	if [ "$WIFI_MENU" = gnome ] && ! command -v gnome-control-center >/dev/null; then
		msg "Installing gnome-control-center for the wifi panel"
		sudo dnf install -y gnome-control-center
	fi

	# networkmanager-dmenu is not packaged for Fedora — it is a single script
	if ! command -v networkmanager_dmenu >/dev/null; then
		msg "Installing networkmanager_dmenu to ~/.local/bin"
		mkdir -p "$HOME/.local/bin"
		curl -fsSL -o "$HOME/.local/bin/networkmanager_dmenu" \
			https://raw.githubusercontent.com/firecat53/networkmanager-dmenu/main/networkmanager_dmenu ||
		curl -fsSL -o "$HOME/.local/bin/networkmanager_dmenu" \
			https://raw.githubusercontent.com/firecat53/networkmanager-dmenu/master/networkmanager_dmenu
		chmod +x "$HOME/.local/bin/networkmanager_dmenu"
	fi
}

# ------------------------------------------------------------------- fonts ---
install_fonts() {
	if fc-list 2>/dev/null | grep -qi 'JetBrainsMono Nerd Font'; then
		msg "JetBrainsMono Nerd Font already installed"
		return
	fi
	msg "Installing JetBrainsMono Nerd Font"
	local dir="$HOME/.local/share/fonts/JetBrainsMonoNerd"
	mkdir -p "$dir"
	curl -fsSL https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz |
		tar -xJ -C "$dir"
	fc-cache -f "$dir"
}

# Bibata is what lua/env.lua points HYPRCURSOR_THEME/XCURSOR_THEME at, and it
# is not packaged for Fedora. Without it the cursor silently falls back.
install_cursor() {
	local dir="$HOME/.icons"
	if [ -d "$dir/Bibata-Modern-Ice" ]; then
		msg "Bibata-Modern-Ice cursor already installed"
		return
	fi
	msg "Installing Bibata-Modern-Ice cursor theme"
	mkdir -p "$dir"
	curl -fsSL https://github.com/ful1e5/Bibata_Cursor/releases/latest/download/Bibata-Modern-Ice.tar.xz |
		tar -xJ -C "$dir" ||
		msg "Cursor download failed, falling back to the system default"
}

# --------------------------------------------------------------------- zsh ---
install_zsh() {
	local omz="$HOME/.oh-my-zsh"
	[ -d "$omz" ] || { msg "Cloning oh-my-zsh"; git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$omz"; }
	[ -d "$omz/custom/themes/powerlevel10k" ] ||
		{ msg "Cloning powerlevel10k"; git clone --depth 1 https://github.com/romkatv/powerlevel10k.git "$omz/custom/themes/powerlevel10k"; }
	[ -d "$omz/custom/plugins/zsh-syntax-highlighting" ] ||
		{ msg "Cloning zsh-syntax-highlighting"; git clone --depth 1 https://github.com/zsh-users/zsh-syntax-highlighting.git "$omz/custom/plugins/zsh-syntax-highlighting"; }

	if [ "$(basename "${SHELL:-}")" != zsh ] && [ -t 0 ]; then
		read -rp "Set zsh as your default shell? [y/N] " a
		# Not an && one-liner: declining would make this the function's exit
		# status and `set -e` would abort the install before anything is linked.
		if [[ $a == [yY] ]]; then
			chsh -s "$(command -v zsh)"
		fi
	fi
}

# ------------------------------------------------------------------- links ---
link() {
	local src=$1 dst=$2
	if [ -e "$dst" ] && [ ! -L "$dst" ]; then
		mv "$dst" "$dst.bak"
		echo "    backed up $dst -> $dst.bak"
	fi
	ln -sfn "$src" "$dst"
	echo "    linked $dst"
}

# macOS shares only the cross-platform configs. Linking all of .config/ here
# would litter ~/.config with the Linux-only Hyprland/Waybar/rofi/swaync tree,
# and would clobber ~/.config/eza, which is its own repo (eza-config) on this
# machine rather than a copy of this one.
#
# Mac-only configs live in macos/, outside .config/: Linux links only .config/*,
# so it never sees them, and merging main (which changes the Linux
# .config/kitty) into this branch never touches them. macos/kitty is the Mac
# kitty config (moved from the archived Kitty-config repo), separate from the
# Linux one in .config/kitty.
#
# btop is deliberately themes-only. btop rewrites btop.conf on exit, so linking
# the tracked file would have every btop session dirty this repo — and the
# machine-specific bits live in there anyway (Apple GPU, disks, net_auto). Only
# the theme set is shared; set color_theme = "monokai-red" in your local
# ~/.config/btop/btop.conf to use it.
install_links_macos() {
	link "$DOT/.config/atuin" "$HOME/.config/atuin"
	# Same Tridactyl config and Monokai theme as Linux. Firefox reads them through
	# the Tridactyl native messenger (:installnative in Firefox, once per machine).
	link "$DOT/.config/tridactyl" "$HOME/.config/tridactyl"
	link "$DOT/macos/aerospace" "$HOME/.config/aerospace"
	link "$DOT/macos/kitty" "$HOME/.config/kitty"
	mkdir -p "$HOME/.hammerspoon"
	link "$DOT/macos/hammerspoon/init.lua" "$HOME/.hammerspoon/init.lua"

	mkdir -p "$HOME/.config/btop"
	# btop creates an empty themes/ itself; rmdir clears it so link can take the
	# name. Only ever an empty dir, so this can't discard anything.
	if [ -d "$HOME/.config/btop/themes" ] && [ ! -L "$HOME/.config/btop/themes" ]; then
		rmdir "$HOME/.config/btop/themes" 2>/dev/null || true
	fi
	link "$DOT/.config/btop/themes" "$HOME/.config/btop/themes"
}

install_links() {
	msg "Symlinking dotfiles into \$HOME"
	for f in .zshrc .p10k.zsh .gitconfig .clang-format; do
		link "$DOT/$f" "$HOME/$f"
	done
	mkdir -p "$HOME/.config"

	if [ "$IS_MAC" = 1 ]; then
		install_links_macos
		return
	fi

	for d in "$DOT"/.config/*/; do
		link "${d%/}" "$HOME/.config/$(basename "$d")"
	done

	# Point the wallpaper chain at the repo image unless one is already set.
	# -L as well as -e: a leftover symlink whose target is gone is still a
	# symlink, and a bare `ln -s` onto it fails and would abort the install.
	local wp="$HOME/.config/rofi/.current_wallpaper"
	if [ ! -e "$wp" ] && [ ! -L "$wp" ]; then
		ln -s "$DOT/.config/hypr/wallpapers/wallpaper_main.png" "$wp"
		echo "    linked $wp"
	fi

	# swaync/style.css @imports these three, and an unresolved GTK CSS import
	# breaks the whole stylesheet. They are runtime state (gitignored), so a
	# fresh clone has to seed them empty; the toggles fill them in on use.
	local sn="$DOT/.config/swaync"
	for state in profile-state airplane-state bluetooth-state; do
		[ -e "$sn/$state.css" ] || {
			printf '/* Written at runtime. Empty until the matching toggle is used. */\n' \
				>"$sn/$state.css"
			echo "    seeded $sn/$state.css"
		}
	done
}

# -------------------------------------------------------------------- main ---
if [ "$LINKS_ONLY" != --links-only ]; then
	if [ "$IS_MAC" = 1 ]; then
		# Everything else in the full install is Fedora-specific: dnf/COPRs, the
		# wifi menu (NetworkManager), fc-cache fonts and the Hyprland cursor
		# theme. On macOS the packages come from Homebrew by hand; only the
		# oh-my-zsh/p10k clone is portable.
		install_zsh
	else
		choose_wifi_menu
		choose_main_mod
		install_packages
		install_fonts
		install_cursor
		install_zsh
	fi
fi
install_links
setup_git_identity
if [ "$IS_MAC" != 1 ] && [ "$LINKS_ONLY" != --links-only ]; then
	wire_wifi_menu
fi

if [ "$IS_MAC" != 1 ] && systemctl --user is-system-running &>/dev/null; then
	msg "Reloading systemd user units"
	systemctl --user daemon-reload
fi

if [ "$IS_MAC" = 1 ]; then
	msg "Done. Restart your shell to pick up .zshrc."
else
	msg "Done. Log out and pick Hyprland at the greeter (units in .config/systemd enable themselves via the tracked wants/ symlinks)."
fi
msg "Git identity lives in ~/.gitconfig.local — check it before your first commit."

# The config ships tuned to a ThinkPad P14s Gen 5 (AMD). Nothing above adapts
# it to the running hardware, so say so out loud — the README warning is easy
# to miss when you just run the script. All of it is about the Linux desktop
# tree, none of which macOS links, so it would only be noise there.
if [ "$IS_MAC" = 1 ]; then
	exit 0
fi

warn ""
warn "!! This config is tuned to a ThinkPad P14s Gen 5 (AMD). A few spots are"
warn "!! hardwired to that machine and want editing for yours (see README,"
warn "!! \"Tuned to this machine\"):"
warn "!!   - Waybar fan thresholds 2200/3000/4000 rpm and the fan1 sensor label"
warn "!!       (.config/waybar/scripts/fan-status.sh)"
warn "!!   - Waybar CPU critical temp 85C (.config/waybar/config.jsonc)"
warn "!!   - battery/AC sysfs paths BAT0/AC (.config/waybar/scripts/battery-status.sh)"
warn "!!   - monitor names eDP-1 / DP-2 and their workspace pinning; run"
warn "!!       hyprctl monitors first (.config/hypr/lua/monitors.lua)"
warn "!!   - SwayNC backlight device amdgpu_bl1, Intel needs intel_backlight;"
warn "!!       must match /sys/class/backlight/ (.config/swaync/config.json)"
