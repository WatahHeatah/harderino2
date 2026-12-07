// SPDX-FileCopyrightText: 2026 Contributors to Chatterino
//
// SPDX-License-Identifier: MIT

#include "common/network/TlsPreferences.hpp"

#include <gtest/gtest.h>
#include <openssl/ssl.h>
#include <QSslCipher>
#include <QSslConfiguration>
#include <QSslSocket>

#include <algorithm>
#include <array>
#include <memory>
#include <span>
#include <string>
#include <vector>

namespace {

std::vector<std::string> cipherNames(SSL_CTX *context)
{
    const auto *ciphers = SSL_CTX_get_ciphers(context);
    std::vector<std::string> names;
    for (int i = 0; i < sk_SSL_CIPHER_num(ciphers); ++i)
    {
        names.emplace_back(
            SSL_CIPHER_get_name(sk_SSL_CIPHER_value(ciphers, i)));
    }
    return names;
}

}  // namespace

TEST(TlsPreferences, NativeKeepsProtocolBoundsAndCipherSet)
{
    std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(
        SSL_CTX_new(TLS_client_method()), SSL_CTX_free);
    ASSERT_NE(context, nullptr);
    ASSERT_EQ(SSL_CTX_set_min_proto_version(context.get(), TLS1_2_VERSION), 1);
    ASSERT_EQ(SSL_CTX_set_cipher_list(
                  context.get(),
                  "ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-AES256-GCM-SHA384"),
              1);
    auto before = cipherNames(context.get());

    chatterino::tls::configureNativeClientPreferences(context.get());

    EXPECT_EQ(SSL_CTX_get_min_proto_version(context.get()), TLS1_2_VERSION);
    EXPECT_EQ(SSL_CTX_get_max_proto_version(context.get()), 0);
    auto after = cipherNames(context.get());
    const auto stronger =
        std::ranges::find(after, "ECDHE-RSA-AES256-GCM-SHA384");
    const auto compatible =
        std::ranges::find(after, "ECDHE-RSA-AES128-GCM-SHA256");
    ASSERT_NE(stronger, after.end());
    ASSERT_NE(compatible, after.end());
    EXPECT_LT(stronger - after.begin(), compatible - after.begin());
    std::ranges::sort(before);
    std::ranges::sort(after);
    EXPECT_EQ(before, after);
}

#if QT_VERSION >= QT_VERSION_CHECK(6, 1, 0)
TEST(TlsPreferences, QtKeepsBackendTrustProtocolAndCipherSet)
{
    const auto backend = QSslSocket::activeBackend();
    const auto before = QSslConfiguration::defaultConfiguration();
    chatterino::tls::configureQtClientPreferences();
    const auto after = QSslConfiguration::defaultConfiguration();
    QSslConfiguration::setDefaultConfiguration(before);

    EXPECT_EQ(QSslSocket::activeBackend(), backend);
    EXPECT_EQ(after.protocol(), before.protocol());
    EXPECT_EQ(after.peerVerifyMode(), before.peerVerifyMode());
    EXPECT_EQ(after.caCertificates(), before.caCertificates());
    const auto previous = before.ciphers();
    const auto current = after.ciphers();
    EXPECT_TRUE(std::is_permutation(previous.begin(), previous.end(),
                                    current.begin(), current.end()));
    if (backend != QStringLiteral("openssl"))
    {
        EXPECT_EQ(after.backendConfiguration(), before.backendConfiguration());
    }
}
#endif

#if OPENSSL_VERSION_NUMBER >= 0x30500000L && !defined(LIBRESSL_VERSION_NUMBER)
TEST(TlsPreferences, AdvertisesOnlyOneInitialHybridShare)
{
    using Context = std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)>;
    using Session = std::unique_ptr<SSL, decltype(&SSL_free)>;
    Context clientContext(SSL_CTX_new(TLS_client_method()), SSL_CTX_free);
    Context serverContext(SSL_CTX_new(TLS_server_method()), SSL_CTX_free);
    ASSERT_NE(clientContext, nullptr);
    ASSERT_NE(serverContext, nullptr);
    ASSERT_EQ(
        SSL_CTX_set_min_proto_version(clientContext.get(), TLS1_3_VERSION), 1);
    chatterino::tls::configureNativeClientPreferences(clientContext.get());

    bool observed = false;
    SSL_CTX_set_client_hello_cb(
        serverContext.get(),
        [](SSL *ssl, int *, void *data) {
            *static_cast<bool *>(data) = true;
            const unsigned char *extension = nullptr;
            size_t length = 0;
            // The expected wire IDs are specified independently of the policy.
            constexpr std::array<unsigned char, 16> expectedGroups{
                0, 14, 0x11, 0xec, 0x11, 0xeb, 0x11, 0xed,
                0, 24, 0,    25,   0,    29,   0,    23};
            if (SSL_client_hello_get0_ext(ssl, TLSEXT_TYPE_supported_groups,
                                          &extension, &length) == 1)
            {
                EXPECT_TRUE(std::ranges::equal(expectedGroups,
                                               std::span(extension, length)));
            }
            else
            {
                ADD_FAILURE() << "Missing supported_groups";
            }
            if (SSL_client_hello_get0_ext(ssl, TLSEXT_TYPE_key_share,
                                          &extension, &length) == 1 &&
                length >= 6)
            {
                EXPECT_EQ(extension[2], 0x11);
                EXPECT_EQ(extension[3], 0xec);
                EXPECT_EQ(length,
                          6U + (static_cast<unsigned>(extension[4]) << 8U) +
                              extension[5]);
            }
            else
            {
                ADD_FAILURE() << "Missing initial key share";
            }
            return SSL_CLIENT_HELLO_RETRY;
        },
        &observed);

    Session client(SSL_new(clientContext.get()), SSL_free);
    Session server(SSL_new(serverContext.get()), SSL_free);
    ASSERT_NE(client, nullptr);
    ASSERT_NE(server, nullptr);
    BIO *outbound = nullptr;
    BIO *inbound = nullptr;
    ASSERT_EQ(BIO_new_bio_pair(&outbound, 0, &inbound, 0), 1);
    SSL_set_bio(client.get(), outbound, outbound);
    SSL_set_bio(server.get(), inbound, inbound);
    int result = SSL_connect(client.get());
    ASSERT_EQ(SSL_get_error(client.get(), result), SSL_ERROR_WANT_READ);
    result = SSL_accept(server.get());
    EXPECT_EQ(SSL_get_error(server.get(), result),
              SSL_ERROR_WANT_CLIENT_HELLO_CB);
    EXPECT_TRUE(observed);
}
#endif
