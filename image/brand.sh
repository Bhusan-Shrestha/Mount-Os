#!/bin/bash
# The MountOS name, logo and look. Part of image/system.sh.
# dpkg-divert stops package updates from overwriting our files.
set -euo pipefail

divert() { dpkg-divert --local --rename --add "$1" >/dev/null; }

divert /usr/lib/os-release
/usr/local/sbin/mountos-osrelease
# ID, VERSION_ID and the codename stay "ubuntu" so apt sources and PPAs work.

mark=/usr/share/plymouth/themes/spinner/watermark.png
divert "$mark"
cp /usr/share/mountos/boot-logo.png "$mark"
# The dock's app button: nine dots, not Ubuntu's logo.
icons=/usr/share/icons/Yaru/scalable/actions
divert "$icons/view-app-grid-ubuntu-symbolic.svg"
cp "$icons/view-app-grid-symbolic.svg" "$icons/view-app-grid-ubuntu-symbolic.svg"
# The boot screen, and its text version for when there are no graphics. Ubuntu's
# own have lower priorities (110 and 50).
update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth \
  /usr/share/plymouth/themes/mountos/mountos.plymouth 200
update-alternatives --install /usr/share/plymouth/themes/text.plymouth text.plymouth \
  /usr/share/plymouth/themes/mountos-text/mountos-text.plymouth 200

# The logo on the About page of Settings, for dark and light mode.
for f in ubuntu-logo-text-dark.svg ubuntu-logo-text.svg; do
  divert "/usr/share/pixmaps/$f"
  cp "/usr/share/mountos/$f" "/usr/share/pixmaps/$f"
done
# Ubuntu's dock and other extensions, its page in Settings and its wallpapers.
# /etc/dpkg/dpkg.cfg.d/99-mountos-extensions keeps updates from restoring them.
for ext in ding@rastersoft.com snapd-prompting@canonical.com \
           snapd-search-provider@canonical.com tiling-assistant@ubuntu.com \
           ubuntu-appindicators@ubuntu.com ubuntu-dock@ubuntu.com \
           web-search-provider@ubuntu.com; do
  rm -rf "/usr/share/gnome-shell/extensions/$ext"
done
rm -rf /usr/share/backgrounds/* /usr/share/gnome-background-properties/*-wallpapers.xml \
  /usr/share/applications/{gnome-ubuntu-panel,gnome-language-selector}.desktop

greeter=/etc/gdm3/greeter.dconf-defaults
if [[ -f $greeter ]]; then
  cat >> "$greeter" <<'CONF'

[org/gnome/login-screen]
logo='/usr/share/mountos/boot-logo.png'

[org/gnome/desktop/interface]
cursor-theme='Bibata-Modern-Ice'
font-name='Adwaita Sans 11'
accent-color='blue'
CONF
fi

# The login screen's colour is inside a packed theme file. Black has the same
# length as Ubuntu's grey, so it can be swapped in place.
theme=/usr/share/gnome-shell/theme/Yaru/gnome-shell-theme.gresource
perl -0pe 's/(#lockDialogGroup \{\n  background-color: )#222222/$1#000000/g' "$theme" > /usr/share/mountos/login.gresource
! cmp -s "$theme" /usr/share/mountos/login.gresource
update-alternatives --install /usr/share/gnome-shell/gdm-theme.gresource gdm-theme.gresource \
  /usr/share/mountos/login.gresource 200

# Ubuntu's dock is named in the session's own list too.
mode=/usr/share/gnome-shell/modes/ubuntu.json
divert "$mode"
sed '/"enabledExtensions"/,/\]/c\    "enabledExtensions": []' "$mode.distrib" > "$mode"
python3 -m json.tool "$mode" >/dev/null

for ext in clipboard-indicator@tudmotu.com dash-to-dock@micxgx.gmail.com; do
  glib-compile-schemas "/usr/share/gnome-shell/extensions/$ext/schemas"
done
dconf update
# Ubuntu's welcome screens at first login, and after an upgrade.
systemctl --global mask gnome-initial-setup-first-login.service \
  gnome-initial-setup-upgrade-login.service
