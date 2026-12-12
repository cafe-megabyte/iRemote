/*
 * Copyright © 2026 Turing Software, LLC
 * SPDX-License-Identifier: Apache-2.0
 *
 * libssh2's cryptography on Apple's: CommonCrypto for hashes, HMAC and the AES and 3DES ciphers;
 * CryptoKit and the Security framework, through the SSH2Crypto target, for RSA, ECDSA, Ed25519,
 * ECDH and X25519; ModularArithmetic for Diffie-Hellman. libssh2's crypto.h includes this header
 * when LIBSSH2_APPLE is defined (see config/libssh2_config.h); docs/HACKING-CRYPTO in libssh2
 * describes what each definition is for.
 *
 * Left out: AES-GCM, which libssh2 hands over a block at a time and CryptoKit only does whole;
 * DSA, Blowfish, RC4 and CAST, which OpenSSH no longer offers; security keys (sk-*).
 */
#ifndef MARIONETTE_LIBSSH2_APPLE_H
#define MARIONETTE_LIBSSH2_APPLE_H

#include <CommonCrypto/CommonCrypto.h>
#include <stddef.h>
#include <stdint.h>

#define LIBSSH2_CRYPTO_ENGINE libssh2_no_crypto

#define LIBSSH2_MD5 1
#define LIBSSH2_HMAC_RIPEMD 0
#define LIBSSH2_HMAC_SHA256 1
#define LIBSSH2_HMAC_SHA512 1
#define LIBSSH2_AES_CBC 1
#define LIBSSH2_AES_CTR 1
#define LIBSSH2_AES_GCM 0
#define LIBSSH2_BLOWFISH 0
#define LIBSSH2_RC4 0
#define LIBSSH2_CAST 0
#define LIBSSH2_3DES 1
#define LIBSSH2_RSA 1
#define LIBSSH2_RSA_SHA1 1
#define LIBSSH2_RSA_SHA2 1
#define LIBSSH2_DSA 0
#define LIBSSH2_ECDSA 1
#define LIBSSH2_ED25519 1

#include "crypto_config.h"

#define MD5_DIGEST_LENGTH CC_MD5_DIGEST_LENGTH
#define SHA_DIGEST_LENGTH CC_SHA1_DIGEST_LENGTH
#define SHA256_DIGEST_LENGTH CC_SHA256_DIGEST_LENGTH
#define SHA384_DIGEST_LENGTH CC_SHA384_DIGEST_LENGTH
#define SHA512_DIGEST_LENGTH CC_SHA512_DIGEST_LENGTH

#define EC_MAX_POINT_LEN ((528 * 2 / 8) + 1)

/* MARK: - Set-up */

#define libssh2_crypto_init() ((void)0)
#define libssh2_crypto_exit() ((void)0)
#define libssh2_prepare_iovec(vec, len) /* Nothing to prepare. */
#define _libssh2_random(buf, len) _libssh2_apple_random((buf), (len))
int _libssh2_apple_random(void *buf, size_t len);

/* MARK: - Hashes */

/* The update and final macros take the context itself, as in OpenSSL's back end. */
#define libssh2_sha1_ctx CC_SHA1_CTX
#define libssh2_sha1_init(ctx) (CC_SHA1_Init(ctx) == 1)
#define libssh2_sha1_update(ctx, data, len) (CC_SHA1_Update(&(ctx), (data), (CC_LONG)(len)) == 1)
#define libssh2_sha1_final(ctx, out) (CC_SHA1_Final((out), &(ctx)) == 1)
#define libssh2_sha1(data, len, out) _libssh2_apple_hash(kCCHmacAlgSHA1, (data), (len), (out))

#define libssh2_sha256_ctx CC_SHA256_CTX
#define libssh2_sha256_init(ctx) (CC_SHA256_Init(ctx) == 1)
#define libssh2_sha256_update(ctx, data, len) (CC_SHA256_Update(&(ctx), (data), (CC_LONG)(len)) == 1)
#define libssh2_sha256_final(ctx, out) (CC_SHA256_Final((out), &(ctx)) == 1)
#define libssh2_sha256(data, len, out) _libssh2_apple_hash(kCCHmacAlgSHA256, (data), (len), (out))

#define libssh2_sha384_ctx CC_SHA512_CTX
#define libssh2_sha384_init(ctx) (CC_SHA384_Init(ctx) == 1)
#define libssh2_sha384_update(ctx, data, len) (CC_SHA384_Update(&(ctx), (data), (CC_LONG)(len)) == 1)
#define libssh2_sha384_final(ctx, out) (CC_SHA384_Final((out), &(ctx)) == 1)
#define libssh2_sha384(data, len, out) _libssh2_apple_hash(kCCHmacAlgSHA384, (data), (len), (out))

#define libssh2_sha512_ctx CC_SHA512_CTX
#define libssh2_sha512_init(ctx) (CC_SHA512_Init(ctx) == 1)
#define libssh2_sha512_update(ctx, data, len) (CC_SHA512_Update(&(ctx), (data), (CC_LONG)(len)) == 1)
#define libssh2_sha512_final(ctx, out) (CC_SHA512_Final((out), &(ctx)) == 1)
#define libssh2_sha512(data, len, out) _libssh2_apple_hash(kCCHmacAlgSHA512, (data), (len), (out))

#define libssh2_md5_ctx CC_MD5_CTX
#define libssh2_md5_init(ctx) _libssh2_apple_md5_init(ctx)
#define libssh2_md5_update(ctx, data, len) _libssh2_apple_md5_update(&(ctx), (data), (len))
#define libssh2_md5_final(ctx, out) _libssh2_apple_md5_final(&(ctx), (out))

/* One-shot hash; returns 0 on success, as libssh2 expects of these. */
int _libssh2_apple_hash(CCHmacAlgorithm algorithm, const void *data, size_t len, unsigned char *out);
int _libssh2_apple_md5_init(CC_MD5_CTX *ctx);
int _libssh2_apple_md5_update(CC_MD5_CTX *ctx, const void *data, size_t len);
int _libssh2_apple_md5_final(CC_MD5_CTX *ctx, unsigned char *out);

/* MARK: - HMAC */

typedef struct {
    CCHmacContext context;
} libssh2_hmac_ctx;

/* MARK: - Ciphers */

typedef enum {
    _libssh2_apple_aes128_cbc = 1,
    _libssh2_apple_aes192_cbc,
    _libssh2_apple_aes256_cbc,
    _libssh2_apple_aes128_ctr,
    _libssh2_apple_aes192_ctr,
    _libssh2_apple_aes256_ctr,
    _libssh2_apple_3des_cbc,
} _libssh2_apple_cipher;

#define _libssh2_cipher_type(name) _libssh2_apple_cipher name
#define _libssh2_cipher_ctx CCCryptorRef
#define _libssh2_cipher_aes128 _libssh2_apple_aes128_cbc
#define _libssh2_cipher_aes192 _libssh2_apple_aes192_cbc
#define _libssh2_cipher_aes256 _libssh2_apple_aes256_cbc
#define _libssh2_cipher_aes128ctr _libssh2_apple_aes128_ctr
#define _libssh2_cipher_aes192ctr _libssh2_apple_aes192_ctr
#define _libssh2_cipher_aes256ctr _libssh2_apple_aes256_ctr
#define _libssh2_cipher_3des _libssh2_apple_3des_cbc
/* ChaCha20-Poly1305 is libssh2's own (chacha.c, poly1305.c) and never reaches this back end. */
#define _libssh2_cipher_chacha20 ((_libssh2_apple_cipher)0)
#define _libssh2_cipher_dtor(ctx) _libssh2_apple_cipher_dtor(ctx)
void _libssh2_apple_cipher_dtor(_libssh2_cipher_ctx *ctx);

/* MARK: - Big numbers and Diffie-Hellman */

/* An unsigned big-endian number without leading zeros. */
typedef struct {
    unsigned char *bytes;
    size_t length;
} _libssh2_bn;

#define _libssh2_bn_ctx int
#define _libssh2_bn_ctx_new() 0
#define _libssh2_bn_ctx_free(ctx) ((void)(ctx))
#define _libssh2_bn_init() _libssh2_apple_bn_init()
#define _libssh2_bn_init_from_bin() _libssh2_apple_bn_init()
#define _libssh2_bn_set_word(bn, word) _libssh2_apple_bn_set_word((bn), (word))
#define _libssh2_bn_from_bin(bn, len, bin) _libssh2_apple_bn_from_bin((bn), (len), (bin))
#define _libssh2_bn_to_bin(bn, bin) _libssh2_apple_bn_to_bin((bn), (bin))
#define _libssh2_bn_bytes(bn) ((bn)->length)
#define _libssh2_bn_bits(bn) _libssh2_apple_bn_bits(bn)
#define _libssh2_bn_free(bn) _libssh2_apple_bn_free(bn)

_libssh2_bn *_libssh2_apple_bn_init(void);
int _libssh2_apple_bn_set_word(_libssh2_bn *bn, unsigned long word);
int _libssh2_apple_bn_from_bin(_libssh2_bn *bn, size_t len, const unsigned char *bin);
int _libssh2_apple_bn_to_bin(const _libssh2_bn *bn, unsigned char *bin);
unsigned long _libssh2_apple_bn_bits(const _libssh2_bn *bn);
void _libssh2_apple_bn_free(_libssh2_bn *bn);

#define LIBSSH2_DH_GEX_MINGROUP 2048
#define LIBSSH2_DH_GEX_OPTGROUP 4096
#define LIBSSH2_DH_GEX_MAXGROUP 8192
/* What ModularArithmetic's marionette_modular_power takes. */
#define LIBSSH2_DH_MAX_MODULUS_BITS 16384

#define _libssh2_dh_ctx _libssh2_bn *
#define libssh2_dh_init(dhctx) _libssh2_dh_init(dhctx)
#define libssh2_dh_key_pair(dhctx, public, g, p, group_order, bnctx) \
    _libssh2_dh_key_pair(dhctx, public, g, p, group_order)
#define libssh2_dh_secret(dhctx, secret, f, p, bnctx) _libssh2_dh_secret(dhctx, secret, f, p)
#define libssh2_dh_dtor(dhctx) _libssh2_dh_dtor(dhctx)

void _libssh2_dh_init(_libssh2_dh_ctx *dhctx);
int _libssh2_dh_key_pair(_libssh2_dh_ctx *dhctx, _libssh2_bn *public, _libssh2_bn *g, _libssh2_bn *p,
                         int group_order);
int _libssh2_dh_secret(_libssh2_dh_ctx *dhctx, _libssh2_bn *secret, _libssh2_bn *f, _libssh2_bn *p);
void _libssh2_dh_dtor(_libssh2_dh_ctx *dhctx);

/* MARK: - Public-key algorithms */

/* Every key is an SSH2Crypto key behind an opaque pointer. */
typedef struct _libssh2_apple_key _libssh2_apple_key;

#define libssh2_rsa_ctx _libssh2_apple_key
#define libssh2_ecdsa_ctx _libssh2_apple_key
#define libssh2_ed25519_ctx _libssh2_apple_key
/* An ECDH key exchange's private half. */
#define _libssh2_ec_key _libssh2_apple_key

#define _libssh2_rsa_free(ctx) marionette_ssh2_key_release(ctx)
#define _libssh2_ecdsa_free(ctx) marionette_ssh2_key_release(ctx)
#define _libssh2_ed25519_free(ctx) marionette_ssh2_key_release(ctx)

/* The values are SSH2Crypto's `Curve`. */
typedef enum {
    LIBSSH2_EC_CURVE_NISTP256 = 2,
    LIBSSH2_EC_CURVE_NISTP384 = 3,
    LIBSSH2_EC_CURVE_NISTP521 = 4,
} libssh2_curve_type;

/* MARK: - SSH2Crypto */

/* Implemented in Swift (Sources/SSH2Crypto/EntryPoints.swift). Keys returned hold a reference that
   marionette_ssh2_key_release gives back; buffers returned are malloc'd. Checks return 0 for valid. */
void marionette_ssh2_key_release(void *key);
int marionette_ssh2_key_kind(void *key);
unsigned char *marionette_ssh2_key_public_blob(void *key, size_t *length);
void *marionette_ssh2_rsa_public(const unsigned char *e, size_t e_len, const unsigned char *n, size_t n_len);
void *marionette_ssh2_rsa_private(const unsigned char *n, size_t n_len, const unsigned char *e, size_t e_len,
                                  const unsigned char *d, size_t d_len, const unsigned char *p, size_t p_len,
                                  const unsigned char *q, size_t q_len, const unsigned char *coeff, size_t coeff_len);
void *marionette_ssh2_ecdsa_public(int curve, const unsigned char *point, size_t point_len);
void *marionette_ssh2_ecdsa_private(int curve, const unsigned char *point, size_t point_len,
                                    const unsigned char *scalar, size_t scalar_len);
void *marionette_ssh2_ed25519_public(const unsigned char *raw, size_t raw_len);
void *marionette_ssh2_ed25519_private(const unsigned char *seed, size_t seed_len,
                                      const unsigned char *public_key, size_t public_len);
void *marionette_ssh2_pem_key(const char *text, size_t text_len, const char *passphrase, int *failure);
int marionette_ssh2_rsa_verify(void *key, size_t digest_len, const unsigned char *sig, size_t sig_len,
                               const unsigned char *m, size_t m_len);
int marionette_ssh2_ecdsa_verify(void *key, const unsigned char *r, size_t r_len, const unsigned char *s,
                                 size_t s_len, const unsigned char *m, size_t m_len);
int marionette_ssh2_ed25519_verify(void *key, const unsigned char *sig, size_t sig_len,
                                   const unsigned char *m, size_t m_len);
unsigned char *marionette_ssh2_rsa_sign(void *key, const unsigned char *digest, size_t digest_len, size_t *length);
unsigned char *marionette_ssh2_ecdsa_sign(void *key, const unsigned char *digest, size_t digest_len, size_t *length);
unsigned char *marionette_ssh2_ed25519_sign(void *key, const unsigned char *m, size_t m_len, size_t *length);
void *marionette_ssh2_ecdh_new(int curve, unsigned char *point, size_t *point_len);
int marionette_ssh2_ecdh_shared(void *key, const unsigned char *point, size_t point_len,
                                unsigned char *shared, size_t *shared_len);
int marionette_ssh2_x25519_new(unsigned char *private_key, unsigned char *public_key);
int marionette_ssh2_x25519_shared(const unsigned char *private_key, const unsigned char *server_key,
                                  unsigned char *shared);

/* ModularArithmetic's: result = base ^ exponent mod modulus, big-endian, padded to modulus_len. */
int marionette_modular_power(unsigned char *result, const unsigned char *base, size_t base_len,
                             const unsigned char *exponent, size_t exponent_len,
                             const unsigned char *modulus, size_t modulus_len);

#endif
