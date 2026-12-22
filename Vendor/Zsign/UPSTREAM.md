# Zsign integration

Source: https://github.com/khcrysalis/Zsign-Package
Revision: c4ba9da4283031c07efa03bce42c4b8602d22e73 (package branch)
License: MIT, included in LICENSE.

Only Package.swift, src/, and swift/ are vendored; platform build projects and
upstream executables are not used by GlassStore.

Local changes in src/bundle.cpp:

- Correct the inverted provisioning-file write condition: embed the profile
  when `bRemoveProvision` is false. Previously false omitted the profile and true
  wrote it only to remove it again while collecting sealed resources.
- Correct the corresponding status message.

Local change in src/archo.cpp:

- Propagate a failed CMS-signature build instead of returning an apparently
  successful result without a certificate signature. A synthetic self-signed
  test identity exercises this failure; production signing requires a supported
  Apple-issued certificate.

No signing algorithms or cryptographic primitives are modified. The round-trip
test asserts that the supplied provisioning file is embedded byte for byte
before the synthetic identity is rejected.
IPASigner also always supplies a completion callback because the native API
invokes it unconditionally despite the Swift wrapper's optional default.

GlassStore additions in swift/provisioning.{hpp,mm,swift}:

- Wrap OpenSSL's standard EVP/X509_REQ APIs for a local RSA-2048/SHA-256 CSR.
- Wrap PKCS12_create with current OpenSSL defaults, checking that the issued
  certificate is current and matches the retained private key.
- Expose the resulting data to Swift. Package.swift and src/include/ZSign.h
  include these helpers. No mathematical/cryptographic primitives are reimplemented.
