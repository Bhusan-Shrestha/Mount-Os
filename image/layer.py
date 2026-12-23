"""Clean the tar of a whole container on its way into the ISO.

Usage: layer.py [DIFF] < full.tar > clean.tar

With DIFF, the output of docker diff, keep only what that container changed, in
the form Linux uses for stacked images.
"""
import io
import sys
import tarfile

# Docker lays its own versions over these three, and without the first one the
# new PC could not look up any website. This is what Ubuntu ships.
hosts = b"""127.0.0.1 localhost

::1     ip6-localhost ip6-loopback
fe00::0 ip6-localnet
ff00::0 ip6-mcastprefix
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters
"""
restored = {"etc/resolv.conf": "../run/systemd/resolve/stub-resolv.conf",
            "etc/hosts": hosts, "etc/hostname": b"mountos\n"}

changed, deleted = None, []
if len(sys.argv) > 1:
    changed = set()
    for line in open(sys.argv[1]):
        kind, path = line.rstrip("\n").split(" ", 1)
        if kind == "D":
            deleted.append(path[1:])
        else:
            changed.add(path[1:])
skip = ("dev/", "proc/", "sys/", "run/", "src/", "ubuntu/")


def wanted(name):
    if name == ".dockerenv" or name in restored:   # it would look like a container
        return False
    return changed is None or (name in changed and not f"{name}/".startswith(skip))


with (tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as full,
      tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.PAX_FORMAT) as layer):
    for member in full:
        if wanted(member.name.strip("/")):
            layer.addfile(member, full.extractfile(member) if member.isreg() else None)
    # a device numbered 0,0 hides the file of that name in the image below
    for name in deleted:
        if name not in restored and not f"{name}/".startswith(skip):
            hide = tarfile.TarInfo(name)
            hide.type = tarfile.CHRTYPE
            layer.addfile(hide)
    if changed is None:
        for name, content in restored.items():
            new = tarfile.TarInfo(name)
            if isinstance(content, str):
                new.type, new.linkname = tarfile.SYMTYPE, content
                layer.addfile(new)
            else:
                new.size = len(content)
                layer.addfile(new, io.BytesIO(content))
