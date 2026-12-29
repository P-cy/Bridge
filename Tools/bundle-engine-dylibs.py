#!/usr/bin/env python3
"""Collects non-system macOS dylib dependencies for a staged Wine engine tree,
rewrites Mach-O install names to @loader_path / @rpath, ad-hoc signs every
modified Mach-O binary, and verifies that no build-machine paths remain.
"""
import os
import shutil
import subprocess
import sys
from collections import deque
from pathlib import Path

SYSTEM_PREFIXES = ("/usr/lib/", "/System/Library/")


def is_build_path(path):
    """True for an absolute path that only exists on the build machine."""
    return path.startswith("/") and not path.startswith(SYSTEM_PREFIXES)


def run(cmd, check=True):
    return subprocess.run(cmd, check=check, text=True, capture_output=True)


def is_macho(path: Path) -> bool:
    if path.is_symlink() or not path.is_file():
        return False
    try:
        with open(path, "rb") as f:
            magic = f.read(4)
    except OSError:
        return False
    return magic in (
        b"\xfe\xed\xfa\xce",
        b"\xce\xfa\xed\xfe",
        b"\xfe\xed\xfa\xcf",
        b"\xcf\xfa\xed\xfe",
        b"\xca\xfe\xba\xbe",
        b"\xbe\xba\xfe\xca",
    )


def otool_deps(path: Path):
    out = run(["otool", "-L", str(path)]).stdout.splitlines()[1:]
    deps = []
    for line in out:
        line = line.strip()
        if not line:
            continue
        dep = line.split(" (", 1)[0]
        deps.append(dep)
    return deps


def otool_rpaths(path: Path):
    out = run(["otool", "-l", str(path)]).stdout.splitlines()
    rpaths = []
    for i, line in enumerate(out):
        if "cmd LC_RPATH" in line:
            for j in range(i + 1, min(i + 6, len(out))):
                s = out[j].strip()
                if s.startswith("path "):
                    rpaths.append(s.split("path ", 1)[1].split(" (offset", 1)[0])
                    break
    return rpaths


def resolve_dep(dep: str, referrer: Path, search_dirs):
    if dep.startswith(SYSTEM_PREFIXES):
        return None
    if dep.startswith("@loader_path/"):
        cand = referrer.parent / dep[len("@loader_path/"):]
        if cand.exists():
            return cand
    if dep.startswith("@rpath/"):
        rel = dep[len("@rpath/"):]
        for d in search_dirs:
            cand = Path(d) / rel
            if cand.exists():
                return cand
        return None
    p = Path(dep)
    if p.exists():
        return p
    base = os.path.basename(dep)
    for d in search_dirs:
        cand = Path(d) / base
        if cand.exists():
            return cand
    return None


def main():
    if len(sys.argv) < 2:
        print("Usage: bundle-engine-dylibs.py <engine_root> [extra_lib_dir ...]", file=sys.stderr)
        sys.exit(2)

    root = Path(sys.argv[1]).resolve()
    lib_dir = root / "lib"
    bin_dir = root / "bin"
    unix_dir = root / "lib/wine/x86_64-unix"
    extra_dirs = [Path(d) for d in sys.argv[2:]]
    search_dirs = [lib_dir] + extra_dirs

    lib_dir.mkdir(parents=True, exist_ok=True)

    # Collect initial Mach-O binaries inside the engine tree.
    queue = deque()
    seen_targets = set()
    for folder in (bin_dir, unix_dir, lib_dir):
        if not folder.exists():
            continue
        for item in sorted(folder.iterdir()):
            if is_macho(item):
                queue.append(item)
                seen_targets.add(item.resolve())

    # Recursively copy every non-system transitive dylib into lib_dir.
    copied_names = {p.name for p in lib_dir.iterdir() if p.is_file()}
    while queue:
        target = queue.popleft()
        for dep in otool_deps(target):
            if dep.startswith(SYSTEM_PREFIXES):
                continue
            dep_name = os.path.basename(dep)
            if dep_name == target.name:
                continue
            resolved = resolve_dep(dep, target, search_dirs)
            if resolved is None:
                # Wine's own modules find each other in their own folder.
                if (lib_dir / dep_name).exists() or (unix_dir / dep_name).exists():
                    continue
                print(f"WARNING: Could not resolve {dep} needed by {target}", file=sys.stderr)
                continue
            dst = lib_dir / dep_name
            if dep_name not in copied_names and not dst.exists():
                shutil.copy2(resolved.resolve(), dst)
                os.chmod(dst, 0o755)
                copied_names.add(dep_name)
                queue.append(dst)

    # Rewrite install names & rpaths across lib/, bin/, and lib/wine/x86_64-unix/.
    modified = []

    def ensure_rpath(macho: Path, wanted: str):
        existing = otool_rpaths(macho)
        # Strip build-machine rpaths first.
        for rp in existing:
            if is_build_path(rp):
                run(["install_name_tool", "-delete_rpath", rp, str(macho)], check=False)
        if wanted not in otool_rpaths(macho):
            run(["install_name_tool", "-add_rpath", wanted, str(macho)], check=False)

    # 1. Bundled dylibs in lib/
    for dylib in sorted(lib_dir.iterdir()):
        if not is_macho(dylib):
            continue
        os.chmod(dylib, 0o755)
        run(["install_name_tool", "-id", f"@loader_path/{dylib.name}", str(dylib)])
        ensure_rpath(dylib, "@loader_path")
        for dep in otool_deps(dylib):
            if dep.startswith(SYSTEM_PREFIXES):
                continue
            dep_name = os.path.basename(dep)
            if dep_name == dylib.name:
                continue
            if (lib_dir / dep_name).exists():
                new_ref = f"@loader_path/{dep_name}"
            else:
                continue
            if dep != new_ref:
                run(["install_name_tool", "-change", dep, new_ref, str(dylib)])
        modified.append(dylib)

    # 2. Binaries in bin/
    if bin_dir.exists():
        for exe in sorted(bin_dir.iterdir()):
            if not is_macho(exe):
                continue
            os.chmod(exe, 0o755)
            ensure_rpath(exe, "@loader_path/../lib")
            for dep in otool_deps(exe):
                if dep.startswith(SYSTEM_PREFIXES):
                    continue
                dep_name = os.path.basename(dep)
                if (lib_dir / dep_name).exists():
                    new_ref = f"@rpath/{dep_name}"
                else:
                    continue
                if dep != new_ref:
                    run(["install_name_tool", "-change", dep, new_ref, str(exe)])
            modified.append(exe)

    # 3. Unix Wine modules in lib/wine/x86_64-unix/
    if unix_dir.exists():
        for mod in sorted(unix_dir.iterdir()):
            if not is_macho(mod):
                continue
            os.chmod(mod, 0o755)
            ensure_rpath(mod, "@loader_path/../..")
            for dep in otool_deps(mod):
                if dep.startswith(SYSTEM_PREFIXES):
                    continue
                dep_name = os.path.basename(dep)
                if (lib_dir / dep_name).exists():
                    new_ref = f"@rpath/{dep_name}"
                else:
                    continue
                if dep != new_ref:
                    run(["install_name_tool", "-change", dep, new_ref, str(mod)])
            modified.append(mod)

    # Re-sign all modified Mach-O files ad-hoc (never --options runtime).
    for item in modified:
        run(["codesign", "--force", "--sign", "-", str(item)])

    # Strict audit: fail if ANY Mach-O still references a forbidden path.
    leaks = []
    for folder in (bin_dir, lib_dir, unix_dir):
        if not folder.exists():
            continue
        for item in sorted(folder.iterdir()):
            if not is_macho(item):
                continue
            for dep in otool_deps(item):
                if is_build_path(dep):
                    leaks.append(f"{item.relative_to(root)} -> {dep}")
            for rp in otool_rpaths(item):
                if is_build_path(rp):
                    leaks.append(f"{item.relative_to(root)} LC_RPATH -> {rp}")

    if leaks:
        print("ERROR: Non-relocatable Mach-O references remain:", file=sys.stderr)
        for leak in leaks[:40]:
            print(f"  {leak}", file=sys.stderr)
        sys.exit(1)

    print(f"Successfully bundled and verified {len(modified)} Mach-O files in {root}.")


if __name__ == "__main__":
    main()
