#!/usr/bin/env bash
# Build the MountOS installer ISO from the official Ubuntu 26.04 desktop ISO.
#
# Needs:  xorriso curl gpgv ubuntu-keyring git cpio unzip, and Docker
# Usage:  ./build.sh      asks for an ISO you already have, else downloads it
#         ISO=/path/to/ubuntu.iso ./build.sh      skips the question
# No root needed: the system image is taken apart and changed in containers.
# Allow about 25 GB of free disk. Set KEEP=1 to keep the unpacked Ubuntu image in
# Docker, which makes the next build faster, and QUICK=1 for a bigger ISO in
# less time, to try a change.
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
HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=${RELEASE%%.*}                         # the number people see: 26
OUT_DIR=${OUT_DIR:-$HERE/out}
ISO=${ISO:-}
OUT=$OUT_DIR/mountos-$VERSION.iso
die() { echo "error: $*" >&2; exit 1; }
for tool in xorriso curl gpgv git cpio unzip docker gzip sha256sum md5sum tar; do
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
run=mountos-build-$$                          # names of our containers and images
volume=mountos-ubuntu-$RELEASE
cleanup() {
  rm -rf "$work"
  docker rm -f "$run-system" "$run-live" >/dev/null 2>&1 || true
  docker rmi -f "$run-image" >/dev/null 2>&1 || true
  [[ ${KEEP:-0} == 1 ]] || { docker rmi -f "$base" mountos-builder; docker volume rm "$volume"; } >/dev/null 2>&1 || true
}
base=
trap cleanup EXIT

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
    "$(base64 -w0 "$HERE/branding/$1")"
}
svg logo-white.png > "$work/rootfs/usr/share/mountos/ubuntu-logo-text-dark.svg"
svg logo-black.png > "$work/rootfs/usr/share/mountos/ubuntu-logo-text.svg"

cp -rL "$HERE/image" "$HERE/live" "$work/"   # -L: the installer's logos are links to branding/

echo "==> unpack Ubuntu's system image"
# --log-driver none: Docker would write all the data passing through to a log
box() { docker run --rm -i --log-driver none "$@"; }
docker build -q -t mountos-builder - >/dev/null <<'DOCKER'
FROM ubuntu:26.04
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends squashfs-tools squashfs-tools-ng python3
DOCKER
base=mountos-ubuntu:${want:0:12}
if ! docker image inspect "$base" >/dev/null 2>&1; then
  mkdir "$work/casper"
  for f in minimal minimal.standard.live; do
    xorriso -osirrox on -indev "$ISO" -extract "/casper/$f.squashfs" "$work/casper/$f.squashfs" 2>/dev/null
  done
  docker volume rm "$volume" >/dev/null 2>&1 || true
  box -v "$work/casper:/casper:ro" -v "$volume:/w" mountos-builder bash -ec '
    cd /w
    unsquashfs -q -n -xattrs-exclude "^trusted" -d live /casper/minimal.standard.live.squashfs >/dev/null
    unsquashfs -q -n -d base /casper/minimal.squashfs >/dev/null'
  box -v "$volume:/w:ro" mountos-builder tar -C /w/base --xattrs --xattrs-include='security.*' \
    --numeric-owner --exclude=./var/lib/snapd/snaps/* --exclude=./var/lib/snapd/seed/snaps/* -cf - . |
    docker import - "$base" >/dev/null
  rm -rf "$work/casper"
fi

echo "==> turn it into MountOS (downloads about 300 MB)"
mkdir "$work/new"
docker run --name "$run-system" -v "$work:/src:ro" "$base" /bin/bash /src/image/system.sh > "$work/system.log" 2>&1 ||
  { tail -40 "$work/system.log" >&2; die "image/system.sh failed"; }
docker commit "$run-system" "$run-image" >/dev/null
system_size=$(box "$run-image" du -sxB1 / 2>/dev/null | cut -f1)

echo "==> add the live session and the installer"
docker run --name "$run-live" -v "$work:/src:ro" -v "$volume:/ubuntu:ro" "$run-image" \
  /bin/bash /src/image/live.sh > "$work/live.log" 2>&1 ||
  { tail -40 "$work/live.log" >&2; die "image/live.sh failed"; }

echo "==> pack both"
# xz with 1 MB blocks gives the smallest file.
pack='tar2sqfs -q -f -b 1048576 -j "$(nproc)"'
if [[ ${QUICK:-0} == 1 ]]; then pack+=' -c zstd -X level=3 /new'; else pack+=' -c xz -X dictsize=1048576,x86 /new'; fi
docker diff "$run-live" > "$work/live.diff"
docker export "$run-live" | box -v "$work/new:/new" -v "$work/live.diff:/diff:ro" -v "$work/image/layer.py:/layer.py:ro" mountos-builder \
  bash -o pipefail -ec "python3 /layer.py /diff | $pack/minimal.live.squashfs"

cat > "$work/autoinstall.yaml" <<'YAML'
version: 1
# '*' keeps every installer screen interactive.
interactive-sections: ['*']
# An updated installer would not have our name in it (live/installer-name) and
# would call itself Kubuntu.
refresh-installer:
  update: false
source:
  id: mountos
late-commands:
  - curtin in-target -- /usr/local/sbin/mountos-setup
YAML
docker export "$run-system" | box -v "$work/new:/new" -v "$work/image/layer.py:/layer.py:ro" mountos-builder \
  bash -o pipefail -ec "python3 /layer.py | $pack/minimal.squashfs; chown -R $(id -u):$(id -g) /new"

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

echo "==> choose what goes on the disc"
# Out: Ubuntu's own images, offline NVIDIA drivers, and kernel packages that are
# already inside our image.
xorriso -indev "$ISO" -find / -type f 2>/dev/null | tr -d "'" > "$work/files"
pattern='^/casper/minimal\.|^/pool/.*nvidia.*\.deb$|^/pool/.*/linux-(image|modules|headers|main-modules)-7.*\.deb$'
mapfile -t drop < <(grep -E "$pattern" "$work/files")
((${#drop[@]} > 20)) || die "too little to remove; has the ISO layout changed?"
printf '.%s\n' "${drop[@]}" > "$work/dropped"
awk 'NR == FNR {gone[$1]; next} !($2 in gone)' "$work/dropped" "$work/md5sum.txt" > "$work/md5sum.new"
mv "$work/md5sum.new" "$work/md5sum.txt"

# The installer's list of systems to install: just this one.
cat > "$work/new/install-sources.yaml" <<YAML
version: 2
kernel:
  default: linux-generic-hwe-24.04
sources:
- default: true
  id: mountos
  name: {en: $NAME}
  description: {en: A minimal and fast desktop.}
  locale_support: langpack
  path: minimal.squashfs
  size: $system_size
  type: fsimage-layered
  variant: desktop
  variations:
    minimal: {path: minimal.squashfs, size: $system_size}
YAML

echo "==> put the MountOS logo on the installer's boot splash"
# The kernel unpacks initrd archives in order, so files in one added at the end
# replace earlier ones. The original contents are not modified.
xorriso -osirrox on -indev "$ISO" -extract /casper/initrd "$work/new/initrd" 2>/dev/null
chmod u+w "$work/new/initrd"
themes=usr/share/plymouth/themes
mkdir -p "$work/splash/$themes"/{spinner,bgrt,ubuntu-text} "$work/splash/conf/conf.d"
cp "$HERE/rootfs/usr/share/mountos/boot-logo.png" "$work/splash/$themes/spinner/watermark.png"
# the installer's boot files use the theme called bgrt, so ours takes its place
cp "$HERE/rootfs/$themes/mountos/mountos.plymouth" "$work/splash/$themes/bgrt/bgrt.plymouth"
# the text version, used when there are no graphics
cp "$HERE/rootfs/$themes/mountos-text/mountos-text.plymouth" "$work/splash/$themes/ubuntu-text/ubuntu-text.plymouth"
# which image the live session starts from
echo "LAYERFS_PATH=minimal.live.squashfs" > "$work/splash/conf/conf.d/default-layer.conf"
size=$(stat -c %s "$work/new/initrd")
truncate -s $(((size + 3) / 4 * 4)) "$work/new/initrd"
(cd "$work/splash" && find . -mindepth 1 | sort | cpio -o -H newc -R 0:0 --quiet | gzip -9) >> "$work/new/initrd"

for f in install-sources.yaml initrd minimal.squashfs minimal.live.squashfs; do
  sed -i "\|  \./casper/$f\$|d" "$work/md5sum.txt"
  (cd "$work/new" && md5sum "$f") | sed 's|  |  ./casper/|' >> "$work/md5sum.txt"
done

echo "==> pack the new ISO (boot records are copied from the original)"
rm -f "$OUT"
xorriso -indev "$ISO" -outdev "$OUT" \
  -volid "$NAME $VERSION" \
  -rm "${drop[@]}" -- \
  -map "$work/autoinstall.yaml" /autoinstall.yaml \
  -map "$work/grub.cfg" /boot/grub/grub.cfg \
  -map "$work/info" /.disk/info \
  -map "$work/md5sum.txt" /md5sum.txt \
  -map "$work/new" /casper \
  -boot_image any replay

echo "==> done: $OUT"
