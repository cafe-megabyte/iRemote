/*
 * Copyright © 2026 Turing Software, LLC
 * SPDX-License-Identifier: Apache-2.0
 *
 * libssh2's cryptography on Apple's; libssh2_apple.h says what comes from where.
 */
#include "libssh2_priv.h"

#include <stdlib.h>
#include <string.h>

/* MARK: - Set-up */

int _libssh2_apple_random(void *buf, size_t len)
{
    arc4random_buf(buf, len);
    return 0;
}

/* MARK: - Hashes */

int _libssh2_apple_hash(CCHmacAlgorithm algorithm, const void *data, size_t len, unsigned char *out)
{
    if(len > UINT32_MAX)
        return -1;
    switch(algorithm) {
    case kCCHmacAlgSHA1: CC_SHA1(data, (CC_LONG)len, out); return 0;
    case kCCHmacAlgSHA256: CC_SHA256(data, (CC_LONG)len, out); return 0;
    case kCCHmacAlgSHA384: CC_SHA384(data, (CC_LONG)len, out); return 0;
    case kCCHmacAlgSHA512: CC_SHA512(data, (CC_LONG)len, out); return 0;
    default: return -1;
    }
}

/* MD5 serves the MAC hmac-md5 and the key derivation of encrypted PEM files, never a signature. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

int _libssh2_apple_md5_init(CC_MD5_CTX *ctx)
{
    return CC_MD5_Init(ctx) == 1;
}

int _libssh2_apple_md5_update(CC_MD5_CTX *ctx, const void *data, size_t len)
{
    return len <= UINT32_MAX && CC_MD5_Update(ctx, data, (CC_LONG)len) == 1;
}

int _libssh2_apple_md5_final(CC_MD5_CTX *ctx, unsigned char *out)
{
    return CC_MD5_Final(out, ctx) == 1;
}

#pragma clang diagnostic pop

/* MARK: - HMAC */

int _libssh2_hmac_ctx_init(libssh2_hmac_ctx *ctx)
{
    memset(ctx, 0, sizeof(*ctx));
    return 1;
}

int _libssh2_hmac_md5_init(libssh2_hmac_ctx *ctx, void *key, size_t keylen)
{
    CCHmacInit(&ctx->context, kCCHmacAlgMD5, key, keylen);
    return 1;
}

int _libssh2_hmac_sha1_init(libssh2_hmac_ctx *ctx, void *key, size_t keylen)
{
    CCHmacInit(&ctx->context, kCCHmacAlgSHA1, key, keylen);
    return 1;
}

int _libssh2_hmac_sha256_init(libssh2_hmac_ctx *ctx, void *key, size_t keylen)
{
    CCHmacInit(&ctx->context, kCCHmacAlgSHA256, key, keylen);
    return 1;
}

int _libssh2_hmac_sha512_init(libssh2_hmac_ctx *ctx, void *key, size_t keylen)
{
    CCHmacInit(&ctx->context, kCCHmacAlgSHA512, key, keylen);
    return 1;
}

int _libssh2_hmac_update(libssh2_hmac_ctx *ctx, const void *data, size_t datalen)
{
    CCHmacUpdate(&ctx->context, data, datalen);
    return 1;
}

int _libssh2_hmac_final(libssh2_hmac_ctx *ctx, void *data)
{
    CCHmacFinal(&ctx->context, data);
    return 1;
}

void _libssh2_hmac_cleanup(libssh2_hmac_ctx *ctx)
{
    _libssh2_explicit_zero(ctx, sizeof(*ctx));
}

/* MARK: - Ciphers */

int _libssh2_cipher_init(_libssh2_cipher_ctx *h, _libssh2_cipher_type(algo), unsigned char *iv,
                         unsigned char *secret, int encrypt)
{
    CCAlgorithm algorithm = kCCAlgorithmAES;
    CCMode mode = kCCModeCBC;
    CCModeOptions options = 0;
    size_t key_length;
    CCOperation operation = encrypt ? kCCEncrypt : kCCDecrypt;

    switch(algo) {
    case _libssh2_apple_aes128_cbc: key_length = kCCKeySizeAES128; break;
    case _libssh2_apple_aes192_cbc: key_length = kCCKeySizeAES192; break;
    case _libssh2_apple_aes256_cbc: key_length = kCCKeySizeAES256; break;
    case _libssh2_apple_aes128_ctr: key_length = kCCKeySizeAES128; mode = kCCModeCTR; break;
    case _libssh2_apple_aes192_ctr: key_length = kCCKeySizeAES192; mode = kCCModeCTR; break;
    case _libssh2_apple_aes256_ctr: key_length = kCCKeySizeAES256; mode = kCCModeCTR; break;
    case _libssh2_apple_3des_cbc: key_length = kCCKeySize3DES; algorithm = kCCAlgorithm3DES; break;
    default: return -1;
    }
    if(mode == kCCModeCTR) {
        /* SSH's counter is the whole block, big-endian (RFC 4344 4). CTR is the same both ways. */
        options = kCCModeOptionCTR_BE;
        operation = kCCEncrypt;
    }
    *h = NULL;
    return CCCryptorCreateWithMode(operation, mode, algorithm, ccNoPadding, iv, secret, key_length,
                                   NULL, 0, 0, options, h) == kCCSuccess ? 0 : -1;
}

int _libssh2_cipher_crypt(_libssh2_cipher_ctx *ctx, _libssh2_cipher_type(algo), int encrypt,
                          unsigned char *block, size_t blocksize, int firstlast)
{
    /* CommonCrypto does not promise to work in place, so each piece goes through a copy. */
    unsigned char input[64];
    size_t offset = 0;
    (void)algo;
    (void)encrypt;
    (void)firstlast;

    while(offset < blocksize) {
        size_t length = blocksize - offset < sizeof(input) ? blocksize - offset : sizeof(input);
        size_t moved = 0;
        memcpy(input, block + offset, length);
        if(CCCryptorUpdate(*ctx, input, length, block + offset, length, &moved) != kCCSuccess ||
           moved != length) {
            _libssh2_explicit_zero(input, sizeof(input));
            return -1;
        }
        offset += length;
    }
    _libssh2_explicit_zero(input, sizeof(input));
    return 0;
}

void _libssh2_apple_cipher_dtor(_libssh2_cipher_ctx *ctx)
{
    if(*ctx) {
        CCCryptorRelease(*ctx);
        *ctx = NULL;
    }
}

/* MARK: - Big numbers */

_libssh2_bn *_libssh2_apple_bn_init(void)
{
    return calloc(1, sizeof(_libssh2_bn));
}

static int bn_set(_libssh2_bn *bn, const unsigned char *bytes, size_t length)
{
    unsigned char *copy = NULL;
    while(length > 0 && bytes[0] == 0) {
        bytes++;
        length--;
    }
    if(length > 0) {
        copy = malloc(length);
        if(!copy)
            return -1;
        memcpy(copy, bytes, length);
    }
    if(bn->bytes) {
        _libssh2_explicit_zero(bn->bytes, bn->length);
        free(bn->bytes);
    }
    bn->bytes = copy;
    bn->length = length;
    return 0;
}

int _libssh2_apple_bn_set_word(_libssh2_bn *bn, unsigned long word)
{
    unsigned char bytes[sizeof(word)];
    size_t index;
    for(index = 0; index < sizeof(word); index++)
        bytes[sizeof(word) - 1 - index] = (unsigned char)(word >> (8 * index));
    return bn_set(bn, bytes, sizeof(bytes));
}

int _libssh2_apple_bn_from_bin(_libssh2_bn *bn, size_t len, const unsigned char *bin)
{
    if(!bn || (len > 0 && !bin))
        return -1;
    return bn_set(bn, bin, len);
}

int _libssh2_apple_bn_to_bin(const _libssh2_bn *bn, unsigned char *bin)
{
    if(bn->length > 0)
        memcpy(bin, bn->bytes, bn->length);
    return 0;
}

unsigned long _libssh2_apple_bn_bits(const _libssh2_bn *bn)
{
    unsigned long bits;
    unsigned char top;
    if(bn->length == 0)
        return 0;
    bits = (unsigned long)(bn->length - 1) * 8;
    for(top = bn->bytes[0]; top; top >>= 1)
        bits++;
    return bits;
}

void _libssh2_apple_bn_free(_libssh2_bn *bn)
{
    if(!bn)
        return;
    if(bn->bytes) {
        _libssh2_explicit_zero(bn->bytes, bn->length);
        free(bn->bytes);
    }
    free(bn);
}

/* MARK: - Diffie-Hellman */

void _libssh2_dh_init(_libssh2_dh_ctx *dhctx)
{
    *dhctx = _libssh2_apple_bn_init();
}

/* result = base ^ exponent mod p, into `result`. */
static int modular_power(_libssh2_bn *result, const _libssh2_bn *base, const _libssh2_bn *exponent,
                         const _libssh2_bn *p)
{
    unsigned char *bytes;
    int rc = -1;
    if(p->length == 0 || p->length > LIBSSH2_DH_MAX_MODULUS_BITS / 8)
        return -1;
    bytes = malloc(p->length);
    if(!bytes)
        return -1;
    if(marionette_modular_power(bytes, base->bytes, base->length, exponent->bytes, exponent->length,
                                p->bytes, p->length) == 1)
        rc = bn_set(result, bytes, p->length);
    _libssh2_explicit_zero(bytes, p->length);
    free(bytes);
    return rc;
}

int _libssh2_dh_key_pair(_libssh2_dh_ctx *dhctx, _libssh2_bn *public, _libssh2_bn *g, _libssh2_bn *p,
                         int group_order)
{
    unsigned char *x;
    int rc;
    if(!*dhctx || group_order < 1 || (size_t)group_order > p->length)
        return -1;
    x = malloc((size_t)group_order);
    if(!x)
        return -1;
    /* A random exponent below 2^(8 * group_order - 1), as libssh2's other back ends make it. */
    arc4random_buf(x, (size_t)group_order);
    x[0] &= 0x7F;
    rc = bn_set(*dhctx, x, (size_t)group_order);
    _libssh2_explicit_zero(x, (size_t)group_order);
    free(x);
    if(rc)
        return rc;
    return modular_power(public, g, *dhctx, p);
}

/* Whether 1 < value < p - 1, which RFC 4253 8 asks of the server's value; both are big-endian
   without leading zeros, and p is odd. */
static int dh_value_is_valid(const _libssh2_bn *value, const _libssh2_bn *p)
{
    size_t index;
    int order = 0;
    if(value->length == 0 || (value->length == 1 && value->bytes[0] == 1))
        return 0;
    if(value->length != p->length)
        return value->length < p->length;
    /* p is odd, so p - 1 differs from p in the last byte only. The first byte that differs
       decides. */
    for(index = 0; index < p->length && order == 0; index++) {
        unsigned char bound = index == p->length - 1 ? (unsigned char)(p->bytes[index] - 1) : p->bytes[index];
        if(value->bytes[index] != bound)
            order = value->bytes[index] < bound ? -1 : 1;
    }
    return order < 0;
}

int _libssh2_dh_secret(_libssh2_dh_ctx *dhctx, _libssh2_bn *secret, _libssh2_bn *f, _libssh2_bn *p)
{
    if(!*dhctx || p->length == 0 || !(p->bytes[p->length - 1] & 1) || !dh_value_is_valid(f, p))
        return -1;
    return modular_power(secret, f, *dhctx, p);
}

void _libssh2_dh_dtor(_libssh2_dh_ctx *dhctx)
{
    _libssh2_apple_bn_free(*dhctx);
    *dhctx = NULL;
}

/* MARK: - Copies for libssh2 */

/* Moves a buffer from SSH2Crypto into libssh2's allocator. */
static unsigned char *adopt(LIBSSH2_SESSION *session, unsigned char *buffer, size_t length)
{
    unsigned char *copy;
    if(!buffer)
        return NULL;
    copy = LIBSSH2_ALLOC(session, length ? length : 1);
    if(copy)
        memcpy(copy, buffer, length);
    _libssh2_explicit_zero(buffer, length);
    free(buffer);
    return copy;
}

static int sign_result(LIBSSH2_SESSION *session, unsigned char *buffer, size_t length,
                       unsigned char **signature, size_t *signature_len)
{
    if(!buffer)
        return _libssh2_error(session, LIBSSH2_ERROR_PUBLICKEY_PROTOCOL, "Unable to sign");
    *signature = adopt(session, buffer, length);
    if(!*signature)
        return _libssh2_error(session, LIBSSH2_ERROR_ALLOC, "Unable to allocate the signature");
    *signature_len = length;
    return 0;
}

/* MARK: - RSA */

int _libssh2_rsa_new(libssh2_rsa_ctx **rsa, const unsigned char *edata, unsigned long elen,
                     const unsigned char *ndata, unsigned long nlen, const unsigned char *ddata,
                     unsigned long dlen, const unsigned char *pdata, unsigned long plen,
                     const unsigned char *qdata, unsigned long qlen, const unsigned char *e1data,
                     unsigned long e1len, const unsigned char *e2data, unsigned long e2len,
                     const unsigned char *coeffdata, unsigned long coefflen)
{
    (void)e1data;
    (void)e1len;
    (void)e2data;
    (void)e2len;
    if(ddata)
        *rsa = marionette_ssh2_rsa_private(ndata, nlen, edata, elen, ddata, dlen, pdata, plen,
                                           qdata, qlen, coeffdata, coefflen);
    else
        *rsa = marionette_ssh2_rsa_public(edata, elen, ndata, nlen);
    return *rsa ? 0 : -1;
}

int _libssh2_rsa_sha1_verify(libssh2_rsa_ctx *rsa, const unsigned char *sig, size_t sig_len,
                             const unsigned char *m, size_t m_len)
{
    return marionette_ssh2_rsa_verify(rsa, SHA_DIGEST_LENGTH, sig, sig_len, m, m_len);
}

int _libssh2_rsa_sha2_verify(libssh2_rsa_ctx *rsa, size_t hash_len, const unsigned char *sig,
                             size_t sig_len, const unsigned char *m, size_t m_len)
{
    return marionette_ssh2_rsa_verify(rsa, hash_len, sig, sig_len, m, m_len);
}

int _libssh2_rsa_sha2_sign(LIBSSH2_SESSION *session, libssh2_rsa_ctx *rsactx, const unsigned char *hash,
                           size_t hash_len, unsigned char **signature, size_t *signature_len)
{
    size_t length = 0;
    unsigned char *buffer = marionette_ssh2_rsa_sign(rsactx, hash, hash_len, &length);
    return sign_result(session, buffer, length, signature, signature_len);
}

int _libssh2_rsa_sha1_sign(LIBSSH2_SESSION *session, libssh2_rsa_ctx *rsactx, const unsigned char *hash,
                           size_t hash_len, unsigned char **signature, size_t *signature_len)
{
    return _libssh2_rsa_sha2_sign(session, rsactx, hash, hash_len, signature, signature_len);
}

/* MARK: - ECDSA */

int _libssh2_ecdsa_curve_type_from_name(const char *name, libssh2_curve_type *out_type)
{
    if(!name || strlen(name) != 19)
        return -1;
    if(strcmp(name, "ecdsa-sha2-nistp256") == 0)
        *out_type = LIBSSH2_EC_CURVE_NISTP256;
    else if(strcmp(name, "ecdsa-sha2-nistp384") == 0)
        *out_type = LIBSSH2_EC_CURVE_NISTP384;
    else if(strcmp(name, "ecdsa-sha2-nistp521") == 0)
        *out_type = LIBSSH2_EC_CURVE_NISTP521;
    else
        return -1;
    return 0;
}

libssh2_curve_type _libssh2_ecdsa_get_curve_type(libssh2_ecdsa_ctx *ec_ctx)
{
    return (libssh2_curve_type)marionette_ssh2_key_kind(ec_ctx);
}

int _libssh2_ecdsa_curve_name_with_octal_new(libssh2_ecdsa_ctx **ecdsactx, const unsigned char *k,
                                             size_t k_len, libssh2_curve_type type)
{
    *ecdsactx = marionette_ssh2_ecdsa_public(type, k, k_len);
    return *ecdsactx ? 0 : -1;
}

int _libssh2_ecdsa_verify(libssh2_ecdsa_ctx *ctx, const unsigned char *r, size_t r_len,
                          const unsigned char *s, size_t s_len, const unsigned char *m, size_t m_len)
{
    return marionette_ssh2_ecdsa_verify(ctx, r, r_len, s, s_len, m, m_len);
}

int _libssh2_ecdsa_sign(LIBSSH2_SESSION *session, libssh2_ecdsa_ctx *ec_ctx, const unsigned char *hash,
                        size_t hash_len, unsigned char **signature, size_t *signature_len)
{
    size_t length = 0;
    unsigned char *buffer = marionette_ssh2_ecdsa_sign(ec_ctx, hash, hash_len, &length);
    return sign_result(session, buffer, length, signature, signature_len);
}

int _libssh2_ecdsa_create_key(LIBSSH2_SESSION *session, _libssh2_ec_key **out_private_key,
                              unsigned char **out_public_key_octal, size_t *out_public_key_octal_len,
                              libssh2_curve_type curve_type)
{
    unsigned char point[EC_MAX_POINT_LEN];
    size_t point_len = 0;
    _libssh2_ec_key *key = marionette_ssh2_ecdh_new(curve_type, point, &point_len);
    if(!key)
        return -1;
    *out_public_key_octal = LIBSSH2_ALLOC(session, point_len);
    if(!*out_public_key_octal) {
        marionette_ssh2_key_release(key);
        return -1;
    }
    memcpy(*out_public_key_octal, point, point_len);
    *out_public_key_octal_len = point_len;
    *out_private_key = key;
    return 0;
}

int _libssh2_ecdh_gen_k(_libssh2_bn **k, _libssh2_ec_key *private_key,
                        const unsigned char *server_public_key, size_t server_public_key_len)
{
    unsigned char shared[EC_MAX_POINT_LEN];
    size_t shared_len = 0;
    int rc = -1;
    if(marionette_ssh2_ecdh_shared(private_key, server_public_key, server_public_key_len, shared,
                                   &shared_len) == 0)
        rc = _libssh2_apple_bn_from_bin(*k, shared_len, shared);
    _libssh2_explicit_zero(shared, sizeof(shared));
    return rc;
}

/* MARK: - Ed25519 and X25519 */

int _libssh2_curve25519_new(LIBSSH2_SESSION *session, uint8_t **out_public_key, uint8_t **out_private_key)
{
    unsigned char private_key[LIBSSH2_ED25519_KEY_LEN], public_key[LIBSSH2_ED25519_KEY_LEN];
    unsigned char *private_copy = NULL, *public_copy = NULL;
    int rc = -1;
    if(marionette_ssh2_x25519_new(private_key, public_key) != 0)
        goto out;
    if(out_private_key) {
        private_copy = LIBSSH2_ALLOC(session, LIBSSH2_ED25519_KEY_LEN);
        if(!private_copy)
            goto out;
        memcpy(private_copy, private_key, LIBSSH2_ED25519_KEY_LEN);
    }
    if(out_public_key) {
        public_copy = LIBSSH2_ALLOC(session, LIBSSH2_ED25519_KEY_LEN);
        if(!public_copy)
            goto out;
        memcpy(public_copy, public_key, LIBSSH2_ED25519_KEY_LEN);
    }
    if(out_private_key) {
        *out_private_key = private_copy;
        private_copy = NULL;
    }
    if(out_public_key) {
        *out_public_key = public_copy;
        public_copy = NULL;
    }
    rc = 0;
out:
    _libssh2_explicit_zero(private_key, sizeof(private_key));
    if(private_copy) {
        _libssh2_explicit_zero(private_copy, LIBSSH2_ED25519_KEY_LEN);
        LIBSSH2_FREE(session, private_copy);
    }
    if(public_copy)
        LIBSSH2_FREE(session, public_copy);
    return rc;
}

int _libssh2_curve25519_gen_k(_libssh2_bn **k, uint8_t private_key[LIBSSH2_ED25519_KEY_LEN],
                              uint8_t server_public_key[LIBSSH2_ED25519_KEY_LEN])
{
    unsigned char shared[LIBSSH2_ED25519_KEY_LEN];
    int rc = -1;
    if(marionette_ssh2_x25519_shared(private_key, server_public_key, shared) == 0)
        rc = _libssh2_apple_bn_from_bin(*k, sizeof(shared), shared);
    _libssh2_explicit_zero(shared, sizeof(shared));
    return rc;
}

int _libssh2_ed25519_new_public(libssh2_ed25519_ctx **ed_ctx, LIBSSH2_SESSION *session,
                                const unsigned char *raw_pub_key, const size_t key_len)
{
    (void)session;
    if(key_len != LIBSSH2_ED25519_KEY_LEN)
        return -1;
    *ed_ctx = marionette_ssh2_ed25519_public(raw_pub_key, key_len);
    return *ed_ctx ? 0 : -1;
}

int _libssh2_ed25519_verify(libssh2_ed25519_ctx *ctx, const uint8_t *s, size_t s_len, const uint8_t *m,
                            size_t m_len)
{
    return marionette_ssh2_ed25519_verify(ctx, s, s_len, m, m_len);
}

int _libssh2_ed25519_sign(libssh2_ed25519_ctx *ctx, LIBSSH2_SESSION *session, uint8_t **out_sig,
                          size_t *out_sig_len, const uint8_t *message, size_t message_len)
{
    size_t length = 0;
    unsigned char *buffer = marionette_ssh2_ed25519_sign(ctx, message, message_len, &length);
    return sign_result(session, buffer, length, out_sig, out_sig_len);
}

/* MARK: - Private key files */

/* The kind of key a caller asks for. */
typedef enum {
    any_key,
    rsa_key,
    ecdsa_key,
    ed25519_key,
} wanted_key;

/* Whether `key` is of the kind wanted; the kinds are SSH2Crypto's `KeyKind`. */
static int key_is(_libssh2_apple_key *key, wanted_key wanted)
{
    int kind = marionette_ssh2_key_kind(key);
    switch(wanted) {
    case any_key: return 1;
    case rsa_key: return kind == 1;
    case ecdsa_key: return kind >= LIBSSH2_EC_CURVE_NISTP256 && kind <= LIBSSH2_EC_CURVE_NISTP521;
    case ed25519_key: return kind == 5;
    }
    return 0;
}

/* The key in an OpenSSH private key, read from what follows its type in `decrypted`. */
static _libssh2_apple_key *openssh_key(const char *type, struct string_buf *decrypted)
{
    unsigned char *a, *b, *c, *d, *e, *f;
    size_t a_len, b_len, c_len, d_len, e_len, f_len;
    libssh2_curve_type curve;

    if(strcmp(type, "ssh-ed25519") == 0) {
        /* The public key, then the seed followed by the public key again (PROTOCOL.key). */
        if(_libssh2_get_string(decrypted, &a, &a_len) || a_len != LIBSSH2_ED25519_KEY_LEN ||
           _libssh2_get_string(decrypted, &b, &b_len) || b_len != LIBSSH2_ED25519_PRIVATE_KEY_LEN ||
           memcmp(a, b + LIBSSH2_ED25519_KEY_LEN, LIBSSH2_ED25519_KEY_LEN) != 0)
            return NULL;
        return marionette_ssh2_ed25519_private(b, LIBSSH2_ED25519_KEY_LEN, a, a_len);
    }
    if(strcmp(type, "ssh-rsa") == 0) {
        /* n, e, d, iqmp, p, q. */
        if(_libssh2_get_bignum_bytes(decrypted, &a, &a_len) ||
           _libssh2_get_bignum_bytes(decrypted, &b, &b_len) ||
           _libssh2_get_bignum_bytes(decrypted, &c, &c_len) ||
           _libssh2_get_bignum_bytes(decrypted, &d, &d_len) ||
           _libssh2_get_bignum_bytes(decrypted, &e, &e_len) ||
           _libssh2_get_bignum_bytes(decrypted, &f, &f_len))
            return NULL;
        return marionette_ssh2_rsa_private(a, a_len, b, b_len, c, c_len, e, e_len, f, f_len, d, d_len);
    }
    if(_libssh2_ecdsa_curve_type_from_name(type, &curve) == 0) {
        /* The curve's name, the public point and the private scalar. */
        if(_libssh2_get_string(decrypted, &a, &a_len) ||
           _libssh2_get_string(decrypted, &b, &b_len) ||
           _libssh2_get_bignum_bytes(decrypted, &c, &c_len) ||
           a_len != 8 || memcmp(a, type + 11, 8) != 0)
            return NULL;
        return marionette_ssh2_ecdsa_private(curve, b, b_len, c, c_len);
    }
    return NULL;
}

/* Reads a private key in any format this back end knows. On failure the session's error says why
   and NULL is returned. */
static _libssh2_apple_key *read_private_key(LIBSSH2_SESSION *session, const char *filedata,
                                            size_t filedata_len, const unsigned char *passphrase,
                                            wanted_key wanted)
{
    struct string_buf *decrypted = NULL;
    unsigned char *type = NULL;
    size_t type_len = 0;
    _libssh2_apple_key *key = NULL;
    int failure = 0;
    int rc;

    rc = _libssh2_openssh_pem_parse_memory(session, passphrase, filedata, filedata_len, &decrypted);
    if(rc == 0) {
        if(_libssh2_get_string(decrypted, &type, &type_len) == 0 && type_len < 32 &&
           memchr(type, 0, type_len) == NULL) {
            char name[32];
            memcpy(name, type, type_len);
            name[type_len] = 0;
            key = openssh_key(name, decrypted);
        }
        _libssh2_string_buf_free(session, decrypted);
        if(!key) {
            _libssh2_error(session, LIBSSH2_ERROR_FILE,
                           "Unable to read the key: unsupported or damaged OpenSSH private key");
            return NULL;
        }
    }
    else if(rc == LIBSSH2_ERROR_KEYFILE_AUTH_FAILED) {
        _libssh2_error(session, LIBSSH2_ERROR_KEYFILE_AUTH_FAILED,
                       "Wrong or missing passphrase for the private key");
        return NULL;
    }
    else {
        key = marionette_ssh2_pem_key(filedata, filedata_len, (const char *)passphrase, &failure);
        if(!key) {
            if(failure == 2)
                _libssh2_error(session, LIBSSH2_ERROR_KEYFILE_AUTH_FAILED,
                               "Wrong or missing passphrase for the private key");
            else
                _libssh2_error(session, LIBSSH2_ERROR_FILE,
                               "Unable to read the key: unsupported private key file format");
            return NULL;
        }
    }

    if(!key_is(key, wanted)) {
        marionette_ssh2_key_release(key);
        _libssh2_error(session, LIBSSH2_ERROR_FILE, "The private key is not of the expected type");
        return NULL;
    }
    return key;
}

/* The whole of a key file, read into memory; NULL with the session's error set on failure. */
static char *read_file(LIBSSH2_SESSION *session, const char *filename, size_t *length)
{
    /* Key files are small; this bounds what a wrong path can make the app read. */
    enum { maximum_length = 64 * 1024 };
    FILE *file = fopen(filename, "rb");
    char *data;
    size_t read;
    if(!file) {
        _libssh2_error(session, LIBSSH2_ERROR_FILE, "Unable to open the private key file");
        return NULL;
    }
    data = LIBSSH2_ALLOC(session, maximum_length);
    if(!data) {
        fclose(file);
        _libssh2_error(session, LIBSSH2_ERROR_ALLOC, "Unable to allocate memory for the key file");
        return NULL;
    }
    read = fread(data, 1, maximum_length, file);
    if(ferror(file) || read == maximum_length) {
        fclose(file);
        _libssh2_explicit_zero(data, maximum_length);
        LIBSSH2_FREE(session, data);
        _libssh2_error(session, LIBSSH2_ERROR_FILE, "Unable to read the private key file");
        return NULL;
    }
    fclose(file);
    *length = read;
    return data;
}

static _libssh2_apple_key *read_private_key_file(LIBSSH2_SESSION *session, const char *filename,
                                                 const unsigned char *passphrase, wanted_key wanted)
{
    size_t length = 0;
    char *data = read_file(session, filename, &length);
    _libssh2_apple_key *key;
    if(!data)
        return NULL;
    key = read_private_key(session, data, length, passphrase, wanted);
    _libssh2_explicit_zero(data, length);
    LIBSSH2_FREE(session, data);
    return key;
}

int _libssh2_rsa_new_private(libssh2_rsa_ctx **rsa, LIBSSH2_SESSION *session, const char *filename,
                             unsigned const char *passphrase)
{
    *rsa = read_private_key_file(session, filename, passphrase, rsa_key);
    return *rsa ? 0 : -1;
}

int _libssh2_rsa_new_private_frommemory(libssh2_rsa_ctx **rsa, LIBSSH2_SESSION *session,
                                        const char *filedata, size_t filedata_len,
                                        unsigned const char *passphrase)
{
    *rsa = read_private_key(session, filedata, filedata_len, passphrase, rsa_key);
    return *rsa ? 0 : -1;
}

int _libssh2_ecdsa_new_private(libssh2_ecdsa_ctx **ec_ctx, LIBSSH2_SESSION *session, const char *filename,
                               unsigned const char *passphrase)
{
    *ec_ctx = read_private_key_file(session, filename, passphrase, ecdsa_key);
    return *ec_ctx ? 0 : -1;
}

int _libssh2_ecdsa_new_private_frommemory(libssh2_ecdsa_ctx **ec_ctx, LIBSSH2_SESSION *session,
                                          const char *filedata, size_t filedata_len,
                                          unsigned const char *passphrase)
{
    *ec_ctx = read_private_key(session, filedata, filedata_len, passphrase, ecdsa_key);
    return *ec_ctx ? 0 : -1;
}

int _libssh2_ed25519_new_private(libssh2_ed25519_ctx **ed_ctx, LIBSSH2_SESSION *session,
                                 const char *filename, const uint8_t *passphrase)
{
    *ed_ctx = read_private_key_file(session, filename, passphrase, ed25519_key);
    return *ed_ctx ? 0 : -1;
}

int _libssh2_ed25519_new_private_frommemory(libssh2_ed25519_ctx **ed_ctx, LIBSSH2_SESSION *session,
                                            const char *filedata, size_t filedata_len,
                                            unsigned const char *passphrase)
{
    *ed_ctx = read_private_key(session, filedata, filedata_len, passphrase, ed25519_key);
    return *ed_ctx ? 0 : -1;
}

/* The method name and public key blob of a private key, in libssh2's allocator. */
static int describe_key(LIBSSH2_SESSION *session, _libssh2_apple_key *key, unsigned char **method,
                        size_t *method_len, unsigned char **pubkeydata, size_t *pubkeydata_len)
{
    size_t blob_len = 0;
    unsigned char *blob = marionette_ssh2_key_public_blob(key, &blob_len);
    uint32_t name_len;
    if(!blob || blob_len < 4)
        goto failed;
    /* The blob starts with the method's name as an SSH string. */
    name_len = _libssh2_ntohu32(blob);
    if(name_len == 0 || name_len > blob_len - 4)
        goto failed;
    *method = LIBSSH2_ALLOC(session, name_len);
    if(!*method)
        goto failed;
    memcpy(*method, blob + 4, name_len);
    *method_len = name_len;
    *pubkeydata = adopt(session, blob, blob_len);
    if(!*pubkeydata) {
        LIBSSH2_FREE(session, *method);
        *method = NULL;
        return _libssh2_error(session, LIBSSH2_ERROR_ALLOC, "Unable to allocate the public key");
    }
    *pubkeydata_len = blob_len;
    return 0;
failed:
    free(blob);
    return _libssh2_error(session, LIBSSH2_ERROR_FILE, "Unable to make the public key");
}

int _libssh2_pub_priv_keyfilememory(LIBSSH2_SESSION *session, unsigned char **method, size_t *method_len,
                                    unsigned char **pubkeydata, size_t *pubkeydata_len,
                                    const char *privatekeydata, size_t privatekeydata_len,
                                    const char *passphrase)
{
    int rc;
    _libssh2_apple_key *key = read_private_key(session, privatekeydata, privatekeydata_len,
                                               (const unsigned char *)passphrase, any_key);
    if(!key)
        return libssh2_session_last_errno(session);
    rc = describe_key(session, key, method, method_len, pubkeydata, pubkeydata_len);
    marionette_ssh2_key_release(key);
    return rc;
}

int _libssh2_pub_priv_keyfile(LIBSSH2_SESSION *session, unsigned char **method, size_t *method_len,
                              unsigned char **pubkeydata, size_t *pubkeydata_len, const char *privatekey,
                              const char *passphrase)
{
    int rc;
    _libssh2_apple_key *key = read_private_key_file(session, privatekey, (const unsigned char *)passphrase, any_key);
    if(!key)
        return libssh2_session_last_errno(session);
    rc = describe_key(session, key, method, method_len, pubkeydata, pubkeydata_len);
    marionette_ssh2_key_release(key);
    return rc;
}

/* MARK: - Security keys, not supported */

int _libssh2_ecdsa_new_private_sk(libssh2_ecdsa_ctx **ec_ctx, unsigned char *flags, const char **application,
                                  const unsigned char **key_handle, size_t *handle_len,
                                  LIBSSH2_SESSION *session, const char *filename,
                                  unsigned const char *passphrase)
{
    (void)ec_ctx;
    (void)flags;
    (void)application;
    (void)key_handle;
    (void)handle_len;
    (void)filename;
    (void)passphrase;
    return _libssh2_error(session, LIBSSH2_ERROR_FILE, "Security keys are not supported");
}

int _libssh2_ecdsa_new_private_frommemory_sk(libssh2_ecdsa_ctx **ec_ctx, unsigned char *flags,
                                             const char **application, const unsigned char **key_handle,
                                             size_t *handle_len, LIBSSH2_SESSION *session,
                                             const char *filedata, size_t filedata_len,
                                             unsigned const char *passphrase)
{
    (void)ec_ctx;
    (void)flags;
    (void)application;
    (void)key_handle;
    (void)handle_len;
    (void)filedata;
    (void)filedata_len;
    (void)passphrase;
    return _libssh2_error(session, LIBSSH2_ERROR_FILE, "Security keys are not supported");
}

int _libssh2_ed25519_new_private_sk(libssh2_ed25519_ctx **ed_ctx, unsigned char *flags,
                                    const char **application, const unsigned char **key_handle,
                                    size_t *handle_len, LIBSSH2_SESSION *session, const char *filename,
                                    const uint8_t *passphrase)
{
    (void)ed_ctx;
    (void)flags;
    (void)application;
    (void)key_handle;
    (void)handle_len;
    (void)filename;
    (void)passphrase;
    return _libssh2_error(session, LIBSSH2_ERROR_FILE, "Security keys are not supported");
}

int _libssh2_ed25519_new_private_frommemory_sk(libssh2_ed25519_ctx **ed_ctx, unsigned char *flags,
                                               const char **application, const unsigned char **key_handle,
                                               size_t *handle_len, LIBSSH2_SESSION *session,
                                               const char *filedata, size_t filedata_len,
                                               unsigned const char *passphrase)
{
    (void)ed_ctx;
    (void)flags;
    (void)application;
    (void)key_handle;
    (void)handle_len;
    (void)filedata;
    (void)filedata_len;
    (void)passphrase;
    return _libssh2_error(session, LIBSSH2_ERROR_FILE, "Security keys are not supported");
}

int _libssh2_sk_pub_keyfilememory(LIBSSH2_SESSION *session, unsigned char **method, size_t *method_len,
                                  unsigned char **pubkeydata, size_t *pubkeydata_len, int *algorithm,
                                  unsigned char *flags, const char **application,
                                  const unsigned char **key_handle, size_t *handle_len,
                                  const char *privatekeydata, size_t privatekeydata_len,
                                  const char *passphrase)
{
    (void)method;
    (void)method_len;
    (void)pubkeydata;
    (void)pubkeydata_len;
    (void)algorithm;
    (void)flags;
    (void)application;
    (void)key_handle;
    (void)handle_len;
    (void)privatekeydata;
    (void)privatekeydata_len;
    (void)passphrase;
    return _libssh2_error(session, LIBSSH2_ERROR_FILE, "Security keys are not supported");
}

/* MARK: - Signature algorithms */

const char *_libssh2_supported_key_sign_algorithms(LIBSSH2_SESSION *session, unsigned char *key_method,
                                                   size_t key_method_len)
{
    (void)session;
    if((key_method_len == 7 && memcmp(key_method, "ssh-rsa", key_method_len) == 0) ||
       (key_method_len == 28 && memcmp(key_method, "ssh-rsa-cert-v01@openssh.com", key_method_len) == 0))
        return "rsa-sha2-512,rsa-sha2-256,ssh-rsa";
    return NULL;
}
