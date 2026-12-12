/*
 * Copyright © 2026 Turing Software, LLC
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * LibVNCClient's cryptography (common/crypto.h) on CommonCrypto, with the Diffie-Hellman arithmetic
 * from the ModularArithmetic package.
 */
#define __STDC_WANT_LIB_EXT1__ 1
#include <CommonCrypto/CommonCrypto.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include "crypto.h"

/* ModularArithmetic's `modularPowerForC`: result = base ^ exponent mod modulus, big-endian, the
   result padded to modulus_length. Returns 0 for a modulus it refuses (even, below 2, too long). */
extern int marionette_modular_power(uint8_t *result, const uint8_t *base, size_t base_length,
                                    const uint8_t *exponent, size_t exponent_length,
                                    const uint8_t *modulus, size_t modulus_length);

int hash_md5(void *out, const void *in, const size_t in_len) {
    if (in_len > UINT32_MAX) return 0;
    CC_MD5(in, (CC_LONG)in_len, out);
    return 1;
}

int hash_sha1(void *out, const void *in, const size_t in_len) {
    if (in_len > UINT32_MAX) return 0;
    CC_SHA1(in, (CC_LONG)in_len, out);
    return 1;
}

void random_bytes(void *out, size_t len) {
    arc4random_buf(out, len);
}

/* One ECB pass with no padding. CommonCrypto's ECB cannot work in place, and LibVNCClient encrypts
   the password challenge in place, so the input is copied first. */
static int ecb(CCOperation operation, CCAlgorithm algorithm, const void *key, size_t key_length,
               void *out, int *out_len, const void *in, size_t in_len) {
    if (in_len == 0 || in_len > INT_MAX) return 0;
    uint8_t *copy = malloc(in_len);
    if (!copy) return 0;
    memcpy(copy, in, in_len);
    size_t moved = 0;
    CCCryptorStatus status = CCCrypt(operation, algorithm, kCCOptionECBMode, key, key_length, NULL,
                                     copy, in_len, out, in_len, &moved);
    memset_s(copy, in_len, 0, in_len);
    free(copy);
    if (status != kCCSuccess) return 0;
    *out_len = (int)moved;
    return 1;
}

/* RFB's DES key is the password with the bits of each byte reversed. */
static int rfbdes(CCOperation operation, void *out, int *out_len, const unsigned char key[8],
                  const void *in, size_t in_len) {
    unsigned char reversed[8];
    for (int i = 0; i < 8; i++) {
        unsigned char b = key[i];
        b = (unsigned char)((b & 0xF0) >> 4 | (b & 0x0F) << 4);
        b = (unsigned char)((b & 0xCC) >> 2 | (b & 0x33) << 2);
        b = (unsigned char)((b & 0xAA) >> 1 | (b & 0x55) << 1);
        reversed[i] = b;
    }
    int result = ecb(operation, kCCAlgorithmDES, reversed, sizeof(reversed), out, out_len, in, in_len);
    memset_s(reversed, sizeof(reversed), 0, sizeof(reversed));
    return result;
}

int encrypt_rfbdes(void *out, int *out_len, const unsigned char key[8], const void *in, const size_t in_len) {
    return rfbdes(kCCEncrypt, out, out_len, key, in, in_len);
}

int decrypt_rfbdes(void *out, int *out_len, const unsigned char key[8], const void *in, const size_t in_len) {
    return rfbdes(kCCDecrypt, out, out_len, key, in, in_len);
}

int encrypt_aes128ecb(void *out, int *out_len, const unsigned char key[16], const void *in, const size_t in_len) {
    return ecb(kCCEncrypt, kCCAlgorithmAES, key, 16, out, out_len, in, in_len);
}

/* Whether 1 < value < prime - 1, both `length` bytes, big-endian, the prime odd: a server's public
   value outside that range (0, 1 or prime - 1) would force the shared secret to a known value. */
static int is_valid_public_value(const uint8_t *value, const uint8_t *prime, size_t length) {
    size_t i = 0;
    while (i + 1 < length && value[i] == 0) i++;
    if (i + 1 == length && value[i] <= 1) return 0;
    /* prime - 1 differs from the odd prime only in its last byte. */
    for (i = 0; i < length; i++) {
        uint8_t limit = i + 1 == length ? (uint8_t)(prime[i] - 1) : prime[i];
        if (value[i] != limit) return value[i] < limit;
    }
    return 0;
}

int dh_generate_keypair(uint8_t *priv_out, uint8_t *pub_out, const uint8_t *gen, const size_t gen_len,
                        const uint8_t *prime, const size_t keylen) {
    if (keylen == 0 || !(prime[keylen - 1] & 1)) return 0;
    random_bytes(priv_out, keylen);
    return marionette_modular_power(pub_out, gen, gen_len, priv_out, keylen, prime, keylen);
}

int dh_compute_shared_key(uint8_t *shared_out, const uint8_t *priv, const uint8_t *pub, const uint8_t *prime,
                          const size_t keylen) {
    if (keylen == 0 || !(prime[keylen - 1] & 1)) return 0;
    if (!is_valid_public_value(pub, prime, keylen)) return 0;
    return marionette_modular_power(shared_out, pub, keylen, priv, keylen, prime, keylen);
}
