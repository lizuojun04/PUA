#!/usr/bin/env python3
"""Android recipe inputs from the active package patches and runtime source files."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def canonical(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def recipe_inputs(runtime, version):
    spec = importlib.util.spec_from_file_location("rtbuild", runtime / "lib/rtbuild.py")
    rtbuild = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rtbuild)
    pins = json.loads((runtime / "patches/pins.json").read_text())
    names, _ = rtbuild.select_dsh_patches(pins, str(runtime / "patches"), "android")

    pins_digest = canonical({"version": version, "patches": {
        name: pins["patches"][name][version] for name in names}})
    series_digest = canonical(names)
    out = [digest(runtime / "build-runtime.sh") + "\n", digest(runtime / "lib/rtbuild.py") + "\n"]

    paths = {"patches/" + name for name in names}
    paths.update(("patches/pins.json", "patches/series"))
    for directory in ("bridge", "boot", "direct", "session-deletion"):
        root = runtime / directory
        if not root.is_dir():
            raise FileNotFoundError(root)
        paths.update(path.relative_to(runtime).as_posix() for path in root.rglob("*")
                     if path.is_file() and not path.is_symlink()
                     and (directory != 'bridge' or 'node_modules' not in path.relative_to(root).parts))

    for path in (runtime / 'bridge/pua-bridge/lib').rglob('*'):
        if path.is_symlink():
            target = path.resolve(strict=True)
            for source in target.rglob('*') if target.is_dir() else [target]:
                if source.is_file():
                    paths.add(source.relative_to(runtime.resolve()).as_posix())
    paths.add("lib/android_recipe.py")
    for name in sorted(paths, key=os.fsencode):
        if name == "patches/pins.json":
            out.append(pins_digest + "  patches/pins.json\n")
        elif name == "patches/series":
            out.append(series_digest + "  patches/series\n")
        else:
            out.append(subprocess.check_output(["sha256sum", "--", name],
                                              cwd=runtime).decode())
    return "".join(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dsh-version", required=True)
    args = parser.parse_args()
    print(recipe_inputs(Path(__file__).resolve().parents[1], args.dsh_version), end="")


if __name__ == "__main__":
    main()
