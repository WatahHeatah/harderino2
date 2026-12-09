// SPDX-FileCopyrightText: 2026 Contributors to Chatterino
//
// SPDX-License-Identifier: MIT

#pragma once

#include <openssl/ossl_typ.h>

namespace chatterino::tls {

enum class AesHardwareSupport { Available, Unavailable, Unknown };

AesHardwareSupport aesHardwareSupport();

void configureQtClientPreferences(
    AesHardwareSupport aes = aesHardwareSupport());
void configureNativeClientPreferences(
    SSL_CTX *context, AesHardwareSupport aes = aesHardwareSupport());

}  // namespace chatterino::tls
