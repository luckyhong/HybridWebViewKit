import Foundation
import Security
import XCTest

@testable import HybridWebRuntime

/// The fixtures below are self-signed certificates generated once with OpenSSL 4.1.1:
///
///     openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=pin.test -days 3650 -keyout k.pem -out c.pem
///     openssl req -x509 -newkey rsa:3072 -nodes -subj /CN=pin.test -days 3650 -keyout k.pem -out c.pem
///     openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj /CN=pin.test -days 3650 -keyout k.pem -out c.pem
///     openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-384 -nodes -subj /CN=pin.test -days 3650 -keyout k.pem -out c.pem
///     openssl req -x509 -x509v1 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj /CN=pin.test -days 3650 -keyout k.pem -out c.pem
///
/// The last one is a version 1 certificate: its `TBSCertificate` has no `[0] version` field.
///
/// `der` is `openssl x509 -in c.pem -outform der | base64`.
/// `spkiSHA256` is
/// `openssl x509 -in c.pem -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64`.
final class HybridWebPublicKeyHasherTests: XCTestCase {
    struct Fixture {
        let name: String
        let der: String
        let spkiSHA256: String
    }

    static let fixtures: [Fixture] = [
        Fixture(
            name: "rsa2048",
            der: """
                MIIC5jCCAc6gAwIBAgIUSXEyKexz4tKJVbKv+Wqkh21XhMEwDQYJKoZIhvcNAQELBQAwEzERMA8GA1UEAwwIcGluLnRlc3Qw
                HhcNMjYxMjEzMDQyMTMyWhcNMzYxMjEwMDQyMTMyWjATMREwDwYDVQQDDAhwaW4udGVzdDCCASIwDQYJKoZIhvcNAQEBBQAD
                ggEPADCCAQoCggEBANXnxkkKy90E1S5hosHYbQ4P1kORCrnStAYVrOwBTNrlWWx9WS2i+Hpc+xRDQTAG3kC/a4gLk7oFFRIQ
                9BHVScom9P8IBz5Pg9eu6GrGJwwyKLzCnNR5VoLug/dKbmM0+ShQecHGUmY9U8EySGmzI8WpYd4YKDmv1Ph/2kJkBPbjqZ6f
                dG1wEc9m5X3NJ9LwF3BXWP7Ro7w1qwkqnEcsfqJvmmSwTeaIas9+O6fVX8UtJsvPe79JiMgYY/vriolXn43iK3ZQk5RsETtF
                KvC3nNBQue31PhOFSV9vEaTVrjfd7zv8Akgz2gbEiUiz8xy6Jk36B51QNIcrjh2nGoTUaA0CAwEAAaMyMDAwHQYDVR0OBBYE
                FB5VolSQyF75AP5YAuv6CBhlQeelMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQELBQADggEBAMss3q52qA3gvgmQrTXL
                sqhY1Xi6dLVUP6/Iy499bYknUfqQB6SgP35f/K7vcY37Ni1OfI8gHUtXPrZ75lGHkLRIX5ZPAd+qWMmzSZxRj2TSUiiWzb8H
                lIK5RVj6QrROsyyvgDo2wmlQtEH7gYSx/xTx0iGtqGG6VzCs1qOwqFlgf1JCf8BbAo3/2G6dPJLzW9BuCwRW5v4ztCo3iRrG
                Cv2++1WMvf4DDVNSxhlHxjwzpDn+V5RIaZLm5hahK6pFhzazOaYyFa/VgEs/F4BPRPqGcKJtqP6GAN2G+oQXlbQxBCaXBkMu
                KnoFNi/poJA4FTL5RaiDQug+qrbeTCatYsk=
                """,
            spkiSHA256: "wH7C9c4txtp9W5s0UbYOHj3VlJPxPDsOvmCvAyMnRMw="
        ),
        Fixture(
            name: "rsa3072",
            der: """
                MIID5jCCAk6gAwIBAgIUVm2iTuBaK6bww88KwLIsE2A9ua0wDQYJKoZIhvcNAQELBQAwEzERMA8GA1UEAwwIcGluLnRlc3Qw
                HhcNMjYxMjEzMDQyMTMyWhcNMzYxMjEwMDQyMTMyWjATMREwDwYDVQQDDAhwaW4udGVzdDCCAaIwDQYJKoZIhvcNAQEBBQAD
                ggGPADCCAYoCggGBAKywqcmxiWDw8rVfmHwiKERiQYMr7FM4X0bLjhWcmdINRAXsfPQjKOwLfzuzQmfXpAnOVUrpVFOxaFNt
                5lFV2Xk8tqXuPz4Agqn6sC9RjcG9Yvey2A10iQEqug43A8u4OL4GxMTk5Qht8kbZzDrNQjmT/CzLIJX5/PWC4B8ghsdzBZWm
                dh8RWxL09e3++H8AZzUGj6EfO8mbMbERxNaaEvTCxDRGczwrw9lLEie+a+/IbyteUi6X6qsOBqwf9+/WHQ+HJZvNUBAE2zIW
                jVmepsfS/9rIsqN8tGQv7fXVR6nphee5WA6JlrpCqYhrwewqd5yhw6RqeUv6+iJ7aHt//9g6ErCZJ1vPswiV2xCcZ3k0jnxA
                lBAB6iGB8eaHBnfKLjd2283CUeF40YeWYexpdkt2N65rokL985jvHv7NPg2x3naMzEswCFKpmfy5BVA6HdKs7H4x5UUzILi5
                pKuAqpUFXan/XW2vnmyMYhW37G3JPz3Ws82pc22P2bjKMR4gJQIDAQABozIwMDAdBgNVHQ4EFgQUJ3VWwM5B+7pK1tCATxR3
                BPgRJVYwDwYDVR0TAQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAAOCAYEALHqs4+h2dShz0KcNPy+vJbXLgxXBqKPtphvUl+4o
                QVFkAfacC+YBEYK0ett4+JrLjanps7uAIGa27zjZyW+OS+e2hv9PYy5u4BncyFFYntkpW5rKYkiNBkuGAoGFiUz2zXoA5/Eh
                b++rO5iHOpx6RZldbtZbAZUoZtXZZsDxElgooc/al29ELsVNk+3l2zYtR5U6yDAeElKLZfQ/Kv1dpa+U4eg9yTAJOq3Iimkn
                B66JtYTyGeJdSAnQD5Vkc6oNuMBybCqgLfKLDaFC2BXTznD/uUNoovZDtSnK2a3R/18wkJBXg1lM+hNz6W5XVKoP6UMVoo9i
                PsYTBcpCBDKg91C5o6elBnszQxs1Nh6K2d3zUAduTP4NfvqNLSqFA/rxL2GvIXPjpo54fWsSuaoDf6ajl/rsp3gNnWpwfX4X
                MTxXL1+qLIScpQFGX9kqyqMzIpLhARWWbMbs6RnxHoiow/BRVr9yDtoaqOLt7Oq3OSmUkgTk64cPhrmbHy8aIBgp
                """,
            spkiSHA256: "bhW8sI/6arxp4P0Tlp0c3l+i2eCmAEIk12YroEPA/40="
        ),
        Fixture(
            name: "ecP256",
            der: """
                MIIBWjCCAQCgAwIBAgIUShpFj2u835CKOR7mUHJDEmWRg+kwCgYIKoZIzj0EAwIwEzERMA8GA1UEAwwIcGluLnRlc3QwHhcN
                MjYxMjEzMDQyMTMyWhcNMzYxMjEwMDQyMTMyWjATMREwDwYDVQQDDAhwaW4udGVzdDBZMBMGByqGSM49AgEGCCqGSM49AwEH
                A0IABLJAuqPQ3fcXHzqROpTj6m18yeFeA6lQfsLifp38AbmKDfUZbsJXR6sXg/HWW0j16Ya5GxSUnuwz5fuyKPq1NPSjMjAw
                MB0GA1UdDgQWBBRDqtYzInAr5JERuwQIZEKD2Z2jtzAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0gAMEUCIQCOiVia
                8rZAgVZeL5a+EWYuUjgaGBUi0nP41CKqQN6dQgIgAZ9ic2d7z98wAl8jMFrdFa2XBf4Cc63D+3JElbtiGzw=
                """,
            spkiSHA256: "P7/CZBTHglxcuoyaJhC3w9vd6aUtEboVsHQQQoVsHAQ="
        ),
        Fixture(
            name: "ecP384",
            der: """
                MIIBljCCAR2gAwIBAgIUcFhgooXge1Ouqi/06vx9MSgbF8UwCgYIKoZIzj0EAwIwEzERMA8GA1UEAwwIcGluLnRlc3QwHhcN
                MjYxMjEzMDQyMTMyWhcNMzYxMjEwMDQyMTMyWjATMREwDwYDVQQDDAhwaW4udGVzdDB2MBAGByqGSM49AgEGBSuBBAAiA2IA
                BKMzJZ+m3IJAeVHD34KLU9U6nLWsd1EuMGJYXslI2t9rHwTYR+WHi+kK+ZZP2uC3sFPATGsr4RP2TA6JCTLEon372M2BB8q6
                CsPmHzAt8Z3JXPZcU1O9JAeoLxqoEjklfaMyMDAwHQYDVR0OBBYEFHJsDGFQ2vcK7c85RkuJByOx+yJnMA8GA1UdEwEB/wQF
                MAMBAf8wCgYIKoZIzj0EAwIDZwAwZAIwXJ7Iobig/TYJ56eJezG7TRN/6Qn9r5eL53y7unyPqmcAz+R/S0WUX2WYFOk2fA7B
                AjAZ4pG3zWnmciumsrcklxoV0MWk92wn2PxyBeaDlAmUIX91iRNLgMiNanDSRmM5hS0=
                """,
            spkiSHA256: "DmfNp6DE3SxiW8uTqn97ljvOh1IM11nYhArkxhXZRe4="
        ),
        Fixture(
            name: "ecP256v1",
            der: """
                MIIBHzCBxwIUNK6axNQO8x1at6PMvrB1bF0w1I4wCgYIKoZIzj0EAwIwEzERMA8GA1UEAwwIcGluLnRlc3QwHhcNMjYxMjEz
                MDQ1OTQ0WhcNMzYxMjEwMDQ1OTQ0WjATMREwDwYDVQQDDAhwaW4udGVzdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABFeo
                L7+Ofr6utDOGL0fgY3KjUkcpxvQ5QaiKqWjIuhJ85mnKNAj3M1JDJPio38SQSjB5d84J66qBNSGNQ0Zz8I4wCgYIKoZIzj0E
                AwIDRwAwRAIgZcvjVubC3AxVmHJC9aKYjrNlAda2RmFVraTmt2u0ATACICu3Rp9YOruJ3SKkHLifFwSkfw5RNFw1Rp4rusIe
                9s4G
                """,
            spkiSHA256: "CkR0eG264OZMG3UlGOTDf1S6x/2F6xDI9yFBgLqD0/8="
        ),
    ]

    static func decode(_ base64: String) -> Data? {
        Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
    }

    func testSPKIHashMatchesOpenSSL() throws {
        for fixture in Self.fixtures {
            let certificate = try XCTUnwrap(Self.decode(fixture.der), fixture.name)
            let hash = HybridWebPublicKeyHasher.spkiSHA256(certificateDER: certificate)
            XCTAssertEqual(hash?.base64EncodedString(), fixture.spkiSHA256, fixture.name)
        }
    }

    func testSecCertificateOverloadMatchesOpenSSL() throws {
        for fixture in Self.fixtures {
            let der = try XCTUnwrap(Self.decode(fixture.der), fixture.name)
            let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, der as CFData), fixture.name)
            let hash = HybridWebPublicKeyHasher.spkiSHA256(of: certificate)
            XCTAssertEqual(hash?.base64EncodedString(), fixture.spkiSHA256, fixture.name)
        }
    }

    func testSubjectPublicKeyInfoIsAWholeSequenceElement() throws {
        for fixture in Self.fixtures {
            let der = try XCTUnwrap(Self.decode(fixture.der), fixture.name)
            let spki = try XCTUnwrap(HybridWebPublicKeyHasher.subjectPublicKeyInfo(certificateDER: der), fixture.name)
            XCTAssertEqual(spki.first, 0x30, fixture.name)
            XCTAssertNotNil(der.range(of: spki), fixture.name)
        }
    }

    func testGarbageIsUnreadable() {
        XCTAssertNil(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: Data([0x30, 0x03, 0x01])))
        XCTAssertNil(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: Data()))
        XCTAssertNil(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: Data([0x30, 0x84, 0xFF, 0xFF, 0xFF, 0xFF])))
        XCTAssertNil(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: Data([0x30, 0x85, 0x00, 0x00, 0x00, 0x00, 0x01])))
        XCTAssertNil(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: Data([0x04, 0x00])))
    }

    func testVersion1CertificateHasNoVersionField() throws {
        let fixture = try XCTUnwrap(Self.fixtures.first { $0.name == "ecP256v1" })
        let der = try XCTUnwrap(Self.decode(fixture.der))
        // SEQUENCE (4-byte header), then the TBSCertificate SEQUENCE (3-byte header) starts with the serial INTEGER.
        XCTAssertEqual(der[der.startIndex + 7], 0x02)
        XCTAssertEqual(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: der)?.base64EncodedString(), fixture.spkiSHA256)
    }

    func testMalformedInnerElementsAreUnreadable() {
        // The serial number inside the TBSCertificate uses the indefinite length form (0x80).
        XCTAssertNil(HybridWebPublicKeyHasher.subjectPublicKeyInfo(certificateDER: Data([
            0x30, 0x07, 0x30, 0x05, 0x02, 0x80, 0x01, 0x00, 0x00,
        ])))
        // The serial number claims 5 bytes, more than its TBSCertificate holds, though the input has them.
        XCTAssertNil(HybridWebPublicKeyHasher.subjectPublicKeyInfo(certificateDER: Data([
            0x30, 0x0A, 0x30, 0x04, 0x02, 0x05, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06,
        ])))
        // The TBSCertificate's sixth element, where the SubjectPublicKeyInfo belongs, is not a SEQUENCE.
        XCTAssertNil(HybridWebPublicKeyHasher.subjectPublicKeyInfo(certificateDER: Self.minimalCertificate(spki: [0x04, 0x00])))
        // The same structure with a SEQUENCE there is read.
        XCTAssertEqual(
            HybridWebPublicKeyHasher.subjectPublicKeyInfo(certificateDER: Self.minimalCertificate(spki: [0x30, 0x00])),
            Data([0x30, 0x00])
        )
    }

    /// A version 1 certificate whose fields are empty, with `spki` as the sixth TBSCertificate element.
    private static func minimalCertificate(spki: [UInt8]) -> Data {
        let tbsContent: [UInt8] = [0x02, 0x01, 0x01] + [0x30, 0x00] + [0x30, 0x00] + [0x30, 0x00] + [0x30, 0x00] + spki
        let tbs: [UInt8] = [0x30, UInt8(tbsContent.count)] + tbsContent
        return Data([0x30, UInt8(tbs.count)] + tbs)
    }

    func testTruncatedCertificateIsUnreadable() throws {
        for fixture in Self.fixtures {
            let der = try XCTUnwrap(Self.decode(fixture.der), fixture.name)
            let half = Data(der.prefix(der.count / 2))
            XCTAssertNil(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: half), fixture.name)
        }
    }

    func testEveryPrefixIsHandledWithoutTrapping() throws {
        let der = try XCTUnwrap(Self.decode(Self.fixtures[2].der))
        for length in 0..<der.count {
            XCTAssertNil(HybridWebPublicKeyHasher.spkiSHA256(certificateDER: Data(der.prefix(length))), "\(length)")
        }
    }
}
