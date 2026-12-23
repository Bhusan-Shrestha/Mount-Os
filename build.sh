#!/usr/bin/env bash
# Build the MountOS installer ISO from the official Ubuntu 26.04 desktop ISO.
#
# Needs:  sudo apt install xorriso curl gpgv ubuntu-keyring git cpio unzip squashfs-tools
# Usage:  ./build.sh      asks for an ISO you already have, else downloads it
#         ISO=/path/to/ubuntu.iso ./build.sh      skips the question
# No root needed. Allow about 15 GB of free disk.
set -euo pipefail

NAME=MountOS
RELEASE=26.04                                 # the Ubuntu release it is built from
BASE_ISO=ubuntu-26.04.1-desktop-amd64.iso
MIRROR=${MIRROR:-https://releases.ubuntu.com/$RELEASE}
ICONS_REPO=https://github.com/vinceliuice/WhiteSur-icon-theme
ICONS_COMMIT=73d8040da51a9ed74e47c7366e7e9ff437601a5c   # tag 2026-09-10
CLIP_REPO=https://github.com/Tudmotu/gnome-shell-extension-clipboard-indicator
CLIP_COMMIT=f4e191e667d45264efe80f57d309ff46095eee9f   # tag v73
DOCK_URL=https://extensions.gnome.org/extension-data/dash-to-dockmicxgx.gmail.com.v111.shell-extension.zip
DOCK_SHA=570c4f6ffffee71c13c6f97bc3beddf0f0edc3d0cef01dbc79473ffa3b2c92fb
CURSOR_URL=http://archive.ubuntu.com/ubuntu/pool/universe/b/bibata-cursor-theme/bibata-cursor-theme_2.0.6-1build1_all.deb
CURSOR_SHA=4cdf279937437a3295a57769750426a41c3f6e5c05d282c9af48f6744bae2acc
HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=${RELEASE%%.*}                         # the number people see: 26
OUT_DIR=${OUT_DIR:-$HERE/out}
ISO=${ISO:-}
OUT=$OUT_DIR/mountos-$VERSION.iso
# 1 = keep the offline NVIDIA driver packages (about 1 GB bigger ISO)
KEEP_NVIDIA=${KEEP_NVIDIA:-0}

die() { echo "error: $*" >&2; exit 1; }
for tool in xorriso curl gpgv git cpio unzip mksquashfs dpkg-deb gzip sha256sum md5sum tar; do
  command -v "$tool" >/dev/null || die "missing tool: $tool"
done

mkdir -p "$OUT_DIR"

# Use ISO=... if set, else an earlier download, else ask. Enter means download.
if [[ -n $ISO ]]; then
  [[ -f $ISO ]] || die "no such file: $ISO"
elif [[ ! -f $OUT_DIR/$BASE_ISO && -t 0 ]]; then
  while true; do
    echo "Do you already have $BASE_ISO?"
    read -e -r -p "Type its path, or press Enter to download it: " ISO || ISO=
    ISO=${ISO%"${ISO##*[![:space:]]}"}      # trailing spaces
    ISO=${ISO#[\'\"]}; ISO=${ISO%[\'\"]}       # quotes added by drag and drop
    ISO=${ISO/#\~/$HOME}
    [[ -z $ISO || -f $ISO ]] && break
    echo "No such file: $ISO"
  done
fi
ISO=${ISO:-$OUT_DIR/$BASE_ISO}
work=$(mktemp -d "$OUT_DIR/work.XXXXXX")
trap 'rm -rf "$work"' EXIT

echo "==> verify the base ISO"
curl -fsS "$MIRROR/SHA256SUMS" -o "$work/SHA256SUMS"
curl -fsS "$MIRROR/SHA256SUMS.gpg" -o "$work/SHA256SUMS.gpg"
gpgv --keyring /usr/share/keyrings/ubuntu-archive-keyring.gpg \
  "$work/SHA256SUMS.gpg" "$work/SHA256SUMS" 2>/dev/null || die "bad signature on SHA256SUMS"
if [[ ! -f $ISO ]]; then
  curl -f -C - "$MIRROR/$BASE_ISO" -o "$ISO.part"
  mv "$ISO.part" "$ISO"
fi
want=$(awk -v f="*$BASE_ISO" '$2 == f {print $1}' "$work/SHA256SUMS")
[[ -n $want ]] || die "$BASE_ISO is not listed (new point release? update BASE_ISO)"
[[ $(sha256sum "$ISO" | cut -d' ' -f1) == "$want" ]] || die "checksum mismatch: $ISO"

echo "==> stage the MountOS files"
cp -a "$HERE/rootfs" "$work/rootfs"

echo "==> fetch the icon theme at a pinned commit"
git init -q "$work/icons"
git -C "$work/icons" fetch -q --depth 1 "$ICONS_REPO" "$ICONS_COMMIT"
git -C "$work/icons" checkout -q FETCH_HEAD
"$work/icons/install.sh" -d "$work/rootfs/usr/share/icons" >/dev/null
cp "$work/icons/COPYING" "$work/rootfs/usr/share/icons/WhiteSur/"
rm -rf "$work/rootfs/usr/share/icons/WhiteSur-light"

echo "==> fetch Clipboard Indicator at a pinned commit"
git init -q "$work/clip"
git -C "$work/clip" fetch -q --depth 1 "$CLIP_REPO" "$CLIP_COMMIT"
git -C "$work/clip" checkout -q FETCH_HEAD
clip=$work/rootfs/usr/share/gnome-shell/extensions/clipboard-indicator@tudmotu.com
mkdir -p "$clip"
cp -r "$work/clip"/{*.js,metadata.json,stylesheet.css,schemas,locale,LICENSE.rst} "$clip/"

echo "==> fetch Dash to Dock at a pinned version"
curl -fsSL "$DOCK_URL" -o "$work/dock.zip"
echo "$DOCK_SHA  $work/dock.zip" | sha256sum -c --quiet || die "checksum mismatch: Dash to Dock"
dock=$work/rootfs/usr/share/gnome-shell/extensions/dash-to-dock@micxgx.gmail.com
unzip -q "$work/dock.zip" -d "$dock"
chmod -R u+rwX,go+rX "$dock"   # one file in the zip is private to its owner

# The logo where Settings expects Ubuntu's: white for dark mode, dark for light.
svg() {
  printf '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="240" height="102"><image width="240" height="102" xlink:href="data:image/png;base64,%s"/></svg>\n' \
    "$(base64 -w0 "$HERE/live/installer/images/$1")"
}
svg logo-dark.png > "$work/rootfs/usr/share/mountos/ubuntu-logo-text-dark.svg"
svg logo.png > "$work/rootfs/usr/share/mountos/ubuntu-logo-text.svg"

mkdir "$work/extra"
tar -C "$work/rootfs" --owner=0 --group=0 --mode='u+rwX,go+rX,go-w' \
  -cf "$work/extra/rootfs.tar" etc usr

cat > "$work/autoinstall.yaml" <<'YAML'
version: 1
# '*' keeps every installer screen interactive. 'source' only preselects the
# smaller "minimized" install.
interactive-sections: ['*']
# An updated installer would not have our name in it (live/installer-name) and
# would call itself Kubuntu.
refresh-installer:
  update: false
source:
  id: ubuntu-desktop-minimal
late-commands:
  - tar -xf /cdrom/extra/rootfs.tar -C /target --no-overwrite-dir
  - curtin in-target -- /usr/local/sbin/mountos-setup
YAML

echo "==> rename the boot menu and refresh its checksum"
xorriso -osirrox on -indev "$ISO" \
  -extract /boot/grub/grub.cfg "$work/grub.cfg" \
  -extract /.disk/info "$work/info" \
  -extract /md5sum.txt "$work/md5sum.txt" 2>/dev/null
chmod u+w "$work/grub.cfg" "$work/info" "$work/md5sum.txt"
sed -i "s/Try or Install Ubuntu/Try or Install $NAME/; s/\"Ubuntu (safe graphics)\"/\"$NAME (safe graphics)\"/" "$work/grub.cfg"
# BIOS machines: start Linux in graphics mode, so the boot screen can show the
# logo instead of text. UEFI is always in graphics mode.
sed -i -e "s/^    set gfxpayload=keep$/    set gfxpayload=\$mode/" \
  -e "0,/^menuentry/s/^menuentry/set mode=keep\nif [ \"\$grub_platform\" = \"pc\" ]; then\n    insmod all_video\n    set mode=1024x768x32,1024x768,auto\nfi\n&/" \
  -e "s/ --- quiet splash$/ --- quiet loglevel=3 splash/" "$work/grub.cfg"   # 3 = no driver errors over the logo; they stay in the journal
[[ $(grep -c 'gfxpayload=\$mode' "$work/grub.cfg") == 2 && $(grep -c 'loglevel=3' "$work/grub.cfg") == 2 ]] ||
  die "the boot menu has changed; update the edits above"
sum=$(md5sum "$work/grub.cfg" | cut -d' ' -f1)
sed -i "s|^[0-9a-f]*  \./boot/grub/grub\.cfg$|$sum  ./boot/grub/grub.cfg|" "$work/md5sum.txt"

# The disc's own name, shown by the installer. The installer needs the quotes.
# VirtualBox reads it too: seeing Ubuntu, it offered an unattended install that
# replaced our boot menu.
sed -i "s/^Ubuntu [^\"]*\"[^\"]*\"/$NAME $VERSION \"$NAME\"/" "$work/info"
grep -q "^$NAME $VERSION \"" "$work/info" || die "unexpected .disk/info: $(cat "$work/info")"
sum=$(md5sum "$work/info" | cut -d' ' -f1)
sed -i "s|^[0-9a-f]*  \./\.disk/info$|$sum  ./.disk/info|" "$work/md5sum.txt"

echo "==> trim the ISO: other-language layers$([[ $KEEP_NVIDIA == 1 ]] || echo ' and offline NVIDIA drivers')"
xorriso -indev "$ISO" -find / -type f 2>/dev/null | tr -d "'" > "$work/files"
pattern='^/casper/minimal(\.standard)?(\.enhanced-secureboot)?\.(de|es|fr|it|pt|ru|zh)\.'
[[ $KEEP_NVIDIA == 1 ]] || pattern="$pattern|^/pool/.*nvidia.*\\.deb$"
mapfile -t drop < <(grep -E "$pattern" "$work/files")
((${#drop[@]})) || die "nothing matched to trim; has the ISO layout changed?"
for f in "${drop[@]}"; do
  awk -v p=".$f" '$2 != p' "$work/md5sum.txt" > "$work/md5sum.new"
  mv "$work/md5sum.new" "$work/md5sum.txt"
done

# Tell the installer that only English is preinstalled now.
xorriso -osirrox on -indev "$ISO" \
  -extract /casper/install-sources.yaml "$work/install-sources.yaml" 2>/dev/null
chmod u+w "$work/install-sources.yaml"
sed -i -E '/^  - (de|es|fr|it|pt|ru|zh)$/d' "$work/install-sources.yaml"
sum=$(md5sum "$work/install-sources.yaml" | cut -d' ' -f1)
sed -i "s|^[0-9a-f]*  \./casper/install-sources\.yaml$|$sum  ./casper/install-sources.yaml|" "$work/md5sum.txt"

echo "==> put the MountOS logo on the installer's boot splash and live session"
# The kernel unpacks initrd archives in order, so files in one added at the end
# replace earlier ones. The original contents are not modified.
xorriso -osirrox on -indev "$ISO" -extract /casper/initrd "$work/initrd" 2>/dev/null
chmod u+w "$work/initrd"
theme=usr/share/plymouth/themes/spinner
mkdir -p "$work/splash/$theme"
cp "$HERE/rootfs/usr/share/mountos/boot-logo.png" "$work/splash/$theme/watermark.png"
# the installer's boot files use the theme called bgrt, so ours takes its place
mkdir -p "$work/splash/usr/share/plymouth/themes/bgrt"
cp "$HERE/rootfs/usr/share/plymouth/themes/mountos/mountos.plymouth" \
  "$work/splash/usr/share/plymouth/themes/bgrt/bgrt.plymouth"
# the text version, used when there are no graphics
mkdir -p "$work/splash/usr/share/plymouth/themes/ubuntu-text"
cp "$HERE/rootfs/usr/share/plymouth/themes/mountos-text/mountos-text.plymouth" \
  "$work/splash/usr/share/plymouth/themes/ubuntu-text/ubuntu-text.plymouth"
# the same logo and wallpaper for the live session, applied by a casper hook
mkdir -p "$work/splash/mountos" "$work/splash/scripts/casper-bottom"
install -m 0755 "$HERE/live/34disable_kde_services" "$work/splash/scripts/casper-bottom/"
cp "$HERE/rootfs/usr/share/mountos/wallpaper.png" "$work/splash/mountos/"
cp "$work/rootfs/usr/share/mountos/"ubuntu-logo-text*.svg "$work/splash/mountos/"
cp -r "$dock" "$work/splash/mountos/"
# the icon theme and pointer for the live session, packed so it takes little memory. The
# installer's launcher asks for an icon called ubiquity.
mkdir "$work/liveicons"
cp -r "$work/rootfs/usr/share/icons"/WhiteSur* "$work/liveicons/"
cp "$work/rootfs/usr/share/icons/hicolor/256x256/apps/mountos-logo.png" "$work/liveicons/WhiteSur/apps/scalable/ubiquity.png"
rm -f "$work/liveicons"/*/icon-theme.cache
curl -fsSL "$CURSOR_URL" -o "$work/cursor.deb"
echo "$CURSOR_SHA  $work/cursor.deb" | sha256sum -c --quiet || die "checksum mismatch: Bibata"
dpkg-deb -x "$work/cursor.deb" "$work/cursor"
cp -r "$work/cursor/usr/share/icons/Bibata-Modern-Ice" "$work/liveicons/"
mksquashfs "$work/liveicons" "$work/splash/mountos/icons.squashfs" -comp zstd -all-root -quiet -no-progress
# the live session's terminal colours, icons and dock apps
mkdir -p "$work/splash/mountos/dconf"
{
  awk '/^\[/ {on = /^\[org\/gnome\/Ptyxis/} on' "$HERE/rootfs/etc/dconf/db/local.d/00-mountos"
  printf '%s\n' "[org/gnome/desktop/interface]" "icon-theme='WhiteSur'" "cursor-theme='Bibata-Modern-Ice'"
  echo "[org/gnome/shell]"
  echo "favorite-apps=['ubuntu-desktop-bootstrap_ubuntu-desktop-bootstrap.desktop', 'firefox_firefox.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Ptyxis.desktop']"
} > "$work/splash/mountos/dconf/00-mountos"
echo "$NAME $VERSION" > "$work/splash/mountos/name"
cp -r "$HERE/live/installer" "$HERE/live/installer-name" "$HERE/live/mountos-installer-name.service" "$work/splash/mountos/"
cp "$HERE/rootfs/usr/share/icons/hicolor/256x256/apps/mountos-logo.png" "$work/splash/mountos/icon.png"
size=$(stat -c %s "$work/initrd")
truncate -s $(((size + 3) / 4 * 4)) "$work/initrd"
(cd "$work/splash" && find . -mindepth 1 | sort | cpio -o -H newc -R 0:0 --quiet | gzip -9) >> "$work/initrd"
sum=$(md5sum "$work/initrd" | cut -d' ' -f1)
sed -i "s|^[0-9a-f]*  \./casper/initrd$|$sum  ./casper/initrd|" "$work/md5sum.txt"

echo "==> pack the new ISO (boot records are copied from the original)"
rm -f "$OUT"
xorriso -indev "$ISO" -outdev "$OUT" \
  -volid "$NAME $VERSION" \
  -map "$work/autoinstall.yaml" /autoinstall.yaml \
  -map "$work/extra" /extra \
  -map "$work/grub.cfg" /boot/grub/grub.cfg \
  -map "$work/info" /.disk/info \
  -map "$work/md5sum.txt" /md5sum.txt \
  -map "$work/install-sources.yaml" /casper/install-sources.yaml \
  -map "$work/initrd" /casper/initrd \
  -rm "${drop[@]}" -- \
  -boot_image any replay

echo "==> done: $OUT"
