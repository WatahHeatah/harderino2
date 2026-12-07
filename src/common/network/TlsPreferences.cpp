// SPDX-FileCopyrightText: 2026 Contributors to Chatterino
//
// SPDX-License-Identifier: MIT

#include "common/network/TlsPreferences.hpp"

#include "common/QLogging.hpp"

#include <openssl/err.h>
#include <openssl/ssl.h>
#include <QList>
#include <QSslCipher>
#include <QSslConfiguration>
#include <QSslSocket>

#include <algorithm>
#include <string>
#include <string_view>
#include <vector>

namespace chatterino::tls {
namespace {

constexpr auto HYBRID_GROUPS =
    "*X25519MLKEM768:SecP256r1MLKEM768:SecP384r1MLKEM1024:"
    "secp384r1:secp521r1:X25519:secp256r1";
constexpr auto CLASSICAL_GROUPS = "secp384r1:secp521r1:X25519:secp256r1";
constexpr long OPENSSL_3_5 = 0x30500000L;

int cipherPriority(std::string_view name)
{
    if (name == "TLS_AES_256_GCM_SHA384")
        return 0;
    if (name == "TLS_CHACHA20_POLY1305_SHA256")
        return 1;
    if (name == "TLS_AES_128_GCM_SHA256")
        return 2;

    if (name.starts_with("ECDHE-"))
    {
        if (name.ends_with("-AES256-GCM-SHA384"))
            return 0;
        if (name.ends_with("-CHACHA20-POLY1305"))
            return 1;
        if (name.ends_with("-AES128-GCM-SHA256"))
            return 2;
    }
    return 3;
}

const char *preferredGroups(long version)
{
    return version >= OPENSSL_3_5 ? HYBRID_GROUPS : CLASSICAL_GROUPS;
}

#if !defined(LIBRESSL_VERSION_NUMBER)
bool tryGroups(SSL_CTX *context, const char *groups, const char *failure)
{
    // Keep unrelated errors and discard errors from this recoverable attempt.
    const bool marked = ERR_set_mark() == 1;
    const bool applied = SSL_CTX_set1_groups_list(context, groups) == 1;
    if (!applied)
    {
        const auto error = ERR_peek_last_error();
        char message[256] = {};
        if (error != 0)
        {
            ERR_error_string_n(error, message, sizeof(message));
        }
        qCWarning(chatterinoNetwork)
            << failure << (error != 0 ? message : "No OpenSSL error reported");
    }
    if (marked)
    {
        ERR_pop_to_mark();
    }
    else
    {
        ERR_clear_error();
    }
    return applied;
}
#endif

std::string cipherList(const std::vector<std::string_view> &names)
{
    std::string result;
    for (auto name : names)
    {
        if (!result.empty())
        {
            result += ':';
        }
        result += name;
    }
    return result;
}

}  // namespace

void configureQtClientPreferences()
{
#if QT_VERSION >= QT_VERSION_CHECK(6, 1, 0)
    if (QSslSocket::activeBackend() != QStringLiteral("openssl") ||
        !QSslSocket::sslLibraryVersionString().startsWith(
            QStringLiteral("OpenSSL ")))
    {
        return;
    }

    auto configuration = QSslConfiguration::defaultConfiguration();
    auto ciphers = configuration.ciphers();
    std::stable_sort(ciphers.begin(), ciphers.end(),
                     [](const QSslCipher &a, const QSslCipher &b) {
                         return cipherPriority(a.name().toStdString()) <
                                cipherPriority(b.name().toStdString());
                     });
    configuration.setCiphers(ciphers);
    configuration.setBackendConfigurationOption(
        "Groups",
        QByteArray(preferredGroups(QSslSocket::sslLibraryVersionNumber())));
    QSslConfiguration::setDefaultConfiguration(configuration);
#endif
}

void configureNativeClientPreferences(SSL_CTX *context)
{
#if !defined(LIBRESSL_VERSION_NUMBER)
    if (OpenSSL_version_num() < OPENSSL_3_5 ||
        !tryGroups(context, HYBRID_GROUPS,
                   "Could not set hybrid TLS groups; trying classical groups."))
    {
        tryGroups(
            context, CLASSICAL_GROUPS,
            "Could not set classical TLS groups; keeping existing groups.");
    }
#endif

    // Keep the effective cipher set, including restrictions from OpenSSL config.
    const auto *ciphers = SSL_CTX_get_ciphers(context);
    std::vector<std::string_view> tls13;
    std::vector<std::string_view> earlier;
    for (int i = 0; i < sk_SSL_CIPHER_num(ciphers); ++i)
    {
        const auto *cipher = sk_SSL_CIPHER_value(ciphers, i);
        auto &list =
            std::string_view(SSL_CIPHER_get_version(cipher)) == "TLSv1.3"
                ? tls13
                : earlier;
        list.emplace_back(SSL_CIPHER_get_name(cipher));
    }
    auto byPriority = [](auto a, auto b) {
        return cipherPriority(a) < cipherPriority(b);
    };
    if (!std::is_sorted(earlier.begin(), earlier.end(), byPriority))
    {
        std::stable_sort(earlier.begin(), earlier.end(), byPriority);
        if (SSL_CTX_set_cipher_list(context, cipherList(earlier).c_str()) != 1)
        {
            qCWarning(chatterinoNetwork)
                << "Could not set OpenSSL TLS cipher preferences";
        }
    }
#if defined(TLS1_3_VERSION)
    if (!std::is_sorted(tls13.begin(), tls13.end(), byPriority))
    {
        std::stable_sort(tls13.begin(), tls13.end(), byPriority);
        if (SSL_CTX_set_ciphersuites(context, cipherList(tls13).c_str()) != 1)
        {
            qCWarning(chatterinoNetwork)
                << "Could not set OpenSSL TLS 1.3 cipher preferences";
        }
    }
#endif
}

}  // namespace chatterino::tls
