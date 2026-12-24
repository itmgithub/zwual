import XCTest

@MainActor
final class SettingsStorageTests: ZWUALTestCase {
    private let suite = "ZWUALTests.settings"

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    func testPasswordIsAddedThenUpdated() throws {
        let key = KeychainKey.password
        XCTAssertFalse(KeychainHelper.hasPassword(forKey: key))
        XCTAssertNil(KeychainHelper.password(forKey: key))
        try KeychainHelper.save(password: "one", forKey: key)
        try KeychainHelper.save(password: "twö", forKey: key)
        XCTAssertEqual(keychain.items[key], Data("twö".utf8))
        XCTAssertEqual(KeychainHelper.password(forKey: key), "twö")
        XCTAssertTrue(KeychainHelper.hasPassword(forKey: key))
        KeychainHelper.delete(forKey: key)
        XCTAssertNil(KeychainHelper.password(forKey: key))
    }

    func testPasswordIsReadFromTheKeychain() {
        keychain.items[KeychainKey.password] = Data("stored".utf8)
        XCTAssertTrue(KeychainHelper.hasPassword(forKey: KeychainKey.password))
        XCTAssertEqual(KeychainHelper.password(forKey: KeychainKey.password), "stored")
    }

    func testFailedSaveIsReportedAndKeepsTheOldPassword() throws {
        try KeychainHelper.save(password: "old", forKey: KeychainKey.password)
        keychain.failure = errSecInteractionNotAllowed
        XCTAssertThrowsError(try KeychainHelper.save(password: "new", forKey: KeychainKey.password)) {
            XCTAssertTrue($0.localizedDescription.contains("could not be saved"), $0.localizedDescription)
        }
        XCTAssertEqual(KeychainHelper.password(forKey: KeychainKey.password), "old")
        XCTAssertEqual(keychain.items[KeychainKey.password], Data("old".utf8))
    }

    func testTheme() throws {
        try withDefaults { defaults in
            XCTAssertEqual(AppTheme.load(from: defaults), .system)
            XCTAssertNil(AppTheme.system.appearance)
            for (theme, name) in [(AppTheme.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
                theme.save(to: defaults)
                XCTAssertEqual(AppTheme.load(from: defaults), theme)
                XCTAssertEqual(theme.appearance?.name, name)
            }
            AppTheme.system.save(to: defaults)
            XCTAssertNil(defaults.string(forKey: DefaultsKey.theme))
            defaults.set("purple", forKey: DefaultsKey.theme)
            XCTAssertEqual(AppTheme.load(from: defaults), .system, "an unknown value is ignored")
        }
    }

    func testLanguage() throws {
        try withDefaults { defaults in
            func load() -> AppLanguage { .load(domain: suite, from: defaults) }
            XCTAssertEqual(load(), .system, "the language list of the system does not count")
            AppLanguage.dutch.save(to: defaults)
            XCTAssertEqual(load(), .dutch)
            defaults.set(["nl-NL", "en"], forKey: DefaultsKey.languages)
            XCTAssertEqual(load(), .dutch, "as macOS System Settings stores it")
            defaults.set(["fr-FR"], forKey: DefaultsKey.languages)
            XCTAssertEqual(load(), .english, "fallback for a language without a translation")
            AppLanguage.system.save(to: defaults)
            XCTAssertEqual(load(), .system)
        }
    }

    /// Every text has a Dutch translation, with the same placeholders.
    func testTranslationsAreComplete() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Localizable", "InfoPlist"] {
            let data = try Data(contentsOf: root.appendingPathComponent("ZWUAL/\(file).xcstrings"))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            for (key, entry) in try XCTUnwrap(json["strings"] as? [String: [String: Any]]) {
                let dutch = ((entry["localizations"] as? [String: Any])?["nl"] as? [String: Any])?["stringUnit"] as? [String: String]
                let value = try XCTUnwrap(dutch?["value"], key)
                XCTAssertEqual(dutch?["state"], "translated", key)
                XCTAssertNotEqual(entry["extractionState"] as? String, "stale", key)
                XCTAssertEqual(value.components(separatedBy: "%").count, key.components(separatedBy: "%").count, key)
            }
        }
    }
}
