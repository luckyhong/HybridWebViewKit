import CryptoKit
import Foundation
import Security

/// Extracts the `SubjectPublicKeyInfo` from an X.509 certificate and hashes it, the
/// form used for public key pinning. Every failure to read the bytes is reported as
/// `nil` so callers can fail closed.
package enum HybridWebPublicKeyHasher {
    /// The complete SPKI element, including its own tag and length bytes.
    package static func subjectPublicKeyInfo(certificateDER: Data) -> Data? {
        let bytes = [UInt8](certificateDER)
        // Certificate ::= SEQUENCE { tbsCertificate, signatureAlgorithm, signature }
        guard let certificate = DERElement.read(in: bytes, at: 0, limit: bytes.count),
              certificate.tag == 0x30,
              let tbs = DERElement.read(in: bytes, at: certificate.contentStart, limit: certificate.end),
              tbs.tag == 0x30
        else { return nil }

        var offset = tbs.contentStart
        // Optional `[0] EXPLICIT version`.
        guard let first = DERElement.read(in: bytes, at: offset, limit: tbs.end) else { return nil }
        if first.tag == 0xA0 {
            offset = first.end
        }
        // serialNumber, signature, issuer, validity, subject.
        for _ in 0..<5 {
            guard let skipped = DERElement.read(in: bytes, at: offset, limit: tbs.end) else { return nil }
            offset = skipped.end
        }
        guard let element = DERElement.read(in: bytes, at: offset, limit: tbs.end), element.tag == 0x30 else {
            return nil
        }
        return Data(bytes[element.start..<element.end])
    }

    /// SHA-256 of the SPKI, 32 bytes, or `nil` when the certificate is unreadable.
    package static func spkiSHA256(certificateDER: Data) -> Data? {
        guard let spki = subjectPublicKeyInfo(certificateDER: certificateDER) else { return nil }
        return Data(SHA256.hash(data: spki))
    }

    package static func spkiSHA256(of certificate: SecCertificate) -> Data? {
        spkiSHA256(certificateDER: SecCertificateCopyData(certificate) as Data)
    }
}

/// One DER element located inside a byte array. All offsets are validated against the
/// enclosing limit when the element is read, so slicing by them cannot go out of bounds.
private struct DERElement {
    let tag: UInt8
    let start: Int
    let contentStart: Int
    let end: Int

    /// Reads the element header at `offset`. Returns `nil` for high tag numbers,
    /// indefinite lengths, lengths wider than 4 bytes, and anything that would run past `limit`.
    static func read(in bytes: [UInt8], at offset: Int, limit: Int) -> DERElement? {
        guard offset >= 0, limit <= bytes.count, offset < limit else { return nil }
        let tag = bytes[offset]
        guard tag & 0x1F != 0x1F else { return nil }
        var cursor = offset + 1
        guard cursor < limit else { return nil }
        let first = bytes[cursor]
        cursor += 1

        var length = 0
        if first & 0x80 == 0 {
            length = Int(first)
        } else {
            let count = Int(first & 0x7F)
            guard count >= 1, count <= 4, limit - cursor >= count else { return nil }
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[cursor])
                cursor += 1
            }
        }
        // At most four length bytes cannot overflow a 64-bit Int, but stay safe where Int is narrower.
        guard length >= 0, length <= limit - cursor else { return nil }
        return DERElement(tag: tag, start: offset, contentStart: cursor, end: cursor + length)
    }
}
