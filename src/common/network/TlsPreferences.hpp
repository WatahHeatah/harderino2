// SPDX-FileCopyrightText: 2026 Contributors to Chatterino
//
// SPDX-License-Identifier: MIT

#pragma once

#include <openssl/types.h>

namespace chatterino::tls {

void configureQtClientPreferences();
void configureNativeClientPreferences(SSL_CTX *context);

}  // namespace chatterino::tls
