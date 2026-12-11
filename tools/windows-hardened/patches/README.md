# Dependency patch policy

Preserve original archives, exact upstream Git revisions, and pristine
extracted trees. Never hand-edit canonical dependency sources or commit a
modified dependency tree. For each necessary change, commit one focused
patch and a manifest recording its purpose, applicable upstream version,
patch SHA-256, and exact input and output file hashes.

The build automation must verify the source first and patch a separate
working copy. For archive sources, the preparation tool validates the
archive hash, uses safe extraction, and checks the extracted files against
the archive. It checks each patch and file preimage, requires Git to accept
the exact context, and verifies the final tree. An existing working copy
must match the expected patched tree and is reused without applying the
patch again. A changed source, patch, or working tree fails the build.
Use a new scratch source directory when replacing an obsolete verified tree.

Apply the same policy to Git-based sources. Verify the full commit ID,
archive the tracked contents of that exact revision, and prepare and
verify a separate working copy. Remove patches
when upstream makes them unnecessary. Keep release-signature verification
where upstream provides signatures.

ConanCenter's source preparation is part of the locked recipe revision.
Keep local recipe overrides and any additional patches under version control.

## Historical Qt 6.8.3 bundled zlib

`qtbase-zlib-msvc-crt-names.patch` extends bundled zlib's existing CRT name
mappings to MSVC so `/sdl` accepts the file operations. Its
[manifest](qtbase-6.8.3.json) pins the patch and the original and expected
header contents. The build compiles the patched working tree under
`deps/hardened/sources/working/`. The pristine copy under
`deps/hardened/sources/pristine/` remains available for comparison.

Qt 6.12.1 does not apply the historical zlib patch. Its bundled zlib 1.4
compiled from the pristine upstream release with the hardened flags.

## Qt 6.12.1 bundled libpng

The [6.12.1 manifest](qtbase-6.12.1.json) selects the upstream two-line
read/write stride fix for MSVC C4146 under SDL. It records the archive
source name, the patch SHA-256, and both file preimages and postimages.
Remove this patch when a later Qt archive includes the change.

## Qt 6.12.1 MSVC Release IPO exceptions

The [QtBase manifest](qtbase-6.12.1.json) also selects two small LTO patches.
The PNG handler patch compiles only `image/qpnghandler.cpp` with `/GL-` and
without the incompatible LTO precompiled header. On MSVC 19.52.37032, the
upstream `readFromResources(corrupt.png)` test repeatedly exited with
`0xC0000409` under `/GL`; changing only this object made the complete Qt image
reader suite pass. QtGui and its other C/C++ objects retain full LTCG.

The qfont test patch compiles only `tst_qfont.cpp` with `/GL-`. Under `/GL`,
the test links against a QtGui-private destructor that the shared library
does not export. The same test passes with only this test object opted out;
production Qt font code remains under LTO. Both patches are inactive when
Release IPO is disabled and preserve the other compiler security flags.

## LibCommuni with Qt 6.12

The [LibCommuni manifest](libcommuni-qt6.12.json) adapts the pinned
submodule to the supported Qt enum and flag macros. The build checks
both the parent Git link and the submodule commit before archiving.
The archived files and patch hunks preserve the commit's CRLF bytes
so the checked preimages and postimages remain exact.

OpenSSL uses the signed original archive and has no source patches.
