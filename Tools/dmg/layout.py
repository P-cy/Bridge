#!/usr/bin/env python3
"""Writes the .DS_Store that tells Finder how to show the disk image.

Usage: layout.py <mounted image> <background file, relative to the image>

The usual way is to script Finder, which asks for permission and does not work
on a build server. This writes the same file directly.
"""
import os
import plistlib
import struct
import sys

# The lowest 56 points stay empty: Finder covers them for people who show the
# path bar and the status bar.
WINDOW = (720, 518)
TITLE_BAR = 32
ICON = 104
PLACES = {"Bridge.app": (160, 196), "Applications": (560, 196), "Read Me.txt": (122, 364)}


def alias(volume, path):
    """A version 2 alias record, the form Finder expects for the background."""
    def seconds(t):
        return int(t + 2082844800)

    disk, target = os.stat(volume), os.path.join(volume, path)
    info, parent = os.stat(target), os.path.dirname(target)
    name = os.path.basename(volume).encode()
    file = os.path.basename(target).encode()
    created = seconds(disk.st_birthtime)
    body = struct.pack(">h28pI2shI64pII4s4shhI2s10s", 0, name, created, b"H+", 5, os.stat(parent).st_ino,
                       file, info.st_ino, seconds(info.st_birthtime), b"\0" * 4, b"\0" * 4, -1, -1, 0, b"\0" * 2, b"\0" * 10)
    folder = os.path.relpath(parent, volume)

    def tag(kind, data):
        return struct.pack(">hh", kind, len(data)) + data + b"\0" * (len(data) % 2)

    def wide(text):
        return struct.pack(">h", len(text)) + text.encode("utf-16-be")

    body += tag(0, folder.encode())
    body += tag(1, struct.pack(">I", os.stat(parent).st_ino))
    body += tag(2, b":".join([name, folder.encode(), file]))
    body += tag(14, wide(file.decode())) + tag(15, wide(name.decode()))
    body += tag(18, ("/" + path).encode()) + tag(19, b"/Volumes/" + name)
    body += struct.pack(">hh", -1, 0)
    return struct.pack(">4shh", b"\0" * 4, len(body) + 8, 2) + body


def record(name, code, kind, value):
    if kind == b"blob":
        value = struct.pack(">I", len(value)) + value
    return struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + kind + value


def ds_store(records):
    leaf = struct.pack(">II", 0, len(records)) + b"".join(records)
    assert len(leaf) <= 4096
    tree = struct.pack(">5I", 2, 0, len(records), 1, 4096)
    # Blocks: the table itself, the tree header and its only page.
    blocks = [0x800 | 11, 0x20 | 5, 0x1000 | 12]
    free = {n: [1 << n] for n in list(range(6, 11)) + list(range(13, 31))}
    table = struct.pack(">II", len(blocks), 0) + struct.pack(">256I", *blocks, *[0] * (256 - len(blocks)))
    table += struct.pack(">IB4sI", 1, 4, b"DSDB", 1)
    for n in range(32):
        table += struct.pack(">I", len(free.get(n, []))) + b"".join(struct.pack(">I", o) for o in free.get(n, []))
    out = bytearray(0x2000)
    out[0:32] = b"Bud1" + struct.pack(">III", 0x800, 0x800, 0x800) + bytes.fromhex("0000100c000000870000200b00000000")
    out[0x20:0x20 + len(tree)] = tree
    out[0x800:0x800 + len(table)] = table
    out[0x1000:0x1000 + len(leaf)] = leaf
    return struct.pack(">I", 1) + bytes(out)


def main(volume, background):
    window = {
        "ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False, "ShowPathbar": False,
        "ShowSidebar": False, "ContainerShowSidebar": False, "PreviewPaneVisibility": False,
        "WindowBounds": "{{240, 180}, {%d, %d}}" % (WINDOW[0], WINDOW[1] + TITLE_BAR),
    }
    view = {
        "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": alias(volume, background),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "arrangeBy": "none",
        "showIconPreview": False, "showItemInfo": False, "labelOnBottom": True,
        "textSize": 13.0, "iconSize": float(ICON), "scrollPositionX": 0.0, "scrollPositionY": 0.0,
    }
    binary = lambda d: plistlib.dumps(d, fmt=plistlib.FMT_BINARY)
    rows = [(".", b"bwsp", b"blob", binary(window)), (".", b"icvp", b"blob", binary(view)),
            (".", b"icvl", b"type", b"icnv"), (".", b"vSrn", b"long", struct.pack(">I", 1))]
    for name, (x, y) in PLACES.items():
        rows.append((name, b"Iloc", b"blob", struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000)))
    rows.sort(key=lambda r: (r[0].lower(), r[1]))
    with open(os.path.join(volume, ".DS_Store"), "wb") as f:
        f.write(ds_store([record(*r) for r in rows]))


if __name__ == "__main__":
    main(*sys.argv[1:])
