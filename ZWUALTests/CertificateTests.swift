import XCTest

/// A TLS challenge with a certificate of our choice; URLSession offers no other way.
private final class FakeSpace: URLProtectionSpace, @unchecked Sendable {
    var trust: SecTrust?
    override var serverTrust: SecTrust? { trust }
}

private final class Sender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}

@MainActor
final class CertificateTests: ZWUALTestCase {
    /// Self-signed public certificate for firewall.test. Its private key was never stored.
    private let certificate = """
        MIIDDDCCAfSgAwIBAgIUClxJNWKi2DS48VMCX870wuo8ha0wDQYJKoZIhvcNAQELBQAwGDEWMBQGA1UEAwwNZmlyZXdhbGwudGVz
        dDAgFw0yNjEyMjQyMDI4MDFaGA8yMTI2MTEzMDIwMjgwMVowGDEWMBQGA1UEAwwNZmlyZXdhbGwudGVzdDCCASIwDQYJKoZIhvcN
        AQEBBQADggEPADCCAQoCggEBAKfMoga+kzwCw7Irg+INDDZgQfuIJbg6VVAbw+BicqA80WwXJ62J9qAZvpsSSaqn4rzoHrfsRqMl
        vg5qKzsg4BJu9R8nh5FFzmYDYlMT+itCiSqmqcIxW3sQJ7QwrQCTbIVDlgQ1bxySSYC1UepymZphisx/b87bl3uvisumKaBVowY2
        AFWod4autBYL2KrvK3+7UsWKiFvE1Sv4Zbbv8UkvEDvsnW3srQpIbwS1N2L9NKhpi4010m/n373dSPW2AohYTDkdh0ZJxcyidoCW
        bBADt0eDf/B7Kr2xUfEY8pz9j/r3FzO6tqhl9XXKbueuQW2Hpn9xWpjxSK+ggqv9vusCAwEAAaNMMEowHQYDVR0OBBYEFMDRWfmj
        fhYl5uVGASAExX7Zous+MA8GA1UdEwEB/wQFMAMBAf8wGAYDVR0RBBEwD4INZmlyZXdhbGwudGVzdDANBgkqhkiG9w0BAQsFAAOC
        AQEAZItdB336IsP+Gsys+S4W9PtX/2DTrFqoayDYItN5fZasD5ASOkU83Jh2++DvHhyvCfCL06X3/D4wcROfU9DVSxwW/Y1VMevp
        Zut8jAOFKBqwOMk6tM/N3bgryUyIxMOYXJ6GYOprHL8rg2EK75t1ZxiC1TRXazeJya5yQ0BxPSe8OE5kSPj5crsx+Mf/jyCtmieW
        8wUGdi1aIrBzoZX66jtMLTzp0dRMGoYDmyd0an39vcW0941TB1mBPp1XTAX57ZEihrmmCnZmZ59oHc3AluD67tdQDGZe4/6+5rMK
        tzK4hitVBPZkbyekp6qCeR14bd+wh9tFJM3D1z2wZTXoWg==
        """

    private func makeTrust(anchored: Bool = false) throws -> SecTrust {
        let data = try XCTUnwrap(Data(base64Encoded: certificate, options: .ignoreUnknownCharacters))
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, data as CFData))
        var trust: SecTrust?
        XCTAssertEqual(SecTrustCreateWithCertificates(cert, SecPolicyCreateBasicX509(), &trust), errSecSuccess)
        if anchored { SecTrustSetAnchorCertificates(trust!, [cert] as CFArray) }
        return try XCTUnwrap(trust)
    }

    private func challenge(_ delegate: CertificateTrustDelegate, _ trust: SecTrust?,
                           method: String = NSURLAuthenticationMethodServerTrust) -> URLSession.AuthChallengeDisposition {
        let space = FakeSpace(host: "firewall.test", port: 443, protocol: "https", realm: nil, authenticationMethod: method)
        space.trust = trust
        let challenge = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                                                   failureResponse: nil, error: nil, sender: Sender())
        var result = URLSession.AuthChallengeDisposition.rejectProtectionSpace
        delegate.urlSession(.shared, didReceive: challenge) { disposition, _ in result = disposition }
        return result
    }

    func testUnknownCertificateIsRefusedUntilAccepted() throws {
        let delegate = CertificateTrustDelegate()
        XCTAssertEqual(challenge(delegate, try makeTrust()), .cancelAuthenticationChallenge)
        let info = try XCTUnwrap(delegate.rejectedCertificate)
        XCTAssertEqual(info.host, "firewall.test")
        XCTAssertEqual(info.subject, "firewall.test")
        XCTAssertEqual(info.fingerprint.count, 32 * 3 - 1)

        CertificateTrustStore.accept(info)
        delegate.reset()
        XCTAssertNil(delegate.rejectedCertificate)
        XCTAssertEqual(challenge(delegate, try makeTrust()), .useCredential)
        guard case .accepted = delegate.decision(forHost: "FIREWALL.test") else { return XCTFail("not accepted") }

        CertificateTrustStore.forget(host: info.host)
        XCTAssertEqual(challenge(delegate, try makeTrust()), .cancelAuthenticationChallenge)
    }

    func testChangedCertificateIsRefused() throws {
        CertificateTrustStore.accept(CertificateInfo(host: "firewall.test", subject: "old", fingerprint: "00:11"))
        XCTAssertEqual(challenge(CertificateTrustDelegate(), try makeTrust()), .cancelAuthenticationChallenge)
    }

    func testSystemTrustedCertificateAndOtherChallenges() throws {
        let delegate = CertificateTrustDelegate()
        XCTAssertEqual(challenge(delegate, try makeTrust(anchored: true)), .useCredential)
        guard case .systemTrusted = delegate.decision(forHost: "firewall.test") else { return XCTFail("not trusted") }
        XCTAssertEqual(challenge(delegate, nil), .performDefaultHandling)
        XCTAssertEqual(challenge(delegate, nil, method: NSURLAuthenticationMethodHTTPBasic), .performDefaultHandling)
    }

    func testRedirectNeverRepeatsThePasswordOverHTTP() {
        func follows(_ from: String, _ to: String, _ method: String) -> Bool {
            let response = HTTPURLResponse(url: URL(string: from)!, statusCode: 307, httpVersion: nil, headerFields: nil)!
            var request = URLRequest(url: URL(string: to)!)
            request.httpMethod = method
            var followed = false
            let task = URLSession.shared.dataTask(with: request)   // never started
            CertificateTrustDelegate().urlSession(.shared, task: task, willPerformHTTPRedirection: response,
                                                  newRequest: request) { followed = $0 != nil }
            return followed
        }
        XCTAssertFalse(follows("https://a.test", "http://a.test", "POST"))
        XCTAssertTrue(follows("https://a.test", "https://b.test", "POST"))
        XCTAssertTrue(follows("http://a.test", "http://b.test", "POST"))
        XCTAssertTrue(follows("https://a.test", "http://a.test", "GET"))
    }

    func testServicePublishesARejectedCertificate() async throws {
        try configure()
        let service = makeService()
        let info = CertificateInfo(host: "FW.test", subject: "fw", fingerprint: "AA")
        await service.certificateRejected(info, attempt: 0)
        XCTAssertEqual(service.state, .failed)
        XCTAssertEqual(service.untrustedCertificate, info)
        service.acceptCertificate(info)
        XCTAssertNil(service.untrustedCertificate)
        XCTAssertEqual(CertificateTrustStore.acceptedFingerprint(forHost: "fw.test"), "AA")
    }

    func testCheckWithoutTLS() async {
        let service = makeService()
        let http = await service.checkCertificate(urlString: "http://fw.test")
        XCTAssertEqual(http, .notTLS)
        guard case .failed = await service.checkCertificate(urlString: "") else { return XCTFail("invalid URL") }
    }
}
