"""Inventory MSVC COFF mitigation sections and relocations in build outputs."""

import argparse
import csv
import json
import mmap
import re
import struct
import uuid
from collections import Counter
from pathlib import Path


LTCG = uuid.UUID("0cb3fe38-d9a5-4dab-ac9b-d6b6222653c2").bytes_le
BIGOBJ = bytes.fromhex("c7a1bad1eebaa94baf20faf66aa4dcb8")
OPTIONS = re.compile(r"(?i)(?<!\S)[/-](gs-?|sdl-?|guard:cf-?|guard:ehcont-?|qspectre[^\s]*)\b-?")
REQUIRED = {"gs", "sdl", "guard:cf", "guard:ehcont"}
EVIDENCE = ("objects", "ltcg_objects", "gfids", "ehcont", "cfg_calls", "stack_cookie_refs")
PNG_LTO_EXCEPTION = "qtbase-everywhere-src-6.12.1/src/gui/image/qpnghandler.cpp"
QFONT_TEST_LTO_EXCEPTION = "qtbase-everywhere-src-6.12.1/tests/auto/gui/text/qfont/tst_qfont.cpp"


def coff(data):
    """Return per-object evidence. Archive headers and import stubs are skipped."""
    if len(data) < 20:
        return {}
    if data[:4] == b"\x00\x00\xff\xff" and data[12:28] == LTCG:
        return {"ltcg_objects": 1}
    if data[:4] == b"\x00\x00\xff\xff" and len(data) >= 56 and data[12:28] == BIGOBJ:
        section_count, sym_offset, sym_count = struct.unpack_from("<III", data, 44)
        header_size, sym_size = 56, 20
    elif data[:2] == b"\x64\x86":
        section_count = struct.unpack_from("<H", data, 2)[0]
        sym_offset, sym_count = struct.unpack_from("<II", data, 8)
        header_size, sym_size = 20, 18
    else:
        return {}

    strings = sym_offset + sym_count * sym_size

    def string_at(offset):
        start = strings + offset
        if start >= len(data):
            return b""
        end = data.find(b"\0", start)
        return data[start:end] if end != -1 else b""

    relocations = []
    evidence = {"objects": 1}
    for offset in range(header_size, header_size + section_count * 40, 40):
        name = data[offset : offset + 8].rstrip(b"\0")
        if name.startswith(b"/") and name[1:].isdigit():
            name = string_at(int(name[1:]))
        section_size, _, reloc_offset = struct.unpack_from("<III", data, offset + 16)
        if section_size and name == b".gfids$y":
            evidence["gfids"] = 1
        if section_size and name == b".gehcont$y":
            evidence["ehcont"] = 1
        reloc_count = struct.unpack_from("<H", data, offset + 32)[0]
        if reloc_offset and reloc_count and name.startswith(b".text"):
            if reloc_count == 65535:
                reloc_count = struct.unpack_from("<I", data, reloc_offset)[0] - 1
                reloc_offset += 10
            relocations.append((reloc_offset, reloc_count))

    if not relocations or not sym_offset:
        return evidence
    cfg_symbols = {b"__guard_dispatch_icall_fptr", b"__guard_check_icall_fptr"}
    gs_symbols = {b"__security_check_cookie", b"__security_cookie", b"__GSHandlerCheck"}
    if not any(data.find(symbol, strings) != -1 for symbol in cfg_symbols | gs_symbols):
        return evidence
    for reloc_offset, reloc_count in relocations:
        for offset in range(reloc_offset, reloc_offset + reloc_count * 10, 10):
            index = struct.unpack_from("<I", data, offset + 4)[0]
            start = sym_offset + index * sym_size
            name = data[start : start + 8]
            if name[:4] == b"\0\0\0\0":
                name = string_at(struct.unpack_from("<I", name, 4)[0])
            if name in cfg_symbols:
                evidence["cfg_calls"] = 1
            elif name in gs_symbols:
                evidence["stack_cookie_refs"] = 1
    return evidence


def archive_members(archive):
    if archive[:8] != b"!<arch>\n":
        return
    offset = 8
    while offset + 60 <= len(archive):
        size = int(archive[offset + 48 : offset + 58])
        start = offset + 60
        if archive[offset : offset + 2] not in (b"/ ", b"//"):
            yield archive[start : start + size]
        offset = start + size + size % 2


def inspect(path):
    with path.open("rb") as file:
        if not path.stat().st_size:
            return Counter()
        with mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
            if path.suffix == ".obj":
                return Counter(coff(data))
            counts = Counter()
            for member in archive_members(data):
                counts.update(coff(member))
            return counts


def output_csv(path, fields, rows):
    with path.open("w", newline="", encoding="utf-8") as report:
        writer = csv.DictWriter(report, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--logs", type=Path, required=True)
    parser.add_argument("roots", type=Path, nargs="+")
    parser.add_argument("--lto", action="store_true")
    args = parser.parse_args()
    rows, commands, summaries = [], [], []
    lto_failures = []
    for root in args.roots:
        group = Counter()
        for path in sorted(root.rglob("*")):
            if path.suffix not in (".lib", ".obj"):
                continue
            counts = inspect(path)
            if counts:
                kind = path.suffix[1:]
                rows.append({"path": str(path), "kind": kind, **{key: counts[key] for key in EVIDENCE}})
                if kind == "obj":
                    group.update(counts)
        summaries.append({"root": str(root), **{key: group[key] for key in EVIDENCE}})
        database = root / "compile_commands.json"
        if database.exists():
            built_compiles = 0
            for item in json.loads(database.read_text(encoding="utf-8")):
                if not item.get("output"):
                    continue
                obj = root / item["output"]
                if not obj.is_file():
                    continue
                flags = {flag.group(0).lower()[1:] for flag in OPTIONS.finditer(item["command"])}
                if Path(item["file"]).suffix.lower() not in {".c", ".cc", ".cpp", ".cxx"}:
                    continue
                prohibited = {flag for flag in flags if flag.endswith("-") or flag.startswith("qspectre")}
                built_compiles += 1
                gl_flags = re.findall(r"(?i)(?<!\S)[/-]gl-?(?=\s|$)", item["command"])
                object_evidence = inspect(obj)
                ir_object = bool(object_evidence["ltcg_objects"])
                full_lto = bool(gl_flags) and all(flag.lower().endswith("gl") for flag in gl_flags)
                source = Path(item["file"]).as_posix().lower()
                is_qtbase = args.lto and root.name == "qtbase"
                is_png_handler = is_qtbase and source.endswith(PNG_LTO_EXCEPTION)
                is_qfont_test = is_qtbase and source.endswith(QFONT_TEST_LTO_EXCEPTION)
                native_exception = (bool(gl_flags) and gl_flags[-1].lower() == "/gl-" and
                                    all(flag.lower() == "/gl" for flag in gl_flags[:-1]) and
                                    bool(object_evidence["objects"]) and not ir_object)
                png_exception = (is_png_handler and native_exception and
                                 "cmake_pch" not in item["command"].lower())
                qfont_exception = is_qfont_test and native_exception
                if is_png_handler and not png_exception:
                    lto_failures.append(f"Qt PNG handler exception missing: {obj}")
                if is_qfont_test and not qfont_exception:
                    lto_failures.append(f"Qt qfont test exception missing: {obj}")
                if args.lto and not ((full_lto and ir_object) or png_exception or qfont_exception):
                    lto_failures.append(str(obj))
                if not args.lto and (gl_flags or ir_object):
                    lto_failures.append(str(obj))
                commands.append({
                    "root": str(root), "file": item["file"],
                    "object": str(obj), "gl": full_lto, "ltcg_object": ir_object,
                    "exception": ("QtGui PNG setjmp boundary" if png_exception else
                                  "Qt qfont test link" if qfont_exception else ""),
                    "required_missing": " ".join(sorted(REQUIRED - flags)),
                    "prohibited": " ".join(sorted(prohibited)),
                })
            if args.lto and not built_compiles:
                lto_failures.append(f"{root}: no built C/C++ compile commands")
        elif args.lto and not (group["ltcg_objects"] and group["objects"]):
            # OpenSSL supplies its NMake command evidence separately. Its build
            # must contain both anonymous /GL objects and native NASM objects.
            lto_failures.append(f"{root}: missing compiler database or mixed OpenSSL objects")
    output_csv(args.logs / "coff-evidence.csv", ("path", "kind", *EVIDENCE), rows)
    output_csv(args.logs / "coff-summary.csv", ("root", *EVIDENCE), summaries)
    output_csv(args.logs / "compiled-command-audit.csv",
               ("root", "file", "object", "gl", "ltcg_object", "exception", "required_missing", "prohibited"),
               commands)
    if lto_failures:
        raise SystemExit("LTO evidence mismatch:\n" + "\n".join(lto_failures[:30]))
    print(f"Inspected {len(rows)} native objects and archives, and {len(commands)} built compiler commands.")
    if any(row["prohibited"] or row["required_missing"] for row in commands):
        raise SystemExit("Unexpected compiler options. See compiled-command-audit.csv.")


if __name__ == "__main__":
    main()
