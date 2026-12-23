#!/bin/bash
# Adds the live session and the installer on top of the finished MountOS image.
# build.sh runs it in a container and saves only what it changes as a second
# layer, so none of this is copied to the PC. Ubuntu's installer is a snap, so
# this layer, and only this one, has snap.
# /src: this project's staged files. /ubuntu: Ubuntu's base and live layers.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8

printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod +x /usr/sbin/policy-rc.d
rm /etc/apt/preferences.d/no-snap
disc=/etc/apt/sources.list.d/cdrom.sources   # there is no disc in here
mv "$disc" /var/tmp/disc
apt-get update
# casper runs the live session; the rest is for preparing disks
apt-get install -y --no-install-recommends casper snapd user-setup localechooser-data \
  efibootmgr finalrd cryptsetup lvm2 thin-provisioning-tools mdadm btrfs-progs \
  xfsprogs jfsutils zfsutils-linux keyutils cifs-utils realmd adcli

# the installer and the two snaps it needs, set up when the live session starts
seed=var/lib/snapd/seed
mkdir -p "/$seed/snaps" "/$seed/assertions"
cp /ubuntu/base/$seed/assertions/{*model*,*account*,generic*,core24_*,snapd_[0-9]*} "/$seed/assertions/" 2>/dev/null || true
cp /ubuntu/live/$seed/assertions/* "/$seed/assertions/"
cp /ubuntu/base/$seed/snaps/{core24,snapd}_[0-9]*.snap "/$seed/snaps/"
cp /ubuntu/live/$seed/snaps/ubuntu-desktop-bootstrap_*.snap "/$seed/snaps/"
python3 - "/ubuntu/live/$seed/seed.yaml" "/$seed/seed.yaml" <<'PY'
import sys, yaml
keep = {"core24", "snapd", "ubuntu-desktop-bootstrap"}
seed = yaml.safe_load(open(sys.argv[1]))
seed["snaps"] = [s for s in seed["snaps"] if s["name"] in keep]
assert len(seed["snaps"]) == 3
yaml.safe_dump(seed, open(sys.argv[2], "w"), sort_keys=False)
PY

# Ubuntu's own settings for a live session with this installer
cd /ubuntu/live
cp --parents -t / \
  etc/polkit-1/rules.d/10-allow-installer-wait-on-snap.rules \
  etc/sysctl.d/20-apparmor.conf \
  etc/systemd/journald.conf.d/no-rate-limit.conf \
  etc/systemd/system/display-manager.service.d/wait-for-snapd-seeding.conf \
  etc/systemd/system/systemd-journald.service.d/{no-compact,no-hardening}.conf \
  etc/cloud/cloud.cfg etc/cloud/cloud.cfg.d/06_quiet.cfg \
  var/lib/cloud/seed/nocloud/{meta-data,user-data} \
  usr/lib/systemd/system/udisks2-inhibit.service \
  usr/lib/systemd/user/ubuntu-desktop-installer.service
cd /
mkdir -p /etc/systemd/user/graphical-session.target.wants /usr/lib/systemd/system/graphical.target.wants
ln -sf /usr/lib/systemd/user/ubuntu-desktop-installer.service /etc/systemd/user/graphical-session.target.wants/
ln -sf ../udisks2-inhibit.service /usr/lib/systemd/system/graphical.target.wants/
# it would bring back settings of Ubuntu's dock when the installer closes
sed -i '/^ExecStopPost=/d' /usr/lib/systemd/user/ubuntu-desktop-installer.service

# the installer's logo, colours, slide and name
mkdir -p /usr/share/desktop-provision
cp -r /src/live/installer/. /usr/share/desktop-provision/
install -m 0755 /src/live/installer-name /usr/local/sbin/mountos-installer-name
cp /src/live/mountos-installer-name.service /etc/systemd/system/
systemctl enable mountos-installer-name.service
# its launcher asks for an icon called ubiquity
for theme in WhiteSur WhiteSur-dark hicolor; do
  dir=/usr/share/icons/$theme/apps/scalable
  [[ $theme != hicolor ]] || dir=/usr/share/icons/hicolor/256x256/apps
  mkdir -p "$dir"
  cp /usr/share/icons/hicolor/256x256/apps/mountos-logo.png "$dir/ubiquity.png"
  gtk-update-icon-cache -qf "/usr/share/icons/$theme" || true
done
cat > /etc/dconf/db/local.d/20-live <<'CONF'
[org/gnome/shell]
favorite-apps=['ubuntu-desktop-bootstrap_ubuntu-desktop-bootstrap.desktop', 'org.gnome.Nautilus.desktop', 'brave-browser.desktop', 'org.gnome.Ptyxis.desktop']
CONF
dconf update
# no updates in the live session: they would fill its memory
systemctl disable apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service

mv /var/tmp/disc "$disc"
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin /var/cache/debconf/*-old /var/lib/dpkg/*-old \
  /var/log/* /tmp/* /boot/initrd.img* /usr/sbin/policy-rc.d
mkdir -p /var/log/journal
