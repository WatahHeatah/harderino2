"""Verify a pinned source archive and materialize pristine and working trees."""

import argparse
import hashlib
import json
import os
import posixpath
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import tarfile
import tempfile


def sha256(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def verify_tree(root, expected):
    actual = {}
    for path in root.rglob("*"):
        if path.is_symlink() or path.is_junction():
            raise ValueError(f"Source tree has an unexpected link: {path}")
        if path.is_file():
            actual[path.relative_to(root).as_posix()] = sha256(path)
    if actual != expected:
        changed = sorted(name for name in actual.keys() | expected.keys()
                         if actual.get(name) != expected.get(name))
        raise ValueError(f"Source tree differs from its pin: {root}: {changed[:10]}")


def prepare(args):
    if sha256(args.archive) != args.sha256.lower():
        raise ValueError(f"Archive hash mismatch: {args.archive}")
    args.root.mkdir(parents=True, exist_ok=True)
    pristine = args.root / "pristine" / args.source
    working = args.root / "working" / args.source
    for target in (pristine, working):
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_symlink() or target.is_junction():
            raise ValueError(f"Unexpected source link: {target}")

    patches = []
    if args.manifest:
        manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
        if manifest["source"] != args.source:
            raise ValueError("Patch manifest source version does not match")
        for entry in manifest["patches"]:
            patch = (args.manifest.parent / entry["file"]).resolve()
            if patch.parent != args.manifest.parent.resolve() or sha256(patch) != entry["sha256"]:
                raise ValueError(f"Patch integrity check failed: {patch}")
            patches.append((patch, entry["replacements"]))

    with tempfile.TemporaryDirectory(prefix="prepare-", dir=args.root) as temporary:
        stage = Path(temporary)
        expected = {}
        aliases = {}
        with tarfile.open(args.archive) as archive:
            for member in archive:
                path = PurePosixPath(member.name)
                if (path.parts[:1] != (args.source,) or ".." in path.parts
                        or not (member.isfile() or member.isdir()
                                or (args.materialize_symlinks and member.issym()))):
                    raise ValueError(f"Unexpected archive entry: {member.name}")
                if member.isfile():
                    with archive.extractfile(member) as content:
                        expected[PurePosixPath(*path.parts[1:]).as_posix()] = (
                            hashlib.file_digest(content, "sha256").hexdigest()
                        )
                elif member.issym():
                    target = posixpath.normpath(posixpath.join(
                        posixpath.dirname(member.name), member.linkname))
                    if not target.startswith(args.source + "/") or target == member.name:
                        raise ValueError(f"Unsafe source alias: {member.name}")
                    aliases[member.name] = target
            for name, target in aliases.items():
                source_file = archive.getmember(target)
                if not source_file.isfile():
                    raise ValueError(f"Source alias does not name a file: {name}")
                expected[PurePosixPath(name).relative_to(args.source).as_posix()] = (
                    expected[PurePosixPath(target).relative_to(args.source).as_posix()]
                )
            if not pristine.exists():
                archive.extractall(stage,
                                   members=(m for m in archive if m.name not in aliases),
                                   filter="data")
                unpacked = stage / args.source
                for name, target in aliases.items():
                    shutil.copyfile(stage / target, stage / name)
                verify_tree(unpacked, expected)
                unpacked.rename(pristine)
        verify_tree(pristine, expected)

        patched = expected.copy()
        for patch, replacements in patches:
            for name, hashes in replacements.items():
                if patched.get(name) != hashes["before"]:
                    raise ValueError(f"Pinned patch preimage mismatch: {patch}: {name}")
                patched[name] = hashes["after"]

        if working.exists():
            verify_tree(working, patched)
        else:
            candidate = stage / "working"
            shutil.copytree(pristine, candidate)
            git_env = {name: value for name, value in os.environ.items()
                       if not name.upper().startswith("GIT_")}
            git_env["GIT_CEILING_DIRECTORIES"] = str(stage.resolve())
            for patch, replacements in patches:
                for name, hashes in replacements.items():
                    if sha256(candidate / name) != hashes["before"]:
                        raise ValueError(f"Patch preimage mismatch: {patch}: {name}")
                apply = ["git", "-c", "core.autocrlf=false", "-c", "apply.ignoreWhitespace=no",
                         "-c", "core.whitespace=blank-at-eol,blank-at-eof,space-before-tab,cr-at-eol",
                         "apply", "--whitespace=error"]
                subprocess.run([*apply, "--check", str(patch)], cwd=candidate, env=git_env, check=True)
                subprocess.run([*apply, str(patch)], cwd=candidate, env=git_env, check=True)
                for name, hashes in replacements.items():
                    if sha256(candidate / name) != hashes["after"]:
                        raise ValueError(f"Patch postimage mismatch: {patch}: {name}")
            verify_tree(candidate, patched)
            candidate.rename(working)
    print(f"{args.source}: verified {len(expected)} files and {len(patches)} patches")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("sha256")
    parser.add_argument("source")
    parser.add_argument("root", type=Path)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--materialize-symlinks", action="store_true",
                        help="Copy verified internal file aliases on filesystems without symlinks")
    prepare(parser.parse_args())
