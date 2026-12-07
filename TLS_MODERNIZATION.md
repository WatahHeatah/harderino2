# TLS modernization

The Windows Conan build defaults to [OpenSSL 3.5.10 LTS](https://openssl-library.org/source/)
with its upstream shared build and normal assembly support. The OpenSSL
1.1.1 selector remains available. Windows and the current macOS CI package
use [Qt 6.12.1 LTS](https://www.qt.io/blog/qt-6.12.1-released), including Qt
Base, SVG, and Image Formats. The current Linux clang-tidy kit also uses
6.12.1. The aqtinstall source pin supports Qt's
[split package index](https://github.com/miurahr/aqtinstall/issues/959).
The older macOS test kit and system dependencies on Linux remain supported.

The [optional vcpkg configuration](BUILDING_ON_WINDOWS_WITH_VCPKG.md)
uses Qt Base 6.12.0#1, Qt SVG and Qt Image Formats 6.12.0, and OpenSSL
3.5.10. The scoped registry supplies those versions without overriding the
baseline for unrelated ports. Qt Base's OpenSSL feature pulls in OpenSSL,
and FreeType remains enabled to preserve the previous Windows feature set.

## Negotiation defaults

With OpenSSL 3.5 or later, the ordered group list is:

```text
*X25519MLKEM768:SecP256r1MLKEM768:SecP384r1MLKEM1024:secp384r1:secp521r1:X25519:secp256r1
```

The [OpenSSL star marker](https://docs.openssl.org/3.5/man3/SSL_CTX_set1_curves/)
selects X25519MLKEM768 as the only initial share. This favors a hybrid
exchange when a server could otherwise select a ready classical share.
Servers can still request another offered group through
[HelloRetryRequest](https://www.rfc-editor.org/rfc/rfc8446.html), which can
add one round trip for a classical-only TLS 1.3 peer. Hybrid negotiation
does not provide post-quantum certificate authentication.

The ML-KEM-768 hybrids are listed ahead of ML-KEM-1024 to favor smaller
keys and ciphertexts. The classical list keeps P-384, P-521, X25519, and
P-256 for interoperability. Omitting X448 and FFDHE narrows the TLS group
offer. It does not disable TLS 1.2 finite-field DHE cipher suites or imply
that those groups are insecure. [NIST ML-KEM sizes](https://csrc.nist.gov/pubs/fips/203/final)

TLS 1.3 prefers AES-256-GCM, ChaCha20-Poly1305, then AES-128-GCM. Earlier
TLS versions prefer the same order within ECDHE suites. The effective
cipher set and the relative order of the remaining suites are preserved.
Certificate verification, trust stores, signatures, and SNI are unchanged.
The server still selects the cipher and group.

## Connection and provider compatibility

Desktop Qt applies the preferences when using its OpenSSL backend, including
for IRC and HTTP. Alternative Qt backends and embedding hosts keep control
of their defaults. Native preferences cover the secure WebSocket pool and
EventSub. EventSub can negotiate TLS 1.3 and retains its TLS 1.2 minimum.

Older OpenSSL versions use the four classical groups in the order shown.
Native OpenSSL logs the error and tries that list if the hybrid list fails.
If both attempts fail, the original group configuration remains.
Qt applies its backend `Groups` option when it creates the TLS context.
There is no retry through Qt's public configuration API, so a provider
that rejects the hybrid list can still cause the Qt connection to fail.

## Verification

**Contributor testing:** The ordinary Windows x64 Release build used
Qt 6.12.1 and OpenSSL 3.5.10. This follow-up passed all 789 CTests,
portable startup, and standalone import checks. Eight in-tree TLS cases
passed without skips and exercise the real
preference functions through Qt and native OpenSSL. They check wire group
order, the sole initial share, negotiation of each group including classical
HelloRetryRequest, TLS 1.2, cipher set and order, and rejection of an
untrusted synthetic certificate. Native tests use EventSub's TLS minimum
without opening an authenticated EventSub session. Tests report skips when
the Qt backend or provider cannot exercise a case. Contributor probes also
checked OpenSSL 3.3.2 and Schannel. All six EventSub Python tests passed
using the contributor's libclang environment.

**Independent review of the earlier revision:** A fresh Windows build
reproduced the Release build, 784 CTests, portable startup, and the vcpkg
resolution. Independent Qt and native ClientHellos confirmed the exact
group order, single initial share, preserved cipher sets, and local TLS
1.2 and 1.3 negotiation. The independent EventSub Python run could not
reach the test logic because its host lacked `libclang.dll`. Older
OpenSSL runtimes were not independently retested.

**vcpkg contributor testing:** The Windows x64 Release build compiled all
86 packages and the app, tests, and benchmarks with Qt 6.12.0 and OpenSSL
3.5.10. All 789 CTests passed, including the same eight Qt and native TLS
regressions with no skips. All six EventSub Python tests passed. Portable
startup with a Windows-only PATH loaded the packaged Qt OpenSSL backend
and OpenSSL DLLs. All 48 deployed executables and DLLs passed the import
audit. See the [vcpkg Windows guide](BUILDING_ON_WINDOWS_WITH_VCPKG.md) for
the toolchain, build commands, and the CMake compatibility note.

Linux and macOS runtime verification remains outstanding.
