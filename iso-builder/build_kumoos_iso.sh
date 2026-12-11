#!/usr/bin/env bash
set -euo pipefail

if (( EUID != 0 )); then
    echo "Run the ISO builder as root with sudo." >&2
    exit 1
fi

if [[ $(uname -s) != Linux ]] || ! command -v dpkg >/dev/null; then
    echo "Build on Debian 13 amd64 or in the Debian container used by CI." >&2
    exit 1
fi

. /etc/os-release
if [[ ${ID:-} != debian || ${VERSION_CODENAME:-} != trixie || $(dpkg --print-architecture) != amd64 ]]; then
    echo "The build requires a Debian 13 (trixie) amd64 environment." >&2
    exit 1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="${KUMOOS_DIST_DIR:-$repo_root/dist}"
if [[ $output_dir != /* ]]; then
    output_dir="$PWD/$output_dir"
fi
iso_name=KumoOS-v1.0-A1502-amd64.iso
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/kumoos-iso.XXXXXXXX")"
rust_version=1.100.1
export DEBIAN_FRONTEND=noninteractive
export CARGO_HOME="$build_dir/cargo"
export CARGO_TARGET_DIR="$build_dir/target"
export RUSTUP_HOME="$build_dir/rustup"

cleanup() {
    local status=$?
    if (( status != 0 )); then
        printf 'Build failed. Work directory: %s\n' "$build_dir" >&2
    elif (cd "$build_dir/live" && lb clean --purge); then
        cd /
        rm -rf -- "$build_dir"
    else
        printf 'Live-build cleanup failed. Work directory: %s\n' "$build_dir" >&2
    fi
}
trap cleanup EXIT

echo ">>> [1/5] Install live-build and build dependencies"
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates curl wget rsync file xz-utils apt-utils bzip2 \
    live-build debootstrap squashfs-tools xorriso \
    grub-pc-bin grub-efi-amd64-bin mtools dosfstools \
    build-essential pkg-config libwayland-dev libxkbcommon-dev libx11-dev \
    libxcb1-dev libxi-dev libgl-dev librsvg2-bin

echo ">>> [2/5] Build the native apps for Debian"
rustup_url=https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init
curl -fsS --proto '=https' "$rustup_url" -o "$build_dir/rustup-init"
curl -fsS --proto '=https' "$rustup_url.sha256" -o "$build_dir/rustup-init.sha256"
read -r rustup_sha _ < "$build_dir/rustup-init.sha256"
printf '%s  %s\n' "$rustup_sha" "$build_dir/rustup-init" | sha256sum --check -
chmod 0755 "$build_dir/rustup-init"
"$build_dir/rustup-init" -y --no-modify-path --profile minimal --default-toolchain "$rust_version"
for app in kumofiler kumotray; do
    "$CARGO_HOME/bin/cargo" build --release --locked --manifest-path "$repo_root/apps/$app/Cargo.toml"
done

echo ">>> [3/5] Configure Debian Live and its installer"
mkdir "$build_dir/live"
cd "$build_dir/live"
lb config \
    --distribution trixie \
    --architecture amd64 \
    --binary-images iso-hybrid \
    --bootloaders grub-efi \
    --debian-installer live \
    --debian-installer-distribution trixie \
    --debian-installer-gui true \
    --chroot-filesystem squashfs \
    --archive-areas "main contrib non-free non-free-firmware" \
    --firmware-binary true \
    --firmware-chroot true \
    --apt-recommends false \
    --apt-source-archives false \
    --bootappend-live "boot=live components username=kumo hostname=kumoos quiet splash" \
    --iso-application "KumoOS Aokumo Rin Edition" \
    --iso-publisher "KumoOS Project" \
    --iso-volume "KUMOOS_V1"

echo ">>> [4/5] Install KumoOS configuration and branding into the image"
mkdir -p config/package-lists config/hooks/live
cat > config/package-lists/kumoos.list.chroot <<'PACKAGES'
linux-image-amd64
live-boot
live-boot-initramfs-tools
live-config
live-config-systemd
cryptsetup
cryptsetup-initramfs
dosfstools
e2fsprogs
parted
rsync
grub-efi-amd64
sudo
dbus-user-session
libpam-systemd
firmware-linux
firmware-brcm80211
intel-microcode
sway
swaybg
swayidle
swaylock
waybar
wofi
foot
grim
slurp
wl-clipboard
mako-notifier
brightnessctl
pipewire
pipewire-pulse
wireplumber
firefox-esr
xdg-utils
libgl1-mesa-dri
libegl-mesa0
libglx-mesa0
libxkbcommon-x11-0
librsvg2-common
intel-media-va-driver
thermald
tlp
mbpfan
ufw
apparmor
procps
systemd-resolved
fonts-noto-cjk
fonts-noto-color-emoji
fonts-jetbrains-mono
plymouth
plymouth-themes
network-manager
bluez
pkexec
lxqt-policykit
qt6-wayland
PACKAGES

overlay="$PWD/config/includes.chroot"
skel="$overlay/etc/skel"
share="$overlay/usr/share/kumoos"
theme="$overlay/usr/share/plymouth/themes/kumoos"
install -d "$skel/.config" "$share" "$theme"
install -Dm755 "$CARGO_TARGET_DIR/release/kumofiler" "$overlay/usr/local/bin/kumofiler"
install -Dm755 "$CARGO_TARGET_DIR/release/kumotray" "$overlay/usr/local/bin/kumotray"
cp -a "$repo_root/configs/sway" "$repo_root/configs/waybar" "$skel/.config/"
cp -a "$repo_root/assets" "$repo_root/scripts" "$share/"
install -Dm644 "$repo_root/assets/icons/kumoos-logo.svg" "$skel/.config/waybar/kumoos-logo.svg"
install -Dm644 "$repo_root/iso-builder/plymouth/kumoos.plymouth" "$theme/kumoos.plymouth"
rsvg-convert -w 128 -h 128 -o "$theme/kumoos-logo.png" "$repo_root/assets/icons/kumoos-logo.svg"

cat >> "$skel/.config/sway/config" <<'SWAY'

# KumoOS desktop controls
bindsym $mod+d exec wofi --show drun
bindsym $mod+e exec kumofiler
bindsym $mod+p exec kumotray
bindsym $mod+Escape exec swaylock -f -c 0B1120
exec mako
exec lxqt-policykit-agent
exec dbus-update-activation-environment --systemd WAYLAND_DISPLAY SWAYSOCK XDG_CURRENT_DESKTOP XDG_SESSION_TYPE
exec swayidle -w timeout 300 'swaylock -f -c 0B1120' before-sleep 'swaylock -f -c 0B1120'
SWAY

cat > "$overlay/etc/os-release" <<'OS_RELEASE'
PRETTY_NAME="KumoOS 1.0 (Aokumo Rin Edition)"
NAME="KumoOS"
VERSION_ID="1.0"
VERSION="1.0 (Aokumo Rin)"
ID=kumoos
ID_LIKE=debian
OS_RELEASE

copy_payload() {
    local script=$1 marker=$2 destination=$3
    install -d "$(dirname "$destination")"
    awk -v marker="$marker" '
        $0 == marker { copying = 1; next }
        copying && $0 == "EOF" { complete = 1; exit }
        copying { print }
        END { if (!complete) exit 1 }
    ' "$repo_root/scripts/$script" > "$destination"
}

for path in /etc/tlp.d/01-kumo-freezer.conf /etc/mbpfan.conf; do
    copy_payload 01_kumo_core_thermal.sh "cat << 'EOF' > $path" "$overlay$path"
done
for path in /etc/sysctl.d/99-kumo-security.conf /etc/systemd/resolved.conf.d/kumo-dot.conf \
    /etc/NetworkManager/conf.d/kumo-mac-rand.conf /etc/udev/rules.d/99-kumo-usbguard.rules; do
    copy_payload 02_kumo_security.sh "cat << 'EOF' > $path" "$overlay$path"
done
cat > "$overlay/etc/NetworkManager/conf.d/kumo-resolved.conf" <<'DNS'
[main]
dns=systemd-resolved
DNS

bash "$repo_root/scripts/05_a1502_sleep_and_hardware.sh" --root "$overlay"

copy_payload 04_firefox_aokumo_tune.sh "cat << 'EOF' > \"\$PROFILE_DIR/user.js\"" "$share/firefox/user.js"
copy_payload 04_firefox_aokumo_tune.sh "cat << 'EOF' > \"\$PROFILE_DIR/chrome/userChrome.css\"" \
    "$share/firefox/chrome/userChrome.css"
cat > "$overlay/usr/local/bin/kumo-firefox" <<'FIREFOX'
#!/bin/sh
set -eu
profile="${XDG_DATA_HOME:-$HOME/.local/share}/kumoos/firefox"
mkdir -p "$profile/chrome"
for file in user.js chrome/userChrome.css; do
    if [ ! -e "$profile/$file" ]; then
        cp "/usr/share/kumoos/firefox/$file" "$profile/$file"
    fi
done
exec firefox-esr --profile "$profile" "$@"
FIREFOX
chmod 0755 "$overlay/usr/local/bin/kumo-firefox"

applications="$overlay/usr/local/share/applications"
install -d "$applications" "$overlay/usr/local/sbin" "$overlay/usr/share/polkit-1/actions"
cat > "$applications/kumo-firefox.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Kumo Firefox
Exec=kumo-firefox %U
Icon=firefox-esr
Categories=Network;WebBrowser;
MimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;
DESKTOP

cat > "$applications/kumoos-install.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Install KumoOS
Exec=foot --hold sudo /usr/share/kumoos/scripts/install_to_disk.sh
Icon=drive-harddisk
Categories=System;
DESKTOP

for app in kumofiler kumotray; do
    if [[ $app == kumofiler ]]; then
        name=KumoFiler
        icon=system-file-manager
    else
        name=KumoTray
        icon=preferences-system
    fi
    cat > "$applications/$app.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=$name
Exec=$app
Icon=$icon
Categories=Utility;
DESKTOP
done

cat > "$overlay/usr/local/sbin/kumoos-turbo" <<'TURBO'
#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
case "$1" in
    on) value=0 ;;
    off) value=1 ;;
    *) exit 2 ;;
esac
node=/sys/devices/system/cpu/intel_pstate/no_turbo
if [ ! -f "$node" ]; then
    echo "Intel P-state turbo control is unavailable." >&2
    exit 1
fi
printf '%s\n' "$value" > "$node"
TURBO
chmod 0755 "$overlay/usr/local/sbin/kumoos-turbo"

cat > "$overlay/usr/share/polkit-1/actions/org.kumoos.turbo.policy" <<'POLICY'
<?xml version="1.0" encoding="UTF-8"?>
<policyconfig>
  <action id="org.kumoos.turbo">
    <description>Change the Intel Turbo Boost setting</description>
    <message>Authenticate to change the Intel Turbo Boost setting</message>
    <defaults>
      <allow_any>no</allow_any>
      <allow_inactive>no</allow_inactive>
      <allow_active>auth_admin</allow_active>
    </defaults>
    <annotate key="org.freedesktop.policykit.exec.path">/usr/local/sbin/kumoos-turbo</annotate>
  </action>
</policyconfig>
POLICY

cat > config/hooks/live/0100-kumoos-setup.hook.chroot <<'HOOK'
#!/bin/sh
set -eu

cat >> /etc/skel/.profile <<'PROFILE'

# Start the KumoOS desktop on the first local terminal after login.
if [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] && [ "$(id -u)" -ge 1000 ] &&
    [ "$(tty 2>/dev/null)" = /dev/tty1 ]; then
    export XDG_CURRENT_DESKTOP=sway XDG_SESSION_TYPE=wayland MOZ_ENABLE_WAYLAND=1
    if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
        exec sway
    fi
    exec dbus-run-session -- sway
fi
PROFILE

chmod 0755 /usr/share/kumoos/scripts/*.sh
sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
systemctl --root=/ enable NetworkManager.service systemd-resolved.service bluetooth.service \
    thermald.service tlp.service mbpfan.service ufw.service

theme=/usr/share/plymouth/themes/kumoos
cp -a /usr/share/plymouth/themes/spinner/. "$theme/"
mv "$theme/kumoos-logo.png" "$theme/watermark.png"
plymouth-set-default-theme kumoos
update-initramfs -u -k all
HOOK
chmod 0755 config/hooks/live/0100-kumoos-setup.hook.chroot

echo ">>> [5/5] Build and validate the hybrid UEFI ISO"
lb build
shopt -s nullglob
images=(*.iso)
if (( ${#images[@]} != 1 )) || [[ ! -s ${images[0]:-} ]]; then
    echo "Expected exactly one nonempty ISO from live-build." >&2
    exit 1
fi
xorriso -indev "${images[0]}" -report_el_torito plain > eltorito.txt
if ! grep -Eq 'El Torito boot img[[:space:]]*:.*UEFI' eltorito.txt; then
    echo "The ISO has no UEFI El Torito boot image." >&2
    exit 1
fi
xorriso -indev "${images[0]}" -ls /live/filesystem.squashfs

install -d "$output_dir"
install -m 0644 "${images[0]}" "$output_dir/$iso_name"
(cd "$output_dir" && sha256sum "$iso_name" > "$iso_name.sha256")
printf 'ISO: %s/%s\n' "$output_dir" "$iso_name"
