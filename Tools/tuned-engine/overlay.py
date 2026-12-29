#!/usr/bin/env python3
"""Copy a staged build over an engine folder, replacing only files whose bytes differ.

    overlay.py STAGE ENGINE [--dry-run]

STAGE mirrors ENGINE's layout (bin/, lib/wine/..., share/...). Files that are
identical are left alone, so an engine made as a copy-on-write clone of another
keeps sharing their disk blocks. Prints one line per file added or replaced.
Symbolic links in STAGE are recreated as links.
"""
import argparse
import filecmp
import os
import shutil
import sys
from pathlib import Path


def overlay(stage: Path, engine: Path, dry_run: bool) -> tuple[int, int, int]:
    added = replaced = same = 0
    for root, dirs, files in os.walk(stage):
        relative = Path(root).relative_to(stage)
        for name in sorted(dirs + files):
            source = Path(root) / name
            target = engine / relative / name
            if source.is_symlink():
                link = os.readlink(source)
                if target.is_symlink() and os.readlink(target) == link:
                    same += 1
                    continue
                print(f"link     {relative / name} -> {link}")
                if not dry_run:
                    if target.is_symlink() or target.exists():
                        target.unlink()
                    target.parent.mkdir(parents=True, exist_ok=True)
                    os.symlink(link, target)
                replaced += 1
            elif source.is_dir():
                if not dry_run:
                    target.mkdir(parents=True, exist_ok=True)
            elif target.is_file() and not target.is_symlink() and filecmp.cmp(source, target, shallow=False):
                same += 1
            else:
                existed = target.exists() or target.is_symlink()
                print(f"{'replaced' if existed else 'added   '} {relative / name}")
                if not dry_run:
                    target.parent.mkdir(parents=True, exist_ok=True)
                    if existed:
                        target.unlink()
                    shutil.copy2(source, target)
                if existed:
                    replaced += 1
                else:
                    added += 1
        # os.walk does not descend into directory symlinks, which is what we want.
    return added, replaced, same


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("stage", type=Path)
    parser.add_argument("engine", type=Path)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    if not args.stage.is_dir() or not args.engine.is_dir():
        print("Both STAGE and ENGINE must be existing folders.", file=sys.stderr)
        return 2
    added, replaced, same = overlay(args.stage, args.engine, args.dry_run)
    print(f"{added} added, {replaced} replaced, {same} unchanged" + (" (dry run)" if args.dry_run else ""))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
