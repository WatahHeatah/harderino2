# Modernizing Chatterino's TLS preferences

The Windows Conan build uses [OpenSSL 3.5.10 LTS](https://openssl-library.org/source/)
by default. Its existing OpenSSL 1.1.1 selector remains available for legacy
configurations. Windows and the current macOS CI package use [Qt 6.12.1 LTS](https://www.qt.io/blog/qt-6.12.1-released).
Qt Base, Qt SVG, and Qt Image Formats come from the official Qt distribution.
The current Linux clang-tidy kit also uses 6.12.1. The older macOS test lane,
Linux distribution/container builds, and platform-provided TLS backends remain
supported as before. The aqt source pin lets the existing CI installer read
Qt's [split package indexes](https://github.com/miurahr/aqtinstall/issues/959).

Conan retains its shared upstream OpenSSL build and normal assembly and
hardware acceleration. The optional vcpkg configuration pins OpenSSL
3.5.10 LTS and Qt 6.12.0 LTS. Its scoped registry baseline
`d7174ea7ca8398c3aa270ce7d8e48470913fd71b` includes Qt Base 6.12.0#1,
Qt SVG 6.12.0, and Qt Image Formats 6.12.0. Unrelated ports use the
existing default baseline. macOS and Linux can use package-manager
OpenSSL versions. The minimum supported Qt version is unchanged.

## Negotiation

For OpenSSL 3.5 and newer, the supported groups are, in order:

1. X25519MLKEM768
2. SecP256r1MLKEM768
3. SecP384r1MLKEM1024
4. secp384r1 (P-384)
5. secp521r1 (P-521)
6. X25519
7. secp256r1 (P-256)

The exact [OpenSSL group configuration](https://docs.openssl.org/3.5/man3/SSL_CTX_set1_curves/)
is:

```text
*X25519MLKEM768:SecP256r1MLKEM768:SecP384r1MLKEM1024:secp384r1:secp521r1:X25519:secp256r1
```

Only X25519MLKEM768 receives an initial key share. This gives hybrid
negotiation a stronger practical preference when a server could otherwise
immediately select X25519. A classical-only TLS 1.3 server can still
request any mutually supported classical group through HelloRetryRequest,
potentially adding one handshake round trip. Hybrid key exchange is not
mandatory. TLS 1.2 has no TLS 1.3 key-share extension.

The hybrid constructions combine a classical elliptic-curve exchange with
ML-KEM. The [ML-KEM standard](https://csrc.nist.gov/pubs/fips/203/final)
specifies larger encapsulation keys and ciphertexts for ML-KEM-1024 than
for ML-KEM-768 (1,568 bytes each versus 1,184 and 1,088 bytes). Preferring
the two ML-KEM-768 hybrids limits size and typical computation when servers
support them. This is a preference decision, not a benchmark of application
latency. Classical groups preserve access to servers that have not
deployed a hybrid. P-521 keeps the higher-strength NIST curve available.
P-384, P-521, X25519, and P-256 provide the intended classical choices.
Omitting X448 and FFDHE bounds the group offer and focuses on these choices.
It is not a judgment that X448 or FFDHE is insecure. Omitting FFDHE named
groups does not itself disable TLS 1.2 finite-field DHE cipher suites.

The TLS 1.3 cipher order is AES-256-GCM, ChaCha20-Poly1305, then AES-128-GCM.
OpenSSL already supplies this order with ordinary defaults. For earlier
TLS versions, ECDHE AES-256-GCM comes first, then ECDHE ChaCha20-Poly1305 and
ECDHE AES-128-GCM. Other enabled ciphers keep their relative order.
Preferring 256-bit symmetric keys provides extra margin where interoperable
while retaining AES-128-GCM and other existing ciphers. The implementation
reorders the effective cipher set and does not add suites that the library
or application disabled. See [OpenSSL cipher configuration](https://docs.openssl.org/3.5/man3/SSL_CTX_set_cipher_list/)
and [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446.html).

Client preferences do not guarantee the server's selected cipher or group.
Hybrid key exchange does not provide post-quantum certificate authentication.
Certificate verification, certificate trust, signature algorithms, and SNI
continue through the same paths.

## Connection paths and compatibility

The desktop applies Qt preferences to its default SSL configuration when
Qt selects the OpenSSL backend. That covers Twitch IRC through LibCommuni,
the shared HTTP manager, image and emote downloads, updates, and other Qt
HTTPS clients. Qt uses its existing backend selection. Other backends and
Qt versions without backend selection keep their defaults. The embedding
API leaves application-wide Qt configuration to its host.

The native preferences apply to the secure WebSocket pool (PubSub, live
emote updates, Lua WebSockets) and EventSub. EventSub now permits TLS 1.3
with TLS 1.2 fallback. Other connection paths keep their existing protocol
bounds. Twitch IRC remains compatible with TLS 1.2. For older OpenSSL,
the requested preference is P-384, P-521, X25519, and P-256. No hybrid name
or explicit key-share marker is sent to older libraries. Native group
configuration failures are logged. Standard OpenSSL 3.5.10 is the intended
configuration for all three hybrids. A provider or build may limit
algorithm availability. Qt's OpenSSL backend validates its group options
when it builds the connection's TLS context.

## Windows verification

The original dependency versions were reproduced with a standalone Qt
and OpenSSL ClientHello probe on Windows. Qt 6.8.3 and OpenSSL 3.3.2
advertised X25519, P-256, X448, P-521, P-384, and FFDHE2048 through
FFDHE8192 with an X25519 initial share. The original TLS 1.2-only EventSub
context sent no key share. With the compatibility preferences enabled on
those libraries, both probe paths advertised P-384, P-521, X25519, and
P-256 with a P-384 share, and retained their original cipher sets.

The Linux and macOS workflow configurations and Qt kit availability were
reviewed. Runtime results below are limited to Windows.

## Windows wire results with the new dependencies

The ordinary Conan build resolved OpenSSL 3.5.10 from Conan Center and built
the official source with assembly enabled. Qt 6.12.1 came from the official
Windows MSVC archives. The native probe reported 3.5.10 in both headers and
runtime, and the Qt probe selected the OpenSSL backend and loaded 3.5.10.

| ClientHello with Qt 6.12.1 / OpenSSL 3.5.10 | Supported group IDs in order | Initial share IDs |
| --- | --- | --- |
| Unmodified Qt and native preferences | 4588, 29, 23, 30, 24, 25, 256, 257 | 4588, 29 |
| Modernized Qt and native preferences | 4588, 4587, 4589, 24, 25, 29, 23 | 4588 |

The offered cipher set was identical before and after on each 3.5.10 probe.
The first TLS 1.3 cipher IDs stayed `0x1302, 0x1303, 0x1301`. The first six
pre-TLS-1.3 native cipher IDs changed from
`0xc02c, 0xc030, 0x009f, 0xcca9, 0xcca8, 0xccaa` to
`0xc02c, 0xc030, 0xcca9, 0xcca8, 0xc02b, 0xc02f`. Qt also kept its
existing ECDHE-PSK ChaCha20-Poly1305 cipher and moved it into the ECDHE
ChaCha20 block. The captures compare library defaults and configured
preferences on the same platform. Library upgrades can independently
change defaults and protocol signaling.

Each client negotiated TLS 1.3 with servers restricted to each of the seven
groups in turn. The server traces confirmed HelloRetryRequest for each of
the six groups without an initial share, including all four classical
groups. Both clients negotiated all three TLS 1.3 ciphers and all three
preferred TLS 1.2 ECDHE-RSA cipher families in separate local handshakes.
The native probe used the same TLS 1.2 minimum as EventSub. Unauthenticated
Qt connections to Twitch IRC on ports 443 and 6697 negotiated TLS 1.2
with ECDHE-RSA-AES128-GCM-SHA256. No IRC messages or account credentials
were sent. Authenticated Twitch and non-Windows runtime behavior were
outside these checks.

The Schannel before-and-after probes had identical supported groups,
initial key shares, and cipher lists. The vcpkg x64 Windows dry runs
resolved all three Qt 6.12.0 ports and OpenSSL 3.5.10 with the default
features and with tests and benchmarks enabled. Removing the four manifest
version overrides left both plans unchanged, including port revisions,
features, and dependency edges. Compared with Qt 6.8.3, the Qt upgrade
adds md4c 0.5.2 while retaining all existing non-Qt port versions. The
vcpkg configuration was not compiled or runtime-tested.
The Windows Conan and CMake Release build used the official Qt 6.12.1 SDK, and the
packaged application started in fresh portable mode with a Windows-only
PATH. It loaded the packaged Qt OpenSSL backend and the 3.5.10 SSL and
crypto DLLs. The import check resolved imports for all 34 packaged PE files.
All 784 CTests passed with the upstream loopback fixtures, including the
three TLS preference tests. The EventSub Python suite passed all six tests.
The OpenSSL 1.1.1 selector remains available. The tested older OpenSSL
configuration was 3.3.2.

To reproduce the Windows build, use the [Windows guide](BUILDING_ON_WINDOWS.md)
with official Qt 6.12.1 and the standard Conan recipe. For Ninja, use
`-c tools.cmake.cmaketoolchain:generator=Ninja` in the Conan command and
`-G Ninja -DBUILD_TESTS=ON` for CMake. Run CTest with the regular upstream
HTTP and WebSocket test fixtures as in the Windows test workflow.
