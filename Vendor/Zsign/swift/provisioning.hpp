#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Only the CSR is uploaded. Private key material remains in the Keychain.
FOUNDATION_EXPORT NSDictionary<NSString *, NSData *> * _Nullable GSCreateCertificateRequest(void);
FOUNDATION_EXPORT NSData * _Nullable GSCreatePKCS12(NSData *privateKey, NSData *certificate, NSString *password);
FOUNDATION_EXPORT NSData * _Nullable GSRepackPKCS12(NSData *p12, NSString *password, NSString *newPassword);
FOUNDATION_EXPORT NSString * _Nullable GSCertificateSerial(NSData *certificate);
FOUNDATION_EXPORT BOOL GSCertificateIsCurrent(NSData *certificate);
NS_ASSUME_NONNULL_END
