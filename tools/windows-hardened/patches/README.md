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

Apply the same policy to future Git-based sources. Pin and verify the full
commit ID, validate the pristine checkout against that revision, and extend
the automation to prepare and verify a separate working copy. Remove patches
when upstream makes them unnecessary. Keep release-signature verification
where upstream provides signatures.

ConanCenter's source preparation is part of the locked recipe revision.
Keep local recipe overrides and any additional patches under version control.

## Qt 6.8.3 bundled zlib

`qtbase-zlib-msvc-crt-names.patch` extends bundled zlib's existing CRT name
mappings to MSVC so `/sdl` accepts the file operations. Its
[manifest](qtbase-6.8.3.json) pins the patch and the original and expected
header contents. The build compiles the patched working tree under
`deps/hardened/sources/working/`. The pristine copy under
`deps/hardened/sources/pristine/` remains available for comparison.

OpenSSL uses the signed original archive and has no source patches.
