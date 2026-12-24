# TODO

Planned improvements that are not done yet.

- **iOS app** create an iOS app with an icon for the status
- **"Remove All Data…" in Settings** delete everything ZWUAL stores, because
  moving the app to the Trash leaves the password and settings behind:
  - ask for confirmation first;
  - log out and stop the keepalive before deleting, so nothing is stored again;
  - delete only ZWUAL's own data: the Keychain item (and the in-memory cache in
    `KeychainHelper`), all `UserDefaults` keys, the HTTP cache and the cookies;
  - report it when deleting fails;
  - translate the texts into every supported language (now English and Dutch);
  - add unit tests for: everything deleted, nothing stored,
    Keychain error, and canceled;
  - then update the privacy policy, README.md and DEVELOPER.md, which now
    describe removal by hand.
