# TLS modernization

Chatterino uses OpenSSL 3.5 LTS and Qt 6.12 LTS for their maintained release
lines. OpenSSL 3.5 adds hybrid ML-KEM groups for TLS 1.3. The
[Windows build](../BUILDING_ON_WINDOWS.md) uses OpenSSL 3.5.10 and Qt 6.12.1.
The [vcpkg build](../BUILDING_ON_WINDOWS_WITH_VCPKG.md) uses OpenSSL 3.5.10
and Qt 6.12.0, including Qt Base port revision 1.

## Motivation

The December 2, 2026 [NSA advisory announcement](https://www.nsa.gov/Press-Room/Press-Releases-Statements/Press-Release-View/Article/4662430/nsa-advises-immediate-transition-to-post-quantum-cryptography-to-protect-nation/)
urges National Security Systems owners, operators, and vendors to accelerate
their post-quantum transition. Its CNSA 2.0 requirements apply to National
Security Systems. The same day's [joint industry statement](https://openai.com/index/joint-statement-post-quantum-cryptography/)
backs faster migration to NIST post-quantum standards, and
[AWS encourages customers to start or continue migrating](https://aws.amazon.com/blogs/security/accelerating-the-adoption-of-post-quantum-cryptography/).

For TLS specifically, [Microsoft recommends starting with hybrid key exchange](https://techcommunity.microsoft.com/blog/microsoft-security-blog/preparing-for-a-post-quantum-future-with-tls-in-windows/4572619),
and [Cloudflare has deployed hybrid key exchange and recommends X25519MLKEM768](https://developers.cloudflare.com/ssl/post-quantum-cryptography/).
Upgrading Chatterino's TLS dependencies and preferring standardized hybrid
groups is a practical step toward that transition. Chatterino chooses its
own group order, cipher preferences, and initial key share.

## Key exchange

Hybrid groups combine ephemeral elliptic-curve Diffie–Hellman with ML-KEM to
protect key establishment during the post-quantum transition. The UK NCSC
recommends enabling post-quantum key exchange in TLS 1.3 while retaining
classical interoperability.
Hybrid key exchange leaves certificate authentication unchanged.
[NCSC TLS guidance](https://www.ncsc.gov.uk/guidance/using-tls-to-protect-data) ·
[RFC 10024](https://www.rfc-editor.org/rfc/rfc10024.html)

With OpenSSL 3.5 or later, Chatterino offers these groups in order:

```text
*X25519MLKEM768:SecP256r1MLKEM768:SecP384r1MLKEM1024:secp384r1:secp521r1:X25519:secp256r1
```

The two ML-KEM-768 hybrids come first to favor smaller handshake messages
and lower computation costs. The `*` sends only the `X25519MLKEM768` key
share in the initial TLS 1.3 ClientHello, giving hybrid negotiation a stronger
preference. A classical-only server with a group in common can request a share
via HelloRetryRequest at the cost of one additional round trip.
[OpenSSL group configuration](https://docs.openssl.org/3.5/man3/SSL_CTX_set1_curves/) ·
[RFC 8446, Section 4.1.4](https://www.rfc-editor.org/rfc/rfc8446.html#section-4.1.4)

P-384, P-521, X25519, and P-256 provide classical fallback. The configured
list omits X448 and finite-field Diffie–Hellman (FFDHE) to narrow the group
offer. TLS 1.2 finite-field DHE cipher suites remain available where already
enabled.

## Cipher preference

| AES instructions available to the process | TLS 1.3 preference |
| --- | --- |
| Available or unknown | AES-256-GCM, AES-128-GCM, ChaCha20-Poly1305 |
| Unavailable | ChaCha20-Poly1305, AES-256-GCM, AES-128-GCM |

For TLS 1.2 and earlier, apply the same order to enabled ECDHE AEAD suites.
The ordering preserves the enabled cipher set and the relative order of all
other suites. Servers can choose another offered cipher.

AES instructions accelerate AES-GCM's encryption. ChaCha20-Poly1305 can be
faster in software when those instructions are absent. Carryless multiplication
(PCLMULQDQ or PMULL) can also accelerate GCM, but only AES instruction
availability informs this preference. The active OpenSSL provider chooses
its implementation. [RFC 8439](https://www.rfc-editor.org/rfc/rfc8439.html#section-1) ·
[Intel optimization manual](https://cdrdv2-public.intel.com/814198/248966-Optimization-Reference-Manual-V1-049.pdf#page=207)

Chatterino caches one runtime capability check for both native and Qt/OpenSSL
clients. It uses CPUID on x86, the OS auxiliary vector on Linux and FreeBSD
Arm, the processor feature API on Windows Arm, and the AES sysctl on Apple
Silicon. Guests and translated processes use the capabilities visible to
the process. If detection is unavailable, including when Windows cannot
confirm AES with its bundled Arm crypto flag, AES-GCM stays first.

## Compatibility

The preferences apply to desktop Qt connections using OpenSSL, including
IRC and HTTP, and to native secure WebSockets and EventSub. EventSub can
negotiate TLS 1.3 and retains TLS 1.2 compatibility. Certificate checks,
trust stores, signature settings, and SNI stay unchanged.

Older OpenSSL versions use `secp384r1:secp521r1:X25519:secp256r1`.
Native connections also try that list if the hybrid configuration fails
and keep the library's existing groups if both attempts fail. Qt applies
the list when it creates the OpenSSL context. A provider that rejects the
list can cause the connection to fail. Qt backends other than OpenSSL keep
their own defaults.
