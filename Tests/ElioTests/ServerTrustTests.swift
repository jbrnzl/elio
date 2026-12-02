import Foundation
import Security
import Testing
@testable import Elio

@MainActor
struct ServerTrustTests {
    private static let selfSigned = "MIIBWzCCAQKgAwIBAgIUVXawL0FKqv9KRTL//eb42wDquZcwCgYIKoZIzj0EAwIwFDESMBAGA1UEAwwJZWxpby50ZXN0MB4XDTI2MTIwMjIyMjc0OVoXDTM2MTEyOTIyMjc0OVowFDESMBAGA1UEAwwJZWxpby50ZXN0MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEESqRmELMsZASv4GKWMj0W3AqSmG9nbHq/kWm1KdkY+AsmTvUFiCBBtrFq+i7dA43K9ueXX6mIBZ8gTpqCFSkmqMyMDAwHQYDVR0OBBYEFFJBKk0UmsW9vc6p/9Lbmi+Yk6RiMA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDRwAwRAIgIHf1Vd0dw9f7zjf+cr95SZ8P+NoOq4x5amHjk+kR9L0CIDBpiX4lPmFmYWFBNyfMJKfRN5xqZWrwLzC95YQRmKCk"

    @Test func aTrustIsEvaluatedFromTheMainThreadWithoutTrapping() async throws {
        let data = try #require(Data(base64Encoded: Self.selfSigned))
        let certificate = try #require(SecCertificateCreateWithData(nil, data as CFData))
        var trust: SecTrust?
        SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, "elio.test" as CFString), &trust)
        let valid = await withCheckedContinuation { done in
            FilSession.evaluate(try! #require(trust)) { done.resume(returning: $0) }
        }
        #expect(!valid)
    }
}
