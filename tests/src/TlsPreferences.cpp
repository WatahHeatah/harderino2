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
#include <memory>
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
