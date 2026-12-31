import Foundation
import CryptoKit
import CommonCrypto

// MARK: - Small unsigned big integer

/// Minimal unsigned big integer used by the SRP client.
///
/// Words are 32-bit limbs stored little-endian (least significant first) with
/// no trailing zero limbs, so an empty array is zero.
struct BigUInt: Equatable, Comparable, Sendable {
    var limbs: [UInt32]

    init(limbs: [UInt32]) {
        self.limbs = BigUInt.normalized(limbs)
    }

    init(_ value: UInt64) {
        if value == 0 {
            self.limbs = []
        } else {
            var out: [UInt32] = [UInt32(truncatingIfNeeded: value)]
            let high = UInt32(truncatingIfNeeded: value >> 32)
            if high != 0 { out.append(high) }
            self.limbs = out
        }
    }

    /// Reads big-endian bytes (as used by Apple's plists and TLS-style SRP).
    init(data: Data) {
        var out: [UInt32] = []
        out.reserveCapacity((data.count + 3) / 4)
        var current: UInt32 = 0
        var shift: UInt32 = 0
        for byte in data.reversed() {
            current |= UInt32(byte) << shift
            shift += 8
            if shift == 32 {
                out.append(current)
                current = 0
                shift = 0
            }
        }
        if shift > 0 { out.append(current) }
        self.limbs = BigUInt.normalized(out)
    }

    init?(hexString: String) {
        let cleaned = hexString.filter { !$0.isWhitespace }
        guard cleaned.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(cleaned.count / 2)
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            guard let byte = UInt8(cleaned[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(data: Data(bytes))
    }

    private static func normalized(_ input: [UInt32]) -> [UInt32] {
        var out = input
        while let last = out.last, last == 0 { out.removeLast() }
        return out
    }

    static let zero = BigUInt(limbs: [])
    static let one = BigUInt(1)

    var isZero: Bool { limbs.isEmpty }

    var bitLength: Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    func bit(at index: Int) -> Bool {
        let word = index / 32
        guard index >= 0, word < limbs.count else { return false }
        return ((limbs[word] >> UInt32(index % 32)) & 1) == 1
    }

    static func < (lhs: BigUInt, rhs: BigUInt) -> Bool {
        if lhs.limbs.count != rhs.limbs.count { return lhs.limbs.count < rhs.limbs.count }
        guard !lhs.limbs.isEmpty else { return false }
        for index in stride(from: lhs.limbs.count - 1, through: 0, by: -1) {
            if lhs.limbs[index] != rhs.limbs[index] { return lhs.limbs[index] < rhs.limbs[index] }
        }
        return false
    }

    static func + (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        let count = max(lhs.limbs.count, rhs.limbs.count)
        var out = [UInt32](repeating: 0, count: count + 1)
        var carry: UInt64 = 0
        for index in 0..<count {
            let a = index < lhs.limbs.count ? UInt64(lhs.limbs[index]) : 0
            let b = index < rhs.limbs.count ? UInt64(rhs.limbs[index]) : 0
            let sum = a + b + carry
            out[index] = UInt32(truncatingIfNeeded: sum)
            carry = sum >> 32
        }
        out[count] = UInt32(truncatingIfNeeded: carry)
        return BigUInt(limbs: out)
    }

    /// Unsigned subtraction; requires `lhs >= rhs`.
    static func - (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        var out = lhs.limbs
        var borrow: UInt64 = 0
        for index in 0..<out.count {
            let a = UInt64(out[index])
            let b = (index < rhs.limbs.count ? UInt64(rhs.limbs[index]) : 0) + borrow
            if a >= b {
                out[index] = UInt32(truncatingIfNeeded: a - b)
                borrow = 0
            } else {
                out[index] = UInt32(truncatingIfNeeded: (UInt64(1) << 32) + a - b)
                borrow = 1
            }
        }
        return BigUInt(limbs: out)
    }

    static func * (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        guard !lhs.limbs.isEmpty, !rhs.limbs.isEmpty else { return .zero }
        var out = [UInt32](repeating: 0, count: lhs.limbs.count + rhs.limbs.count)
        for i in 0..<lhs.limbs.count {
            var carry: UInt64 = 0
            let a = UInt64(lhs.limbs[i])
            for j in 0..<rhs.limbs.count {
                let t = a * UInt64(rhs.limbs[j]) + UInt64(out[i + j]) + carry
                out[i + j] = UInt32(truncatingIfNeeded: t)
                carry = t >> 32
            }
            var k = i + rhs.limbs.count
            while carry != 0 {
                guard k < out.count else { break }
                let t = UInt64(out[k]) + carry
                out[k] = UInt32(truncatingIfNeeded: t)
                carry = t >> 32
                k += 1
            }
        }
        return BigUInt(limbs: out)
    }

    private func shiftedLeftOne() -> BigUInt {
        var out = limbs
        var carry: UInt32 = 0
        for index in 0..<out.count {
            let next = out[index] >> 31
            out[index] = (out[index] << 1) | carry
            carry = next
        }
        if carry != 0 { out.append(carry) }
        return BigUInt(limbs: out)
    }

    private mutating func setLowBit() {
        if limbs.isEmpty {
            limbs = [1]
        } else {
            limbs[0] |= 1
        }
    }

    /// Bitwise long division. Only used for one-off reductions outside the hot
    /// SRP exponentiation path (which uses `MontgomeryModulus`).
    static func remainder(_ dividend: BigUInt, _ divisor: BigUInt) -> BigUInt {
        precondition(!divisor.isZero, "division by zero")
        if dividend < divisor { return dividend }
        var result = BigUInt.zero
        for index in stride(from: dividend.bitLength - 1, through: 0, by: -1) {
            result = result.shiftedLeftOne()
            if dividend.bit(at: index) { result.setLowBit() }
            if result >= divisor { result = result - divisor }
        }
        return result
    }

    static func % (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        remainder(lhs, rhs)
    }

    /// Big-endian representation padded (or truncated) to `size` bytes.
    func serialize(paddedTo size: Int) -> Data {
        var out = Data(count: size)
        var offset = size
        for limb in limbs {
            for shift in stride(from: 0, through: 24, by: 8) {
                guard offset > 0 else { break }
                offset -= 1
                out[offset] = UInt8((limb >> UInt32(shift)) & 0xFF)
            }
        }
        return out
    }

    static func random(bitWidth: Int) -> BigUInt {
        let wordCount = max(1, (bitWidth + 31) / 32)
        var words: [UInt32] = []
        words.reserveCapacity(wordCount)
        for _ in 0..<wordCount {
            words.append(UInt32.random(in: UInt32.min...UInt32.max))
        }
        let excess = wordCount * 32 - bitWidth
        if excess > 0 {
            words[wordCount - 1] &= UInt32.max >> UInt32(excess)
        }
        if words.allSatisfy({ $0 == 0 }) { words[0] = 1 }
        return BigUInt(limbs: words)
    }
}

// MARK: - Montgomery arithmetic

/// Montgomery multiplication modulo an odd 2048-bit modulus, using 32-bit
/// limbs and CIOS multiplication. Keeps SRP exponentiation fast (milliseconds
/// instead of seconds) on device.
struct MontgomeryModulus: Sendable {
    let modulus: [UInt32]
    let size: Int
    let n0inv: UInt32
    let r2: [UInt32]
    let one: [UInt32]

    init?(modulus input: [UInt32]) {
        guard let low = input.first, input.count >= 2, low & 1 == 1 else { return nil }
        let s = input.count
        let fixedModulus = MontgomeryModulus.fixed(input, size: s)

        var inv: UInt32 = 1
        for _ in 0..<5 {
            inv = inv &* (2 &- low &* inv)
        }

        var one = [UInt32](repeating: 0, count: s)
        one[0] = 1

        // R^2 mod N with R = 2^(32*s): start at 1 and double 2*32*s times.
        var r2 = one
        for _ in 0..<(2 * 32 * s) {
            r2 = MontgomeryModulus.addMod(r2, r2, size: s, modulus: fixedModulus)
        }

        self.size = s
        self.modulus = fixedModulus
        self.n0inv = 0 &- inv
        self.one = one
        self.r2 = r2
    }

    private static func fixed(_ digits: [UInt32], size: Int) -> [UInt32] {
        var out = digits
        if out.count > size { out = Array(out.prefix(size)) }
        if out.count < size { out.append(contentsOf: [UInt32](repeating: 0, count: size - out.count)) }
        return out
    }

    private static func gte(_ a: [UInt32], _ b: [UInt32], size: Int) -> Bool {
        var index = size - 1
        while index >= 0 {
            if a[index] != b[index] { return a[index] > b[index] }
            index -= 1
        }
        return true
    }

    private static func addRaw(_ a: [UInt32], _ b: [UInt32], size: Int) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: size)
        var carry: UInt64 = 0
        for index in 0..<size {
            let sum = UInt64(a[index]) + UInt64(b[index]) + carry
            out[index] = UInt32(truncatingIfNeeded: sum)
            carry = sum >> 32
        }
        return out
    }

    private static func subMod(_ a: [UInt32], _ b: [UInt32], size: Int) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: size)
        var borrow: UInt64 = 0
        for index in 0..<size {
            let av = UInt64(a[index])
            let bv = UInt64(b[index]) + borrow
            if av >= bv {
                out[index] = UInt32(truncatingIfNeeded: av - bv)
                borrow = 0
            } else {
                out[index] = UInt32(truncatingIfNeeded: (UInt64(1) << 32) + av - bv)
                borrow = 1
            }
        }
        return out
    }

    /// (a + b) mod N for canonical inputs a, b < N.
    private static func addMod(_ a: [UInt32], _ b: [UInt32], size: Int, modulus: [UInt32]) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: size)
        var carry: UInt64 = 0
        for index in 0..<size {
            let sum = UInt64(a[index]) + UInt64(b[index]) + carry
            out[index] = UInt32(truncatingIfNeeded: sum)
            carry = sum >> 32
        }
        if carry != 0 || gte(out, modulus, size: size) {
            out = subMod(out, modulus, size: size)
        }
        return out
    }

    /// (a - b) mod N for canonical inputs a, b < N.
    func subtractMod(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        if MontgomeryModulus.gte(a, b, size: size) {
            return MontgomeryModulus.subMod(a, b, size: size)
        }
        // a + N wraps mod 2^(32*size); subtracting b then yields a + N - b.
        let sum = MontgomeryModulus.addRaw(a, modulus, size: size)
        return MontgomeryModulus.subMod(sum, b, size: size)
    }

    /// CIOS Montgomery multiplication: a * b * R^-1 mod N.
    func multiply(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        let s = size
        let n = modulus
        var t = [UInt32](repeating: 0, count: s + 2)

        for i in 0..<s {
            var carry: UInt64 = 0
            let ai = UInt64(a[i])
            for j in 0..<s {
                let uv = UInt64(t[j]) + ai * UInt64(b[j]) + carry
                t[j] = UInt32(truncatingIfNeeded: uv)
                carry = uv >> 32
            }
            var uv = UInt64(t[s]) + carry
            t[s] = UInt32(truncatingIfNeeded: uv)
            t[s + 1] = UInt32(truncatingIfNeeded: uv >> 32)

            let m = t[0] &* n0inv
            let mv = UInt64(m)
            uv = UInt64(t[0]) + mv * UInt64(n[0])
            carry = uv >> 32
            for j in 1..<s {
                uv = UInt64(t[j]) + mv * UInt64(n[j]) + carry
                t[j - 1] = UInt32(truncatingIfNeeded: uv)
                carry = uv >> 32
            }
            uv = UInt64(t[s]) + carry
            t[s - 1] = UInt32(truncatingIfNeeded: uv)
            t[s] = t[s + 1] &+ UInt32(truncatingIfNeeded: uv >> 32)
            t[s + 1] = 0
        }

        var result = Array(t[0..<s])
        if t[s] != 0 || MontgomeryModulus.gte(result, modulus, size: s) {
            result = MontgomeryModulus.subMod(result, modulus, size: s)
        }
        return result
    }

    func toMontgomery(_ value: [UInt32]) -> [UInt32] {
        multiply(value, r2)
    }

    func fromMontgomery(_ value: [UInt32]) -> [UInt32] {
        multiply(value, one)
    }

    func multiplyMod(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        fromMontgomery(multiply(toMontgomery(a), toMontgomery(b)))
    }

    /// Returns base^exponent mod N in the normal (non-Montgomery) domain.
    func power(base: [UInt32], exponent: BigUInt) -> [UInt32] {
        let baseMont = toMontgomery(base)
        var result = toMontgomery(one)
        var started = false
        var index = exponent.bitLength - 1
        while index >= 0 {
            if started { result = multiply(result, result) }
            if exponent.bit(at: index) {
                result = multiply(result, baseMont)
                started = true
            }
            index -= 1
        }
        return fromMontgomery(result)
    }
}

// MARK: - SRP-6a client for Apple Grand Slam

/// SRP-6a client matching Apple's Grand Slam / Xcode sign-in handshake.
///
/// Formula notes (same as GSACryptoKit / SideSign):
/// - k = SHA256(N || pad(g))
/// - u = SHA256(A || B)
/// - x = SHA256(salt || SHA256(":" || derivedPasswordKey))
/// - M1 = SHA256(H(N) xor H(g) || H(username) || salt || A || B || K)
/// - M2 = SHA256(A || M1 || K)
final class SRPClient {
    static let groupSize = 256
    private static let groupWords = 64

    private static let nHex = """
    AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050\
    A37329CBB4A099ED8193E0757767A13DD52312AB4B03310DCD7F48A9DA04FD50\
    E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B8\
    55F97993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E446B14773B\
    CA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748\
    544523B524B0D57D5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6\
    AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6\
    94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73
    """

    private static let modulusValue: BigUInt = {
        guard let value = BigUInt(hexString: SRPClient.nHex) else {
            preconditionFailure("Invalid SRP modulus")
        }
        return value
    }()

    private static let nData: Data = SRPClient.modulusValue.serialize(paddedTo: SRPClient.groupSize)

    private static let gData: Data = {
        var data = Data(count: SRPClient.groupSize - 1)
        data.append(2)
        return data
    }()

    private let n: BigUInt
    private let g: BigUInt
    private let k: BigUInt
    private let nLimbs: [UInt32]
    private let mont: MontgomeryModulus
    private let gLimbs: [UInt32]
    private let kLimbs: [UInt32]

    private var privateKey: BigUInt?
    private var publicKey: BigUInt?
    private var sessionKeyData: Data?
    private var expectedM2: Data?

    init() {
        let modulus = SRPClient.modulusValue
        let fixedModulus = SRPClient.padded(modulus.limbs, to: SRPClient.groupWords)
        guard let mont = MontgomeryModulus(modulus: fixedModulus) else {
            preconditionFailure("SRP modulus must be odd")
        }
        self.n = modulus
        self.g = BigUInt(2)
        self.nLimbs = fixedModulus
        self.mont = mont
        self.gLimbs = SRPClient.padded(self.g.limbs, to: SRPClient.groupWords)
        let kValue = BigUInt(data: GSACrypto.sha256(SRPClient.nData + SRPClient.gData))
        self.k = kValue
        self.kLimbs = SRPClient.padded(kValue.limbs, to: SRPClient.groupWords)
    }

    private static func padded(_ digits: [UInt32], to count: Int) -> [UInt32] {
        var out = digits
        if out.count < count { out.append(contentsOf: [UInt32](repeating: 0, count: count - out.count)) }
        if out.count > count { out = Array(out.prefix(count)) }
        return out
    }

    /// Generates the client ephemeral key pair and returns the 256-byte public key A.
    func startAuthentication() -> Data? {
        // Apple hashes A without leading zeros. A full-width one avoids the difference.
        var a = BigUInt.random(bitWidth: 256)
        var aValue = BigUInt(limbs: mont.power(base: gLimbs, exponent: a))
        while aValue.bitLength <= (SRPClient.groupSize - 1) * 8 {
            a = BigUInt.random(bitWidth: 256)
            aValue = BigUInt(limbs: mont.power(base: gLimbs, exponent: a))
        }
        self.privateKey = a
        self.publicKey = aValue
        return aValue.serialize(paddedTo: SRPClient.groupSize)
    }

    /// Computes M1 from Apple's `init` challenge. `password` is the PBKDF2-derived key.
    func processChallenge(
        username: String,
        password: Data,
        salt: Data,
        serverPublicKey bData: Data
    ) -> Data? {
        guard let a = privateKey, let publicKey = publicKey else { return nil }

        let bValue = BigUInt(data: bData)
        guard !(bValue % n).isZero else { return nil }

        let aData = publicKey.serialize(paddedTo: SRPClient.groupSize)
        let u = BigUInt(data: GSACrypto.sha256(aData + bValue.serialize(paddedTo: SRPClient.groupSize)))
        guard !u.isZero else { return nil }

        let h1 = GSACrypto.sha256(Data(":".utf8) + password)
        let x = BigUInt(data: GSACrypto.sha256(salt + h1))

        let vLimbs = mont.power(base: gLimbs, exponent: x)
        let kvLimbs = mont.multiplyMod(kLimbs, vLimbs)
        let bLimbs = SRPClient.padded(BigUInt.remainder(bValue, n).limbs, to: SRPClient.groupWords)
        let baseLimbs = mont.subtractMod(bLimbs, kvLimbs)

        let exponent = a + u * x
        let sLimbs = mont.power(base: baseLimbs, exponent: exponent)
        // K hashes S without leading zeros.
        let sValue = BigUInt(limbs: sLimbs)
        let sBytes = sValue.serialize(paddedTo: (sValue.bitLength + 7) / 8)
        let sessionKey = GSACrypto.sha256(sBytes)
        self.sessionKeyData = sessionKey

        let hn = GSACrypto.sha256(SRPClient.nData)
        let hg = GSACrypto.sha256(SRPClient.gData)
        var hxor = Data(count: 32)
        for index in 0..<32 {
            hxor[index] = hn[index] ^ hg[index]
        }
        let hu = GSACrypto.sha256(Data(username.utf8))
        let m1 = GSACrypto.sha256(hxor + hu + salt + aData + bData + sessionKey)
        self.expectedM2 = GSACrypto.sha256(aData + m1 + sessionKey)
        return m1
    }

    func verifyServerProof(_ proof: Data) -> Bool {
        guard let expectedM2 else { return false }
        return proof == expectedM2
    }

    var sessionKeyValue: Data? { sessionKeyData }
}

// MARK: - Crypto helpers

/// Thin wrappers over CryptoKit / CommonCrypto used by the GSA sign-in flow.
enum GSACrypto {
    static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    static func hexString(_ data: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(data.count * 2)
        for byte in data {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func hmacSHA256(key: Data, data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    static func pbkdf2SHA256(password: Data, salt: Data, rounds: Int, outputLength: Int) -> Data? {
        guard rounds > 0, outputLength > 0 else { return nil }
        let hmacKey = SymmetricKey(data: password)
        let hashLength = 32
        let blockCount = (outputLength + hashLength - 1) / hashLength
        var derived = Data()
        derived.reserveCapacity(blockCount * hashLength)
        for blockIndex in 1...blockCount {
            var indexData = Data(count: 4)
            indexData[0] = UInt8((blockIndex >> 24) & 0xFF)
            indexData[1] = UInt8((blockIndex >> 16) & 0xFF)
            indexData[2] = UInt8((blockIndex >> 8) & 0xFF)
            indexData[3] = UInt8(blockIndex & 0xFF)
            var u = Data(HMAC<SHA256>.authenticationCode(for: salt + indexData, using: hmacKey))
            var block = u
            if rounds > 1 {
                for _ in 1..<rounds {
                    u = Data(HMAC<SHA256>.authenticationCode(for: u, using: hmacKey))
                    for index in 0..<hashLength {
                        block[index] ^= u[index]
                    }
                }
            }
            derived.append(block)
        }
        return Data(derived.prefix(outputLength))
    }

    static func aesCBCDecrypt(key: Data, iv: Data, ciphertext: Data) -> Data? {
        let blockSize = kCCBlockSizeAES128
        guard iv.count >= blockSize,
              key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES192 || key.count == kCCKeySizeAES256,
              !ciphertext.isEmpty,
              ciphertext.count % blockSize == 0 else { return nil }
        let ivData = Data(iv.prefix(blockSize))
        var output = Data(count: ciphertext.count + blockSize)
        let outputCapacity = output.count
        var moved = 0
        let status: CCCryptorStatus = output.withUnsafeMutableBytes { outBuffer in
            ciphertext.withUnsafeBytes { inBuffer in
                ivData.withUnsafeBytes { ivBuffer in
                    key.withUnsafeBytes { keyBuffer in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBuffer.baseAddress,
                            key.count,
                            ivBuffer.baseAddress,
                            inBuffer.baseAddress,
                            ciphertext.count,
                            outBuffer.baseAddress,
                            outputCapacity,
                            &moved
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess, moved > 0, moved <= output.count else { return nil }
        output.removeSubrange(moved..<output.count)
        return output
    }

    static func aesGCMDecrypt(key: Data, nonce: Data, aad: Data, ciphertext: Data, tag: Data) -> Data? {
        guard key.count == 16 || key.count == 24 || key.count == 32 else { return nil }
        guard tag.count == 16 else { return nil }
        guard let gcmNonce = try? AES.GCM.Nonce(data: nonce) else { return nil }
        do {
            let box = try AES.GCM.SealedBox(nonce: gcmNonce, ciphertext: ciphertext, tag: tag)
            let symmetricKey = SymmetricKey(data: key)
            if aad.isEmpty {
                return try AES.GCM.open(box, using: symmetricKey)
            }
            return try AES.GCM.open(box, using: symmetricKey, authenticating: aad)
        } catch {
            return nil
        }
    }
}
