import Foundation
import ZsignC

public struct CertificateRequestMaterial: Codable, Sendable {
    public let csr: Data
    public let privateKey: Data

    public init(csr: Data, privateKey: Data) {
        self.csr = csr
        self.privateKey = privateKey
    }
}

/// A small bridge to OpenSSL's standard CSR and PKCS#12 APIs.
public enum ProvisioningIdentity {
    public static func createRequest() -> CertificateRequestMaterial? {
        guard let values = GSCreateCertificateRequest(),
              let csr = values["csr"], let key = values["privateKey"] else { return nil }
        return CertificateRequestMaterial(csr: csr, privateKey: key)
    }

    public static func pkcs12(privateKey: Data, certificate: Data, password: String) -> Data? {
        GSCreatePKCS12(privateKey, certificate, password)
    }

    public static func isCurrent(certificate: Data) -> Bool {
        GSCertificateIsCurrent(certificate)
    }
}
