"""Check every pinned Git submodule without invoking Git for Windows' MSYS shell."""

import subprocess
import sys
from pathlib import Path


def git(directory, *args):
    return subprocess.check_output(["git", "-C", str(directory), *args])


def check(directory, prefix=""):
    for entry in git(directory, "ls-tree", "-r", "-z", "HEAD").split(b"\0"):
        if not entry or not entry.startswith(b"160000 commit "):
            continue
        metadata, name = entry.split(b"\t", 1)
        expected = metadata.split()[-1].decode("ascii")
        relative = name.decode("utf-8")
        child = directory / relative
        if not child.is_dir() or child.is_symlink():
            raise ValueError(f"Missing or linked submodule: {prefix}{relative}")
        actual = git(child, "rev-parse", "HEAD").decode("ascii").strip()
        if actual != expected:
            raise ValueError(f"Submodule revision mismatch: {prefix}{relative}: {actual} != {expected}")
        print(f" {actual} {prefix}{relative}")
        check(child, f"{prefix}{relative}/")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve())
