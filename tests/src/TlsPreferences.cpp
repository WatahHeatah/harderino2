// SPDX-FileCopyrightText: 2026 Contributors to Chatterino
//
// SPDX-License-Identifier: MIT

#include "common/network/TlsPreferences.hpp"

#include <gtest/gtest.h>
#include <openssl/err.h>
#include <openssl/rsa.h>
#include <openssl/ssl.h>
#include <QEventLoop>
#include <QSslCertificate>
#include <QSslConfiguration>
#include <QSslError>
#include <QSslSocket>
#include <QTcpServer>
#include <QTimer>

#include <algorithm>
#include <array>
#include <memory>
#include <optional>
#include <string_view>
#include <vector>

#if !defined(LIBRESSL_VERSION_NUMBER)
namespace {

using Context = std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)>;
using Session = std::unique_ptr<SSL, decltype(&SSL_free)>;
using Bio = std::unique_ptr<BIO, decltype(&BIO_free)>;
using chatterino::tls::AesHardwareSupport;

constexpr auto HYBRID_VERSION = 0x30500000UL;
const std::vector<unsigned> HYBRID_GROUP_IDS{4588, 4587, 4589, 24, 25, 29, 23};
const std::vector<unsigned> CLASSICAL_GROUP_IDS{24, 25, 29, 23};

struct ClientHello {
    std::vector<unsigned> groups;
    std::vector<unsigned> shares;
    std::vector<unsigned> ciphers;
    int count = 0;
};

unsigned u16(const unsigned char *data)
{
    return (static_cast<unsigned>(data[0]) << 8U) | data[1];
}

int observeHello(SSL *ssl, int *, void *arg)
{
    auto &hello = *static_cast<ClientHello *>(arg);
    if (++hello.count > 1)
    {
        return SSL_CLIENT_HELLO_SUCCESS;
    }

    const unsigned char *data = nullptr;
    auto size = SSL_client_hello_get0_ciphers(ssl, &data);
    for (size_t i = 0; i + 2 <= size; i += 2)
    {
        hello.ciphers.push_back(u16(data + i));
    }
    if (SSL_client_hello_get0_ext(ssl, TLSEXT_TYPE_supported_groups, &data,
                                  &size) == 1 &&
        size >= 2 && u16(data) == size - 2)
    {
        for (size_t i = 2; i + 2 <= size; i += 2)
        {
            hello.groups.push_back(u16(data + i));
        }
    }
    if (SSL_client_hello_get0_ext(ssl, TLSEXT_TYPE_key_share, &data, &size) ==
            1 &&
        size >= 2 && u16(data) == size - 2)
    {
        size_t i = 2;
        while (i + 4 <= size)
        {
            hello.shares.push_back(u16(data + i));
            i += 4 + u16(data + i + 2);
        }
        if (i != size)
        {
            hello.shares.clear();
        }
    }
    return SSL_CLIENT_HELLO_SUCCESS;
}

bool advanceHandshake(SSL *ssl)
{
    ERR_clear_error();
    const int result = SSL_do_handshake(ssl);
    const int error = SSL_get_error(ssl, result);
    const bool canContinue = result == 1 || error == SSL_ERROR_WANT_READ ||
                             error == SSL_ERROR_WANT_WRITE;
    ERR_clear_error();
    return canContinue;
}

bool hasGroups(std::initializer_list<const char *> names)
{
    Context ctx(SSL_CTX_new(TLS_client_method()), SSL_CTX_free);
    const bool supported =
        ctx && std::ranges::all_of(names, [&](auto name) {
            return SSL_CTX_set1_groups_list(ctx.get(), name) == 1;
        });
    ERR_clear_error();
    return supported;
}

enum class Client { Native, Qt };

struct Handshake {
    ClientHello hello;
    int protocol = 0;
    bool untrusted = false;
};

// One in-memory OpenSSL server drives both clients. Qt reaches its BIO
// through an ephemeral loopback socket, so the callback sees Qt's real wire data.
class TlsPreferences : public testing::TestWithParam<Client>
{
protected:
    void SetUp() override;
    Handshake connect(const char *group, int version, bool trust = true,
                      std::optional<AesHardwareSupport> aes =
                          chatterino::tls::aesHardwareSupport());
    void connectNative(Session &server, Bio &transport, bool trust,
                       std::optional<AesHardwareSupport> aes,
                       Handshake &result);
    void connectQt(Session &server, Bio &transport, bool trust,
                   std::optional<AesHardwareSupport> aes, Handshake &result);
    void verifyCipherOffer(AesHardwareSupport aes,
                           const std::array<unsigned, 3> &tls13Order,
                           const std::array<int, 4> &earlierRanks);

    std::unique_ptr<X509, decltype(&X509_free)> cert{X509_new(), X509_free};
    std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> key{nullptr,
                                                            EVP_PKEY_free};
    bool hybrid = false;
};

void TlsPreferences::SetUp()
{
    if (GetParam() == Client::Qt)
    {
#    if QT_VERSION >= QT_VERSION_CHECK(6, 1, 0)
        if (QSslSocket::activeBackend() != QStringLiteral("openssl") ||
            !QSslSocket::sslLibraryVersionString().startsWith(
                QStringLiteral("OpenSSL ")))
        {
            GTEST_SKIP() << "Qt is not using the OpenSSL backend";
        }
        if (static_cast<unsigned long>(QSslSocket::sslLibraryVersionNumber()) !=
            OpenSSL_version_num())
        {
            GTEST_SKIP() << "Qt and the fixture use different OpenSSL versions";
        }
#    else
        GTEST_SKIP() << "Qt has no OpenSSL backend configuration API";
#    endif
    }

    if (!hasGroups({"secp384r1", "secp521r1", "X25519", "secp256r1"}))
    {
        GTEST_SKIP() << "OpenSSL provider lacks the required classical groups";
    }
    hybrid = OpenSSL_version_num() >= HYBRID_VERSION &&
             hasGroups(
                 {"X25519MLKEM768", "SecP256r1MLKEM768", "SecP384r1MLKEM1024"});
    if (GetParam() == Client::Qt && OpenSSL_version_num() >= HYBRID_VERSION &&
        !hybrid)
    {
        GTEST_SKIP()
            << "Qt's deferred Groups option requires the hybrid groups";
    }

    std::unique_ptr<EVP_PKEY_CTX, decltype(&EVP_PKEY_CTX_free)> keygen(
        EVP_PKEY_CTX_new_id(EVP_PKEY_RSA, nullptr), EVP_PKEY_CTX_free);
    EVP_PKEY *generated = nullptr;
    ASSERT_NE(keygen, nullptr);
    ASSERT_EQ(EVP_PKEY_keygen_init(keygen.get()), 1);
    ASSERT_EQ(EVP_PKEY_CTX_set_rsa_keygen_bits(keygen.get(), 2048), 1);
    ASSERT_EQ(EVP_PKEY_keygen(keygen.get(), &generated), 1);
    key.reset(generated);
    ASSERT_NE(cert, nullptr);
    ASSERT_EQ(X509_set_version(cert.get(), 2), 1);
    ASSERT_EQ(ASN1_INTEGER_set(X509_get_serialNumber(cert.get()), 1), 1);
    ASSERT_NE(X509_gmtime_adj(X509_getm_notBefore(cert.get()), -60), nullptr);
    ASSERT_NE(X509_gmtime_adj(X509_getm_notAfter(cert.get()), 3600), nullptr);
    std::unique_ptr<X509_NAME, decltype(&X509_NAME_free)> name(X509_NAME_new(),
                                                               X509_NAME_free);
    ASSERT_NE(name, nullptr);
    ASSERT_EQ(
        X509_NAME_add_entry_by_txt(
            name.get(), "CN", MBSTRING_ASC,
            reinterpret_cast<const unsigned char *>("localhost"), -1, -1, 0),
        1);
    ASSERT_EQ(X509_set_subject_name(cert.get(), name.get()), 1);
    ASSERT_EQ(X509_set_issuer_name(cert.get(), name.get()), 1);
    ASSERT_EQ(X509_set_pubkey(cert.get(), key.get()), 1);
    ASSERT_GT(X509_sign(cert.get(), key.get(), EVP_sha256()), 0);
}

Handshake TlsPreferences::connect(const char *group, int version, bool trust,
                                  std::optional<AesHardwareSupport> aes)
{
    Handshake result;
    Context context(SSL_CTX_new(TLS_server_method()), SSL_CTX_free);
    if (!context || SSL_CTX_use_certificate(context.get(), cert.get()) != 1 ||
        SSL_CTX_use_PrivateKey(context.get(), key.get()) != 1 ||
        SSL_CTX_set_min_proto_version(context.get(), version) != 1 ||
        SSL_CTX_set_max_proto_version(context.get(), version) != 1 ||
        SSL_CTX_set1_groups_list(context.get(), group) != 1)
    {
        ADD_FAILURE() << "Unable to configure the local TLS server";
        return result;
    }

    SSL_CTX_set_client_hello_cb(context.get(), observeHello, &result.hello);
    Session server(SSL_new(context.get()), SSL_free);
    BIO *serverBio = nullptr;
    BIO *wire = nullptr;
    if (!server || BIO_new_bio_pair(&serverBio, 65536, &wire, 65536) != 1)
    {
        ADD_FAILURE() << "Unable to allocate the TLS server transport";
        return result;
    }
    SSL_set_bio(server.get(), serverBio, serverBio);
    SSL_set_accept_state(server.get());
    Bio transport(wire, BIO_free);
    if (GetParam() == Client::Qt)
    {
        this->connectQt(server, transport, trust, aes, result);
    }
    else
    {
        this->connectNative(server, transport, trust, aes, result);
    }
    return result;
}

void TlsPreferences::connectNative(Session &server, Bio &transport, bool trust,
                                   std::optional<AesHardwareSupport> aes,
                                   Handshake &result)
{
    Context context(SSL_CTX_new(TLS_client_method()), SSL_CTX_free);
    ASSERT_NE(context, nullptr);
    // Match EventSub's TLS 1.2 floor while leaving TLS 1.3 available.
    ASSERT_EQ(SSL_CTX_set_min_proto_version(context.get(), TLS1_2_VERSION), 1);
    if (aes)
    {
        chatterino::tls::configureNativeClientPreferences(context.get(), *aes);
    }
    EXPECT_EQ(SSL_CTX_get_min_proto_version(context.get()), TLS1_2_VERSION);
    EXPECT_EQ(SSL_CTX_get_max_proto_version(context.get()), 0);
    SSL_CTX_set_verify(context.get(), SSL_VERIFY_PEER, nullptr);
    if (trust)
    {
        ASSERT_EQ(X509_STORE_add_cert(SSL_CTX_get_cert_store(context.get()),
                                      cert.get()),
                  1);
    }
    Session client(SSL_new(context.get()), SSL_free);
    ASSERT_NE(client, nullptr);
    auto *wire = transport.release();
    SSL_set_bio(client.get(), wire, wire);
    SSL_set_connect_state(client.get());
    for (int i = 0; i < 16; ++i)
    {
        if (!advanceHandshake(client.get()) || !advanceHandshake(server.get()))
        {
            result.untrusted = SSL_get_verify_result(client.get()) ==
                               X509_V_ERR_DEPTH_ZERO_SELF_SIGNED_CERT;
            return;
        }
        if (SSL_is_init_finished(client.get()) &&
            SSL_is_init_finished(server.get()))
        {
            result.protocol = SSL_version(client.get());
            return;
        }
    }
    ADD_FAILURE() << "Local native TLS handshake did not finish";
}

void TlsPreferences::connectQt(Session &server, Bio &transport, bool trust,
                               std::optional<AesHardwareSupport> aes,
                               Handshake &result)
{
    const auto original = QSslConfiguration::defaultConfiguration();
    if (aes)
    {
        chatterino::tls::configureQtClientPreferences(*aes);
    }
    auto configuration = QSslConfiguration::defaultConfiguration();
    QSslConfiguration::setDefaultConfiguration(original);
    EXPECT_EQ(configuration.protocol(), original.protocol());
    EXPECT_EQ(configuration.peerVerifyMode(), original.peerVerifyMode());
    EXPECT_EQ(configuration.caCertificates(), original.caCertificates());
    configuration.setProtocol(QSsl::TlsV1_2OrLater);
    configuration.setPeerVerifyMode(QSslSocket::VerifyPeer);
    configuration.setCaCertificates({});
    if (trust)
    {
        Bio buffer(BIO_new(BIO_s_mem()), BIO_free);
        ASSERT_NE(buffer, nullptr);
        ASSERT_EQ(i2d_X509_bio(buffer.get(), cert.get()), 1);
        char *der = nullptr;
        const auto size = BIO_get_mem_data(buffer.get(), &der);
        const auto certificates =
            QSslCertificate::fromData(QByteArray(der, size), QSsl::Der);
        ASSERT_EQ(certificates.size(), 1);
        configuration.setCaCertificates(certificates);
    }

    QEventLoop loop;
    QSslSocket client;
    client.setSslConfiguration(configuration);
    QTcpServer listener;
    ASSERT_TRUE(listener.listen(QHostAddress::LocalHost));
    QObject::connect(&listener, &QTcpServer::newConnection, &loop, [&] {
        auto *peer = listener.nextPendingConnection();
        QObject::connect(peer, &QTcpSocket::readyRead, &loop, [&, peer] {
            const auto incoming = peer->readAll();
            if (BIO_write(transport.get(), incoming.constData(),
                          static_cast<int>(incoming.size())) != incoming.size())
            {
                ADD_FAILURE() << "TLS fixture transport could not buffer input";
                loop.quit();
                return;
            }
            advanceHandshake(server.get());
            // Drain pending handshake records, including alerts on failure.
            char output[4096];
            for (int n;
                 (n = BIO_read(transport.get(), output, sizeof(output))) > 0;)
            {
                peer->write(output, n);
            }
        });
    });
    QObject::connect(&client, &QSslSocket::encrypted, &loop, [&] {
        const auto protocol = client.sessionProtocol();
        result.protocol = protocol == QSsl::TlsV1_3   ? TLS1_3_VERSION
                          : protocol == QSsl::TlsV1_2 ? TLS1_2_VERSION
                                                      : -1;
        loop.quit();
    });
    QObject::connect(
        &client, &QSslSocket::sslErrors, &loop,
        [&](const QList<QSslError> &errors) {
            result.untrusted =
                std::ranges::any_of(errors, [](const QSslError &error) {
                    return error.error() == QSslError::SelfSignedCertificate;
                });
        });
    QObject::connect(&client, &QSslSocket::errorOccurred, &loop,
                     &QEventLoop::quit);
    QTimer::singleShot(5000, &loop, [&] {
        ADD_FAILURE() << "Local Qt TLS handshake timed out";
        loop.quit();
    });
    client.connectToHostEncrypted(QStringLiteral("127.0.0.1"),
                                  listener.serverPort(),
                                  QStringLiteral("localhost"));
    loop.exec();
}

void TlsPreferences::verifyCipherOffer(
    AesHardwareSupport aes, const std::array<unsigned, 3> &tls13Order,
    const std::array<int, 4> &earlierRanks)
{
    const auto before =
        this->connect("secp384r1", TLS1_2_VERSION, true, std::nullopt);
    const auto after = this->connect("secp384r1", TLS1_2_VERSION, true, aes);
    ASSERT_EQ(before.protocol, TLS1_2_VERSION);
    ASSERT_EQ(after.protocol, TLS1_2_VERSION);
    ASSERT_FALSE(before.hello.ciphers.empty());
    ASSERT_FALSE(after.hello.ciphers.empty());
    EXPECT_TRUE(
        std::ranges::is_permutation(before.hello.ciphers, after.hello.ciphers));

    // Missing suites are filtered out of the expected order. The policy
    // must preserve any restrictions imposed by the OpenSSL configuration.
    std::vector<unsigned> expected13(tls13Order.begin(), tls13Order.end());
    auto observed13 = after.hello.ciphers;
    std::erase_if(expected13, [&](auto id) {
        return std::ranges::find(before.hello.ciphers, id) ==
               before.hello.ciphers.end();
    });
    const auto isPreferred13 = [&](auto id) {
        return std::ranges::find(tls13Order, id) != tls13Order.end();
    };
    std::erase_if(observed13, [&](auto id) {
        return !isPreferred13(id);
    });
    EXPECT_EQ(observed13, expected13);

    // IANA IDs for the pre-TLS 1.3 ECDHE AEAD families.
    const auto earlierRank = [&](unsigned id) {
        switch (id)
        {
            case 0xc02c:
            case 0xc030:
                return earlierRanks[0];  // AES-256-GCM
            case 0xc02b:
            case 0xc02f:
                return earlierRanks[1];  // AES-128-GCM
            case 0xcca9:
            case 0xcca8:
            case 0xccac:
                return earlierRanks[2];  // ChaCha20-Poly1305
            default:
                return earlierRanks[3];
        }
    };
    auto earlier = after.hello.ciphers;
    std::erase_if(earlier, isPreferred13);
    EXPECT_TRUE(std::ranges::is_sorted(earlier, {}, earlierRank));

    auto remainingBefore = before.hello.ciphers;
    auto remainingAfter = after.hello.ciphers;
    const auto preferred = [&](auto id) {
        return isPreferred13(id) || earlierRank(id) != earlierRanks[3];
    };
    std::erase_if(remainingBefore, preferred);
    std::erase_if(remainingAfter, preferred);
    EXPECT_EQ(remainingAfter, remainingBefore);
}

TEST_P(TlsPreferences, CipherOfferPrefersAesWithAcceleration)
{
    this->verifyCipherOffer(AesHardwareSupport::Available,
                            {0x1302, 0x1301, 0x1303}, {0, 1, 2, 3});
}

TEST_P(TlsPreferences, CipherOfferPrefersChaChaWithoutAcceleration)
{
    this->verifyCipherOffer(AesHardwareSupport::Unavailable,
                            {0x1303, 0x1302, 0x1301}, {1, 2, 0, 3});
}

TEST_P(TlsPreferences, CipherOfferDefaultsToAesWhenCapabilityIsUnknown)
{
    this->verifyCipherOffer(AesHardwareSupport::Unknown,
                            {0x1302, 0x1301, 0x1303}, {0, 1, 2, 3});
}

TEST_P(TlsPreferences, ClassicalTls13AndGroupOrder)
{
    for (auto group : {"secp384r1", "secp521r1", "X25519", "secp256r1"})
    {
        SCOPED_TRACE(group);
        const auto result = this->connect(group, TLS1_3_VERSION);
        EXPECT_EQ(result.protocol, TLS1_3_VERSION);
        EXPECT_EQ(result.hello.groups,
                  hybrid ? HYBRID_GROUP_IDS : CLASSICAL_GROUP_IDS);
        EXPECT_EQ(result.hello.shares,
                  std::vector<unsigned>{hybrid ? 4588U : 24U});
        EXPECT_EQ(result.hello.count,
                  !hybrid && std::string_view(group) == "secp384r1" ? 1 : 2);
    }
}

TEST_P(TlsPreferences, HybridTls13UsesOnlyOneInitialShare)
{
    if (!hybrid)
    {
        GTEST_SKIP() << "OpenSSL 3.5 hybrid groups are unavailable";
    }
    for (auto group :
         {"X25519MLKEM768", "SecP256r1MLKEM768", "SecP384r1MLKEM1024"})
    {
        SCOPED_TRACE(group);
        const auto result = this->connect(group, TLS1_3_VERSION);
        EXPECT_EQ(result.protocol, TLS1_3_VERSION);
        EXPECT_EQ(result.hello.groups, HYBRID_GROUP_IDS);
        EXPECT_EQ(result.hello.shares, std::vector<unsigned>{4588});
        EXPECT_EQ(result.hello.count,
                  std::string_view(group) == "X25519MLKEM768" ? 1 : 2);
    }
}

TEST_P(TlsPreferences, RejectsUntrustedCertificate)
{
    const auto result = this->connect("secp384r1", TLS1_2_VERSION, false);
    EXPECT_EQ(result.protocol, 0);
    EXPECT_TRUE(result.untrusted);
}

INSTANTIATE_TEST_SUITE_P(Clients, TlsPreferences,
                         testing::Values(Client::Native, Client::Qt),
                         [](const auto &info) {
                             return info.param == Client::Native ? "Native"
                                                                 : "Qt";
                         });

}  // namespace
#endif
