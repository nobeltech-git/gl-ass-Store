#import "provisioning.hpp"
#include <openssl/bn.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/pkcs12.h>
#include <openssl/rsa.h>
#include <openssl/x509.h>
#include <memory>
#include <limits.h>

template <typename T, void (*Release)(T*)>
using Owned = std::unique_ptr<T, decltype(Release)>;

static NSData *ReadBIO(BIO *bio) {
    char *bytes = nullptr;
    long count = BIO_get_mem_data(bio, &bytes);
    return count > 0 ? [NSData dataWithBytes:bytes length:(NSUInteger)count] : nil;
}

static X509 *ReadCertificate(NSData *data) {
    if (data.length == 0 || data.length > INT_MAX) return nullptr;
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    return d2i_X509(nullptr, &bytes, (long)data.length);
}

NSDictionary<NSString *, NSData *> *GSCreateCertificateRequest(void) {
    Owned<EVP_PKEY_CTX, EVP_PKEY_CTX_free> context(EVP_PKEY_CTX_new_id(EVP_PKEY_RSA, nullptr), EVP_PKEY_CTX_free);
    if (!context || EVP_PKEY_keygen_init(context.get()) <= 0 ||
        EVP_PKEY_CTX_set_rsa_keygen_bits(context.get(), 2048) <= 0) return nil;
    EVP_PKEY *generated = nullptr;
    if (EVP_PKEY_keygen(context.get(), &generated) <= 0) return nil;
    Owned<EVP_PKEY, EVP_PKEY_free> key(generated, EVP_PKEY_free);
    Owned<X509_REQ, X509_REQ_free> request(X509_REQ_new(), X509_REQ_free);
    if (!request || X509_REQ_set_version(request.get(), 0) != 1 ||
        X509_REQ_set_pubkey(request.get(), key.get()) != 1) return nil;
    X509_NAME *subject = X509_REQ_get_subject_name(request.get());
    if (!subject || X509_NAME_add_entry_by_txt(subject, "CN", MBSTRING_ASC,
        (const unsigned char *)"GlassStore", -1, -1, 0) != 1 ||
        X509_REQ_sign(request.get(), key.get(), EVP_sha256()) <= 0) return nil;
    std::unique_ptr<BIO, decltype(&BIO_free)> csr(BIO_new(BIO_s_mem()), BIO_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> pem(BIO_new(BIO_s_mem()), BIO_free);
    if (!csr || !pem || PEM_write_bio_X509_REQ(csr.get(), request.get()) != 1 ||
        PEM_write_bio_PrivateKey(pem.get(), key.get(), nullptr, nullptr, 0, nullptr, nullptr) != 1) return nil;
    NSData *csrData = ReadBIO(csr.get());
    NSData *keyData = ReadBIO(pem.get());
    return csrData && keyData ? @{ @"csr": csrData, @"privateKey": keyData } : nil;
}

BOOL GSCertificateIsCurrent(NSData *certificate) {
    Owned<X509, X509_free> cert(ReadCertificate(certificate), X509_free);
    return cert && X509_cmp_current_time(X509_get0_notBefore(cert.get())) < 0 &&
        X509_cmp_current_time(X509_get0_notAfter(cert.get())) > 0;
}

NSData *GSCreatePKCS12(NSData *privateKey, NSData *certificate, NSString *password) {
    if (privateKey.length == 0 || privateKey.length > INT_MAX) return nil;
    std::unique_ptr<BIO, decltype(&BIO_free)> input(BIO_new_mem_buf(privateKey.bytes, (int)privateKey.length), BIO_free);
    Owned<EVP_PKEY, EVP_PKEY_free> key(input ? PEM_read_bio_PrivateKey(input.get(), nullptr, nullptr, nullptr) : nullptr, EVP_PKEY_free);
    Owned<X509, X509_free> cert(ReadCertificate(certificate), X509_free);
    if (!key || !cert || !GSCertificateIsCurrent(certificate) ||
        X509_check_private_key(cert.get(), key.get()) != 1) return nil;
    // OpenSSL's current defaults: AES-256-CBC/PBKDF2 and SHA-256 MAC.
    Owned<PKCS12, PKCS12_free> p12(PKCS12_create(password.UTF8String, "GlassStore", key.get(), cert.get(), nullptr, 0, 0, 0, 0, 0), PKCS12_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> output(BIO_new(BIO_s_mem()), BIO_free);
    if (!p12 || !output || i2d_PKCS12_bio(output.get(), p12.get()) != 1) return nil;
    return ReadBIO(output.get());
}

NSData *GSRepackPKCS12(NSData *data, NSString *password, NSString *newPassword) {
    if (data.length == 0 || data.length > INT_MAX) return nil;
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    Owned<PKCS12, PKCS12_free> source(d2i_PKCS12(nullptr, &bytes, (long)data.length), PKCS12_free);
    EVP_PKEY *parsedKey = nullptr;
    X509 *parsedCert = nullptr;
    if (!source || PKCS12_parse(source.get(), password.UTF8String, &parsedKey, &parsedCert, nullptr) != 1) return nil;
    Owned<EVP_PKEY, EVP_PKEY_free> key(parsedKey, EVP_PKEY_free);
    Owned<X509, X509_free> cert(parsedCert, X509_free);
    if (!key || !cert) return nil;
    Owned<PKCS12, PKCS12_free> p12(PKCS12_create(newPassword.UTF8String, "GlassStore", key.get(), cert.get(), nullptr, 0, 0, 0, 0, 0), PKCS12_free);
    std::unique_ptr<BIO, decltype(&BIO_free)> output(BIO_new(BIO_s_mem()), BIO_free);
    if (!p12 || !output || i2d_PKCS12_bio(output.get(), p12.get()) != 1) return nil;
    return ReadBIO(output.get());
}

NSString *GSCertificateSerial(NSData *certificate) {
    Owned<X509, X509_free> cert(ReadCertificate(certificate), X509_free);
    if (!cert) return nil;
    std::unique_ptr<BIGNUM, decltype(&BN_free)> number(ASN1_INTEGER_to_BN(X509_get0_serialNumber(cert.get()), nullptr), BN_free);
    char *text = number ? BN_bn2hex(number.get()) : nullptr;
    if (!text) return nil;
    NSString *serial = [NSString stringWithUTF8String:text];
    OPENSSL_free(text);
    return serial;
}
