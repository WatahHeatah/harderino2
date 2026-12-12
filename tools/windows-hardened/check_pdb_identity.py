"""Check a private MSVC PDB against the RSDS identity from dumpbin."""

import mmap
import struct
import sys
import uuid
from pathlib import Path


def pdb_identity(path: Path) -> tuple[uuid.UUID, int, int]:
    with path.open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as data:
        if data[:32] != b"Microsoft C/C++ MSF 7.00\r\n\x1aDS\x00\x00\x00":
            raise ValueError("expected an MSF 7 PDB")

        block_size, _, _, directory_size, _, block_map = struct.unpack_from("<6I", data, 32)

        def block_count(size):
            return (size + block_size - 1) // block_size

        def read_blocks(index, count, size):
            ids = struct.unpack_from(f"<{block_count(size)}I", index, count)
            return b"".join(data[i * block_size:(i + 1) * block_size] for i in ids)[:size]

        directory = read_blocks(data, block_map * block_size, directory_size)
        (stream_count,) = struct.unpack_from("<I", directory)
        sizes = struct.unpack_from(f"<{stream_count}I", directory, 4)
        cursor = 4 + stream_count * 4
        streams = {}
        for stream, size in enumerate(sizes[:4]):
            if size != 0xFFFFFFFF:
                if stream in (1, 3):
                    streams[stream] = read_blocks(directory, cursor, size)
                cursor += block_count(size) * 4

        info, dbi = streams[1], streams[3]
        return (
            uuid.UUID(bytes_le=info[12:28]),
            struct.unpack_from("<I", info, 8)[0],
            struct.unpack_from("<I", dbi, 8)[0],
        )


if __name__ == "__main__":
    filename, guid, age = sys.argv[1:]
    expected = uuid.UUID(guid), int(age), int(age)
    try:
        actual = pdb_identity(Path(filename))
        if actual != expected:
            sys.exit(f"PDB identity mismatch: {filename}: expected {expected}, got {actual}")
    except (OSError, ValueError, struct.error, KeyError) as exc:
        sys.exit(f"Cannot read PDB identity: {filename}: {exc}")
