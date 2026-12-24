import XCTest

/// Answers every request of the service in-process, so no test uses the network.
final class MockFirewall: URLProtocol {
    struct Answer {
        var status = 200
        var body = ""
        var redirect: String?
        var error: URLError.Code?
        var delay: TimeInterval = 0
    }

    private static let lock = NSLock()
    private static var _requests: [(request: URLRequest, body: String)] = []
    /// Decides the answer to a request. Set by each test before it starts the service.
    static var answer: (URLRequest) -> Answer = { _ in Answer() }
    static var requests: [(request: URLRequest, body: String)] { lock.withLock { _requests } }

    static func reset() {
        lock.withLock { _requests = [] }
        answer = { _ in Answer() }
    }

    static func requests(to page: String) -> [(request: URLRequest, body: String)] {
        requests.filter { $0.request.url?.lastPathComponent == page }
    }

    static var configuration: URLSessionConfiguration {
        let config = CaptivePortalService.sessionConfiguration
        config.protocolClasses = [MockFirewall.self]
        return config
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.withLock { Self._requests.append((request, Self.body(of: request))) }
        let answer = Self.answer(request)
        if answer.delay > 0 { Thread.sleep(forTimeInterval: answer.delay) }
        if let code = answer.error {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        var headers: [String: String] = [:]
        if let redirect = answer.redirect { headers["Location"] = redirect }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        if let redirect = answer.redirect, let url = URL(string: redirect, relativeTo: request.url) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: url.absoluteURL), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands the body to a protocol as a stream.
    private static func body(of request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// An in-memory Keychain with a settable failure.
final class FakeKeychain {
    var items: [String: Data] = [:]
    var failure: OSStatus?

    var backend: KeychainBackend {
        func account(_ query: CFDictionary) -> String { (query as NSDictionary)[kSecAttrAccount] as! String }
        func value(_ query: CFDictionary) -> Data? { (query as NSDictionary)[kSecValueData] as? Data }
        return KeychainBackend(
            add: { [self] in
                if let failure { return failure }
                items[account($0)] = value($0)
                return errSecSuccess
            },
            update: { [self] in
                if let failure { return failure }
                guard items[account($0)] != nil else { return errSecItemNotFound }
                items[account($0)] = value($1)
                return errSecSuccess
            },
            copy: { [self] query, result in
                guard let data = items[account(query)] else { return errSecItemNotFound }
                result?.pointee = data as CFData
                return errSecSuccess
            },
            delete: { [self] in items.removeValue(forKey: account($0)) == nil ? errSecItemNotFound : errSecSuccess })
    }
}

/// Clean settings, cookies and Keychain for every test. The test bundle has no host app,
/// so `UserDefaults.standard` is that of the test runner, never that of ZWUAL itself.
@MainActor
class ZWUALTestCase: XCTestCase {
    let keychain = FakeKeychain()

    override func setUp() async throws {
        cleanUp()
        KeychainHelper.backend = keychain.backend
    }

    override func tearDown() async throws { cleanUp() }

    private func cleanUp() {
        for key in [DefaultsKey.loginURL, DefaultsKey.username, DefaultsKey.portalProfile, DefaultsKey.theme,
                    DefaultsKey.acceptedCertificates, DefaultsKey.showPortalSettings] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        CaptivePortalService.clearCookies()
        MockFirewall.reset()
        KeychainHelper.backend = keychain.backend
        KeychainHelper.delete(forKey: KeychainKey.password)
    }

    func configure(url: String = "https://fw.test/start", profile: PortalProfile = .default) throws {
        UserDefaults.standard.set(url, forKey: DefaultsKey.loginURL)
        UserDefaults.standard.set("alice", forKey: DefaultsKey.username)
        try KeychainHelper.save(password: "p&ss", forKey: KeychainKey.password)
        profile.save()
    }

    func makeService(keepAlive: TimeInterval = 30) -> CaptivePortalService {
        CaptivePortalService(configuration: MockFirewall.configuration, keepAliveInterval: keepAlive)
    }

    func waitUntil(_ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
                   _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else { return XCTFail("timeout: \(what)", file: file, line: line) }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
