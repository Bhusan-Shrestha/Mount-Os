#!/bin/bash
# Turns Ubuntu's system image into MountOS. build.sh runs it in a container that
# holds the unpacked image; the result is what the installer copies to the PC.
# /src is this project's staged files.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8

printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d   # start no services in here
chmod +x /usr/sbin/policy-rc.d

# The installer's entry for the disc; there is no disc in here.
disc=/etc/apt/sources.list.d/cdrom.sources
mv "$disc" /var/tmp/disc

# Brave's official apt repository, so Brave updates with the rest of the system.
brave=https://brave-browser-apt-release.s3.brave.com
wget -qO /usr/share/keyrings/brave-browser-archive-keyring.gpg "$brave/brave-browser-archive-keyring.gpg"
wget -qO /etc/apt/sources.list.d/brave-browser-release.sources "$brave/brave-browser.sources"

cp -r --no-preserve=ownership /src/rootfs/. /

remove=(
  # snap, and the apps that only exist to serve it
  snapd firefox thunderbird
  # Ubuntu's own apps: updaters, crash reports, welcome screens, help, adverts
  update-manager update-notifier update-notifier-common software-properties-gtk
  apport apport-core-dump-handler apport-symptoms
  apport-gtk whoopsie ubuntu-report ubuntu-insights gnome-initial-setup yelp
  yelp-xsl ubuntu-docs gnome-user-docs ubuntu-advantage-desktop-daemon
  ubuntu-pro-client-l10n network-manager-config-connectivity-ubuntu
  # tools for developers and servers
  kdump-tools kexec-tools makedumpfile crash sysprof bpftrace bpfcc-tools
  bpftool gdb libc6-dbg sssd sssd-common
  linux-perf linux-tools-common
  # desktop extras
  rygel gnome-remote-desktop hplip orca seahorse baobab gnome-logs
  gnome-characters gnome-font-viewer gnome-clocks brltty
  speech-dispatcher speech-dispatcher-espeak-ng memtest86+
  liblouis20 python3-babel
  # fonts and typing tools for languages the installer adds when chosen
  fonts-noto-cjk fonts-arphic-ukai fonts-arphic-uming ibus-chewing ibus-libpinyin ibus-m17n
  ibus-table-cangjie ibus-table-quick-classic ibus-table-wubi ibus-libbopomofo libpinyin15 libpinyin-data)
for lang in de es fr it pt ru zh-hans; do
  remove+=("language-pack-$lang" "language-pack-$lang-base" "language-pack-gnome-$lang"
           "language-pack-gnome-$lang-base" "gnome-user-docs-$lang")
done
add=(gnome-software gnome-software-plugin-flatpak gnome-software-plugin-fwupd flatpak
     gnome-tweaks gnome-shell-extension-manager bibata-cursor-theme
     systemd-zram-generator brave-browser fonts-adwaita fonts-nanum
     git python3 python3-venv python3-pip)

# Without these there is no desktop or no network. Never remove them.
protected='gdm3|gnome-shell|gnome-control-center|ubuntu-session|ubuntu-minimal|ubuntu-standard|network-manager|sudo|nautilus|cloud-init|ubuntu-drivers-common|language-selector-common'

installed() { dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | grep -q '^ii'; }

purge=()
for pkg in "${remove[@]}"; do
  if installed "$pkg"; then purge+=("$pkg"); fi
done
# This also removes the ubuntu-desktop metapackages. Mark what they pulled in
# as wanted, so the autoremove below does not take the whole desktop along.
for meta in ubuntu-desktop ubuntu-desktop-minimal; do
  dpkg-query -W -f='${Depends}, ${Recommends}\n' "$meta" 2>/dev/null || true
done | tr ',|' '\n' | awk '{print $1}' | sed 's/:any$//' | sort -u |
  while read -r pkg; do
    [[ -n $pkg && " ${purge[*]} " != *" $pkg "* ]] || continue
    if installed "$pkg"; then echo "$pkg"; fi
  done | xargs -r apt-mark manual >/dev/null

plan=$(apt-get -s purge --autoremove "${purge[@]}")
awk '/^(Purg|Remv) /{print $2}' <<<"$plan" | sort -u > /tmp/gone
if grep -xE "$protected" /tmp/gone; then
  echo "refusing: the packages above would be removed" >&2
  exit 1
fi
[[ ${DRY_RUN:-} != 1 ]] || { tr '\n' ' ' < /tmp/gone; exit 0; }
apt-get purge -y --autoremove "${purge[@]}"

# Today's updates, so a new PC does not start with a big download. The kernel
# stays: the installer starts with the one Ubuntu put on the disc.
apt-get update
mapfile -t kernel < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 'linux-*' |
  awk '$1 == "ii" && $2 !~ /^linux-(firmware|base|sound|sysctl|libc)/ {print $2}')
apt-mark hold "${kernel[@]}" >/dev/null
apt-get upgrade -y --with-new-pkgs
apt-get install -y --no-install-recommends "${add[@]}"
apt-mark unhold "${kernel[@]}" >/dev/null
apt-get autoremove -y --purge   # what the updates replaced

# Would updates bring back what was removed, or get stuck? Ask apt, pretending
# every package is outdated. /etc/apt/preferences.d/no-extras does the blocking.
pretend() {   # usage: pretend FIELDS-TO-FORGET APT-COMMAND...
  sed -E "/^($1):/d; s/^Version: .*/&~0/" /var/lib/dpkg/status > /tmp/outdated
  apt-get -s -o Dir::State::status=/tmp/outdated -o APT::Get::Always-Include-Phased-Updates=true "${@:2}" > /tmp/plan
  (($(grep -c '^Inst' /tmp/plan) > 1000))   # the pretending worked
}
forget='Depends|Pre-Depends|Suggests|Breaks|Conflicts|Replaces|Enhances'
pretend "$forget" upgrade --with-new-pkgs   # what "apt upgrade" does
grep -q ' and 0 not upgraded' /tmp/plan || { grep -A9 'kept back' /tmp/plan; echo "refusing: updates would be held back" >&2; exit 1; }
# The worst case: everything the packages recommend is new too.
pretend "$forget|Recommends" dist-upgrade
# python3-babel is allowed: too many programs need it to block it.
if awk '/^Inst/ && $3 !~ /^\[/ {print $2}' /tmp/plan | grep -v '^python3-babel$' |
    grep -xF "$(printf '%s\n' "${remove[@]}")"; then
  echo "refusing: an update would bring back the packages above" >&2
  exit 1
fi

# The app store: Flathub, where the makers of most Linux apps publish.
flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

/src/image/brand.sh

# Keep only the cursor MountOS uses (saves about 145 MB).
for dir in /usr/share/icons/Bibata-*; do
  [[ $dir != */Bibata-Modern-Ice ]] || continue
  update-alternatives --remove x-cursor-theme "$dir/cursor.theme" >/dev/null 2>&1 || true
  rm -rf "$dir"
done

# Background services a normal laptop or desktop does not need. To get one
# back: sudo systemctl enable --now NAME
for unit in ModemManager.service NetworkManager-wait-online.service cups-browsed.service openvpn.service sysstat.service \
            ubuntu-advantage.service ua-reboot-cmds.service ua-timer.timer \
            apt-news.service esm-cache.service motd-news.timer \
            networkd-dispatcher.service rsyslog.service; do
  systemctl disable "$unit" >/dev/null 2>&1 || true
done
systemctl mask apt-news.service esm-cache.service >/dev/null 2>&1
# Programs that would start with every login and wait in memory.
for app in org.gnome.Software org.gnome.Evolution-alarm-notify geoclue-demo-agent; do
  f=/etc/xdg/autostart/$app.desktop
  [[ ! -f $f ]] || { dpkg-divert --local --rename --add "$f" >/dev/null; }
done

# What path-exclude (dpkg.cfg.d/99-mountos-small) keeps out from now on.
rm -rf /usr/lib/firmware/{mellanox,netronome,qcom,qed} /usr/lib/firmware/mrvl/prestera /usr/share/info/*
find /usr/share/doc -type f ! -name copyright -delete
find /usr/share/doc -type l ! -name copyright ! -xtype d -delete
find /usr/share/doc -mindepth 1 -type d -empty -delete
find /usr/share/ibus/dicts -name 'emoji-*.dict' ! -name 'emoji-en*' -delete
# The installer makes a fresh one for the PC it runs on.
rm -f /boot/initrd.img*

mv /var/tmp/disc "$disc"
apt-get clean
rm -rf /var/lib/flatpak/repo/tmp/cache /var/lib/apt/lists/* /var/cache/apt/*.bin /var/cache/debconf/*-old /var/lib/dpkg/*-old \
  /var/lib/snapd /snap /var/snap /root/snap /var/log/* /tmp/* /usr/sbin/policy-rc.d
mkdir -p /var/log/journal
