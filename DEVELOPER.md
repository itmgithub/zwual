# ZWUAL — Developer Guide

This guide is for developers who want to understand, build or change ZWUAL.
For what the app does from a user's point of view, read [README.md](README.md)
first. The README is for users only: put everything about building, the code,
`zwual-probe` and releasing here, not there.

ZWUAL is small (about 1,900 lines of Swift in 9 files, plus the 500-line
`zwual-probe` tool), has no third-party dependencies and only two small shell
scripts in `Tools/`. You can read all of it in an hour; this
document tells you where to start and what is not obvious from the code.

---

## Contents

1. [Building and running](#1-building-and-running)
2. [Dependencies](#2-dependencies)
3. [Project layout](#3-project-layout)
4. [Architecture](#4-architecture)
5. [The firewall protocol](#5-the-firewall-protocol)
6. [Certificate trust](#6-certificate-trust)
7. [Persistence](#7-persistence)
8. [Concurrency and threading](#8-concurrency-and-threading)
9. [Localization](#9-localization)
10. [Design patterns used](#10-design-patterns-used)
11. [Coding style](#11-coding-style)
12. [Common changes, step by step](#12-common-changes-step-by-step)
13. [Gotchas and known limitations](#13-gotchas-and-known-limitations)
14. [Releasing](#14-releasing)

---

## 1. Building and running

**Requirements:** a Mac with Xcode 15 or later. The app targets macOS 14
(Sonoma) and later.

1. Open `ZWUAL.xcodeproj`.
2. Select the **ZWUAL** target → *Signing & Capabilities* → choose your own
   team. Change the bundle identifier if you are not the maintainer (see
   [Gotchas](#13-gotchas-and-known-limitations): changing it resets settings).
3. Run (⌘R). The app has no window and no Dock icon. Look for the circle-with-
   diode icon in the menu bar. Right-click it for Settings, About and Quit.

From the command line:

```sh
xcodebuild -project ZWUAL.xcodeproj -target ZWUAL -configuration Debug build
```

The repository contains no shared scheme (`xcuserdata/` is git-ignored), so use
`-target`, not `-scheme`. Xcode creates a scheme on first open. If you set up
CI, mark the scheme as *Shared* in Xcode and commit it.

**Testing against a firewall:** you need a ZyWALL/USG with web authentication
(captive portal) enabled, and an account on it. There are no automated tests
(see [Gotchas](#13-gotchas-and-known-limitations)), but there is a probe tool.

### zwual-probe (command-line tool)

`Tools/zwual-probe` checks a firewall with **the app's own code**
(`CaptivePortalService`, `CertificateTrust`) and prints what it finds and what the app
would conclude. Use it when a firmware behaves differently than expected.

```sh
Tools/build-probe.sh                                   # builds Tools/zwual-probe/zwual-probe
Tools/zwual-probe/zwual-probe https://<firewall>/      # harmless GETs only
Tools/zwual-probe/zwual-probe https://<firewall>/ --user alice --dump /tmp/fw
pbpaste | Tools/zwual-probe/zwual-probe https://<firewall>/ --profile - --print-profile
```

`--profile FILE` (or `-` for stdin) uses a portal profile: the JSON that
*Settings → Portal → Copy profile* puts on the clipboard. Without it the probe
uses the built-in defaults. `--print-profile` prints the profile at the end,
ready for *Paste profile*.

In step 1 the probe reads the login form on the page: the names of the user
and password fields, the form's `action` and any hidden fields. If the field
names differ from the login body, it renames them in the profile (the login
in step 4 then uses them) and prints the profile at the end. Hidden fields are
only shown; add them to the login body yourself if the firewall needs them.

Every answer gets a `rules` line with candidate rules (`status:…`, `url:…`,
`text:…` from the page's message or title).

**Learning rules.** With `--user`, after the login the probe asks *Should this
login have succeeded?* Only you know whether you typed the right password, so
that answer decides where the signals go:

- **n** → `loginFailure` gets the safe failure signals of the answer: an error
  status (≥ 400), a non-zero `error_num`, the page's message (`redfont`), or a
  short plain-text body. Status 200, titles and page names are never used as
  failure rules, since a successful answer can have them too.
- **y** → `loginSuccess` gets the final page (only after a redirect), title or
  message, but only those that do **not** also match a page without a session
  (step 1 and 3). The keepalive answers before and after login give
  `sessionExpired` / `sessionActive` rules in the same way, and if the session
  is really gone after the logout, the logout answer gives `logoutSuccess`.
  Plain-text bodies are never success rules: they often hold a changing value
  (remaining time), and a success rule that stops matching breaks every login.

Nothing is added when a rule in that list already recognises the answer. When
rules were added, the profile is printed at the end. Typical use: run once with
a wrong password, then again with the right one and the printed profile
(`--profile file.json`), and paste the final profile into Settings. Without a
terminal (no `/dev/tty`) the question is skipped.

It shows, in four steps:
1. the login page: redirects, final URL, page type (model, login form,
   message, `error_num`), the `gw_addr` / `mp_idx` the app would use, and the
   login, keepalive and logout URLs that follow from the profile;
2. the TLS certificate per host: trusted by macOS or not, subject, SHA-256;
3. `weblogin.cgi` and the keepalive URL **without** a session (the keepalive
   must be judged "expired" here, or the app cannot detect expiry);
4. with `--user`: a real login (password asked without echo), the app's
   verdict, one keepalive (must be "active"), a logout with its verdict, and a
   keepalive after the logout (must be "expired"; skip both with
   `--no-logout`). Which profile rules matched is shown at each step.

`--dump DIR` saves every received page, with the request in a comment on the
first line. Those pages can contain user names; do not publish them.

The probe accepts any certificate so it can see the pages; the app does not.
Each `--user` run counts as a login attempt on the firewall (lockout rules
apply).

---

## 2. Dependencies

There are **no third-party dependencies**: no Swift Package Manager, CocoaPods
or Carthage. Everything comes from Apple's SDK:

| Framework   | Used for |
|-------------|----------|
| SwiftUI     | Settings and About views, app entry point |
| AppKit      | Menu bar item, context menu, panels, icon drawing |
| Combine     | Observing service state from the menu bar controller |
| Foundation  | `URLSession` networking, `UserDefaults` |
| Security    | Keychain access, certificate trust evaluation |
| CryptoKit   | SHA-256 certificate fingerprints |

Keep it this way if you can. A new dependency must have a license compatible
with BSD 3-Clause (see [LICENSE.txt](LICENSE.txt)).

---

## 3. Project layout

```
ZWUAL/
├── CaptivePortalAgentApp.swift @main entry point; declares no windows
├── AppDelegate.swift         Creates the service and the status bar controller
├── StatusBarController.swift Menu bar icon, clicks, context menu, panels
├── PreferencesView.swift     SwiftUI settings form (incl. certificate UI)
├── AboutView.swift           SwiftUI About window and license popover
├── CaptivePortalService.swift Login / keepalive / logout, connection state, verdicts
├── PortalProfile.swift       Configurable URLs and recognition rules, DefaultsKey
├── CertificateTrust.swift    TLS trust decisions and accepted-certificate store
├── KeychainHelper.swift      Password storage in the Keychain, KeychainKey
├── Localizable.xcstrings     UI strings, English source + Dutch
├── InfoPlist.xcstrings       Localized Info.plist values (copyright, name)
├── Assets.xcassets           AppIcon (all macOS sizes) and AccentColor
├── Info.plist                Bundle settings, ATS exception, LSUIElement
└── ZWUAL.entitlements        App Sandbox + outgoing network
Tools/
├── build-probe.sh            Builds the zwual-probe CLI (swiftc, no Xcode target)
├── clean-test.sh             Removes all stored settings, password and cookies (fresh-install test)
└── zwual-probe/main.swift    Diagnostic CLI, see section 1
LICENSE.txt                   Also bundled into the app, shown in About
docs/AppIcon-1024.png         Master image the AppIcon sizes are made from
```

The Xcode project uses classic groups (not folder references). **A new
source file must be added to the target** (Xcode does this when you create it
through *File → New*).

---

## 4. Architecture

ZWUAL is an AppKit menu bar app with a SwiftUI UI for its two windows, built
around one service object.

```
CaptivePortalAgentApp (@main, SwiftUI App)
  └── AppDelegate (NSApplicationDelegate)
        ├── CaptivePortalService (ObservableObject)  ← single source of truth
        │     ├── URLSession + CertificateTrustDelegate
        │     ├── KeychainHelper / UserDefaults
        │     └── keepalive Task
        └── StatusBarController (AppKit)
              ├── NSStatusItem (icon tinted by service.state)
              ├── context menu: Settings… / About ZWUAL / Quit
              ├── NSPanel → NSHostingView → PreferencesView (SwiftUI)
              └── NSPanel → NSHostingView → AboutView (SwiftUI)
```

### Responsibilities

- **`CaptivePortalAgentApp`**: the SwiftUI `App`. Its only scene is an empty
  `Settings { EmptyView() }`, so SwiftUI opens no windows. All real setup
  happens in `AppDelegate`, connected through `@NSApplicationDelegateAdaptor`.
- **`AppDelegate`**: sets the activation policy to `.accessory` (no Dock icon,
  together with `LSUIElement` in Info.plist), creates the service and the
  status bar controller, and delays quitting until the logout is done (see
  [section 8](#8-concurrency-and-threading)).
- **`CaptivePortalService`**: all networking and connection state. It knows nothing
  about the UI. It publishes `state`, `lastError`, `loginError` and
  `untrustedCertificate`; only the service itself writes them (`private(set)`).
- **`StatusBarController`**: all AppKit UI. It subscribes to the service with
  Combine, redraws the icon when `state` changes, opens Settings when
  `untrustedCertificate` or `loginError` becomes non-nil, and turns clicks into
  service calls.
- **`PreferencesView` / `AboutView`**: SwiftUI views hosted in `NSPanel`s. The
  service is passed into `PreferencesView` with `.environmentObject`. The
  settings themselves are not part of the service: `PreferencesView` reads and
  writes `UserDefaults`, `KeychainHelper` and `CertificateTrustStore` directly,
  and the service reads them again at every login.
- **`CertificateTrust.swift`**: trust decisions for HTTPS connections. See
  [section 6](#6-certificate-trust).
- **`KeychainHelper`**: wraps the Security framework's generic-password API.

### Connection state machine

`ConnectionState` (in `CaptivePortalService.swift`) drives the icon and the left-click
action:

```
              left click                  login OK
disconnected ───────────▶ connecting ───────────────▶ connected
  ▲   ▲   ▲                 │    │                       │
  │   │   └─────────────────┘    │ network / TLS error   │ left click → logout()
  │   │   login rejected by      ▼                       │ keepalive says expired
  │   │   firewall (wrong      failed                    │
  │   │   password, quota, …)    │                       │
  │   └──────────────────────────┘ left click → retry    │
  └──────────────────────────────────────────────────────┘
```

Two kinds of failure are deliberately treated differently:

- **Login rejected by the firewall** (wrong password, locked out, quota, …):
  state goes back to `disconnected` (white icon), and the reason is published
  in `loginError`. `StatusBarController` then opens Settings, which shows the
  message in red. Saving new settings clears it.
- **Could not talk to the firewall** (network, timeout, TLS): state `failed`
  (gray icon), reason in `lastError`. An untrusted certificate additionally sets
  `untrustedCertificate`, which also opens Settings (see
  [section 6](#6-certificate-trust)).

| State          | Icon                   | Left click does |
|----------------|------------------------|-----------------|
| `disconnected` | template (white/black) | `login()`, or opens Settings if not configured |
| `connecting`   | orange                 | `logout()` |
| `connected`    | red                    | `logout()` |
| `failed`       | gray                   | `login()` (retry) |

The icon is drawn in code (`makeFirewallIcon()`), not loaded from the asset
catalog, so it can be a template image in the "disconnected" state and tinted
in the others.

---

## 5. The firewall protocol

ZWUAL imitates the firewall's own captive-portal web page. All of this lives in
`CaptivePortalService.login()`, `startKeepAlive()` and `logout()`.

| Step       | Request | Notes |
|------------|---------|-------|
| Discover   | `GET {login URL}` (follows redirects) | The final URL normally has `gw_addr` and `mp_idx` query parameters. Without them, `gw_addr` = scheme + host + port of the login URL and `mp_idx` = `0`. |
| Login      | `POST {gw_addr}/weblogin.cgi`, form body `username={username}&password={password}&mp_idx={mp_idx}` | Judged by `evaluateLogin(_:profile:)`, see below. |
| Keepalive  | `GET {gw_addr}/access.cgi?callback=getTimes`, every 30 s | HTTP 401/403 or a body containing `"-1"` or `=-1` (default `sessionExpired` rules), a redirect away from `access.cgi` (USG FLEX sends you to `redirect.cgi`), or the login form (built in) → session expired → state `disconnected`. Network errors are ignored until the next try. |
| Logout     | `POST {gw_addr}/setuser.cgi?external`, body `perform=logout&mp_idx=…` | Cookies are cleared **after** the request, because the firewall identifies the session by cookie. The answer is only judged when the profile has logout rules (see below). |

The URLs and the login and logout bodies above are the defaults of the
**portal profile** (`PortalProfile`, *Settings → Portal*). The profile is read
at login and kept for the whole session. Relative URLs are resolved by
`PortalProfile.resolve` against `gw_addr` (treated as a directory, a leading
`/` is ignored); absolute URLs are used as is. `{mp_idx}` is filled in in URLs
and bodies, `{username}` and `{password}` in the login body, all form-encoded,
by `PortalProfile.fill`: one pass, so a password that contains `{password}`
is not expanded again. Change the login body for firmware with other field
names, or to add fields the portal's own form sends. Settings refuses a login
body without `{password}`.

**The Portal tab is hidden** for ordinary users: clicking the shield in the
top-left of Settings 7 times (each click within 1.5 s of the last) shows it,
and 7 more clicks hide it again. A tooltip on the header says so; the README
points users to that tooltip. To find the right Portal settings for a
firewall, administrators use `zwual-probe` (section 1) and paste its
`--print-profile` output with *Paste profile*. The choice is stored in `showPortalSettings`.
A hidden tab does not switch the profile off: a custom profile stays in use.

**Profile rules come first.** Each step has a success and a failure list of
`ResponseRule`s (`status:401`, `status:4xx`, `url:…`, `text:…` or plain text;
case-insensitive *contains*). The verdict functions in `CaptivePortalService`
(`evaluateLogin`, `isSessionExpired(_:keepAliveURL:profile:)`,
`evaluateLogout`) all work the same way:

1. a failure rule matches → failed (for a login, the built-in message is used
   if the built-in detection also rejects, since it is more specific);
2. a success rule matches → success, even when the built-in detection disagrees;
3. there are success rules but none matched → failed;
4. no rules decide → the built-in detection above. For logout there is none:
   the result is `unknown`, treated as success.

Every check that can be written as a rule (status codes, texts) is a
**default rule** in `PortalProfile`, not code, so the Portal tab shows it.
Missing keys in a profile JSON get these defaults; an empty list (`[]`)
really means "no rules".

A logout judged *failed* sets state `failed` (gray icon) with the reason in
`lastError`, because the firewall may still be letting traffic through.

Other details:

- All requests send a desktop Safari `User-Agent` (`browserUserAgent`),
  because some firmware serves different pages to unknown clients.
- Cookies go to `HTTPCookieStorage.shared` (the app's own store, since the app
  is sandboxed).
- Form values are encoded with `String.formEncoded`, which escapes everything
  except the ASCII characters `A–Z a–z 0–9 - . _ ~` (non-ASCII as UTF-8, so `é`
  becomes `%C3%A9`). Do not switch it to `.urlQueryAllowed` or
  `.alphanumerics`: the first leaves `&`, `+` and `=` unescaped, the second lets
  non-ASCII letters through, and both break such passwords.
- **How a rejected login is recognized.** The firewall never returns an error
  status (always HTTP 200), and firmware differs in how it says "no":
  - *External-portal templates* (older ZyWALL/USG) redirect back to the login
    or error page with `error_num=<code>` in the query string, by HTTP 302 or
    by a script in the page.
  - *The built-in login page* of newer firmware (seen on a USG FLEX 50W) returns
    the login form again, with the reason in `<p class="… redfont">`, for
    example `Login denied`. `weblogin.cgi` behaves the same as the form's own
    target (`POST /`).

  `evaluateLoginResponse` (a pure, `static` function) checks, in order:
  1. `error_num` in the final URL (after redirects) or in the HTML, and not
     `0` → rejected, with the message from `message(forErrorNum:)`;
  2. the response contains the login form (`<form name="login">` with a
     password field) → rejected, with the `redfont` text if there is one
     (`message(forDeniedText:)`);
  3. final page is `login…` or `error…` → rejected (generic message);
  4. HTTP status not 200/302 → rejected;
  5. otherwise → success.

  Known error phrases (`login failed`, `invalid password`, …) are not in this
  function: they are the default `loginFailure` rules of the portal profile,
  so users see and can change them. The same goes for HTTP 401/403 and `-1` in
  the keepalive (default `sessionExpired` rules). Only checks that a rule
  cannot express stay built in.

  When adding support for other firmware, capture its login page and its
  "denied" response (`curl -k -d 'username=…&password=…' https://<fw>/weblogin.cgi`)
  and check them against these rules.

  | `error_num` | Meaning (from the portal's own `error.html`) |
  |---|---|
  | 0 | Authenticated successfully |
  | -1 | Wrong username or password |
  | -2 | Login attempt from a locked-out address |
  | -3 | Maximum number of simultaneous logins reached |
  | -4 | Login not allowed, contact the administrator |
  | -5 | Account expired |
  | -6 | Time period used up |
  | -7 / -8 / -9 | Total / upload / download quota used up |
  | -10 | Maximum number of logins reached |

- **Do not use the page's HTML text as an error message.** The portal's login
  page always contains a hidden `<span class="error">This is an error</span>`
  placeholder.

To try requests by hand:

```sh
curl -k -c jar -b jar -L "https://<firewall>/user/login.html" -o /dev/null -w '%{url_effective}\n'
curl -k -c jar -b jar -d 'username=…&password=…&mp_idx=0' "https://<firewall>/weblogin.cgi"
curl -k -c jar -b jar "https://<firewall>/access.cgi?callback=getTimes"
```

---

## 6. Certificate trust

Firewalls usually serve the portal with a self-signed certificate. ZWUAL uses
**trust on first use with pinning**: the user accepts one specific certificate
per host.

`CertificateTrustDelegate.urlSession(_:didReceive:completionHandler:)` decides
for every TLS connection:

1. `SecTrustEvaluateWithError` passes → **accept** (`.systemTrusted`).
2. Otherwise compute the SHA-256 fingerprint of the leaf certificate. If it
   equals the fingerprint stored for this host in `CertificateTrustStore` →
   **accept** (`.accepted`).
3. Otherwise **reject**, and record the certificate as `.untrusted(info)`.

The delegate stores the decision per host. After a failed login,
`CaptivePortalService` reads `rejectedCertificate` and publishes it as
`untrustedCertificate`. `StatusBarController` then opens Settings, and
`PreferencesView` shows the subject, the fingerprint and an *Accept certificate*
button.

The *Check certificate* button calls `CaptivePortalService.checkCertificate(urlString:)`.
It uses a **fresh ephemeral `URLSession`** with its own delegate, so a cached TLS
session cannot hide the real certificate. The session is invalidated
afterwards (`finishTasksAndInvalidate`); without that, the session keeps its
delegate alive forever.

**App Transport Security:** Info.plist sets only `NSAllowsArbitraryLoads`.
Do **not** add `NSAllowsLocalNetworking` or any other ATS exception key: when
one of those is present, macOS ignores `NSAllowsArbitraryLoads` and ATS blocks
self-signed certificates before the delegate runs (error `-1200` / `-9802`).

---

## 7. Persistence

| What | Where | Key |
|------|-------|-----|
| Login URL | `UserDefaults.standard` | `captivePortalURL` |
| Username | `UserDefaults.standard` | `captivePortalUsername` |
| Password | Keychain, generic password; service = bundle identifier | account `captivePortalPassword` (`KeychainKey.password`) |
| Accepted certificates | `UserDefaults.standard`, `[host: fingerprint]` | `acceptedCertificates` |
| Portal profile (URLs, bodies and rules) | `UserDefaults.standard`, JSON `Data`; absent = defaults | `portalProfile` |
| Portal tab shown | `UserDefaults.standard`, `Bool` | `showPortalSettings` |

The settings form **never loads the stored password**. It only asks
`KeychainHelper.hasPassword(forKey:)`, which checks that the item exists without
reading the secret. An empty password field on save means "keep the stored
password"; a non-empty field replaces it. Keep it that way: the password must
not be readable from the UI.

`KeychainHelper` keeps an in-memory cache after the first read. Without it,
macOS can show a Keychain prompt every time the password is read (for example
after every rebuild with a different signature).

The `UserDefaults` keys are in `enum DefaultsKey` (`PortalProfile.swift`) and
the Keychain account names in `enum KeychainKey` (`KeychainHelper.swift`); add
new ones there, never as a string literal at the call site. `PortalProfile` decodes field by field, so a JSON with missing
keys (older version, hand-written) keeps the defaults for those keys.

---

## 8. Concurrency and threading

- `CaptivePortalService` is **not** `@MainActor`. Its network code runs in `async`
  functions on background executors. **The `@Published` properties and the
  session state (`gwAddr`, `mpIdx`, `profile`, `loginTask`, `keepAliveTask`,
  `attempt`) are only read and written on the main thread.**
- `login()` and `logout()` must be called on the main thread
  (`dispatchPrecondition` checks it). `login()` sets `connecting` and starts the
  network work in `loginTask`.
- **Every login and logout increments `attempt`.** Background code changes state
  only through `ifCurrent(_:_:)` or `setState(_:error:ifCurrent:)`, which run
  on the main thread and do nothing when `attempt` has changed in the meantime.
  So a click while *connecting* (which logs out) cannot be undone by the login
  that finishes afterwards, and a late keepalive or logout answer cannot
  overwrite a newer session. `logout()` also cancels `loginTask`.
- The keepalive loop is a `Task` stored in `keepAliveTask`. `logout()` and a
  new `startKeepAlive` cancel it. It sleeps for 30 seconds between requests.
- `logout()` resets local state at once (so the icon changes immediately) and
  sends the logout request in a `Task.detached`, which it returns.
- `KeychainHelper`'s in-memory cache is used from the main thread and from the
  login task, so it is protected with an `NSLock`.
- **Quitting** goes through `AppDelegate.applicationShouldTerminate`. If there
  is an active session, it returns `.terminateLater`, waits for the logout task
  (request timeout 3 s), and then calls `reply(toApplicationShouldTerminate:)`.
  A `DispatchQueue.main.asyncAfter` fallback replies after 4 s anyway, so a
  hanging request can never block quitting. This covers the Quit menu item, ⌘Q,
  system logout and shutdown. Do not log out anywhere else on quit.
- `CertificateTrustDelegate` is called on `URLSession`'s background delegate
  queue. Its shared dictionary is protected with an `NSLock`.
- `StatusBarController` receives Combine events with `.receive(on: RunLoop.main)`.
- Windows are shown in the next run-loop cycle (`DispatchQueue.main.async` in
  `present(_:)`). This avoids a SwiftUI/AppKit layout-recursion warning.

The project uses Swift 5 language mode. Moving to Swift 6 strict concurrency
will mean making `CaptivePortalService` `@MainActor` (or an actor) and marking the
delegate `Sendable`. That is a good next step, but not needed today.

---

## 9. Localization

- The **development language is English**. Source strings in the code are
  English and are also the English translation.
- **Dutch** is in `Localizable.xcstrings` (UI) and `InfoPlist.xcstrings`
  (copyright line, bundle name).
- macOS picks the user's preferred language. If neither English nor Dutch
  matches, it falls back to the development language, English.

Rules for code:

| You write | Result |
|-----------|--------|
| `Text("Save")`, `Button("Cancel")`, `Label("Connected", …)` | Localized automatically (string literal → `LocalizedStringKey`) |
| `String(localized: "Login failed (HTTP \(code))")` | Localized; key becomes `Login failed (HTTP %lld)` |
| `Text(verbatim: "ZWUAL")`, `TextField(String("https://…"), …)` | **Not** localized: names, URLs, technical values |
| `Text(someStringVariable)` | Not localized; translate the value where it is made |

Use `String(localized:)` for every user-visible string outside SwiftUI views:
menu titles, window titles and error messages.

**Adding or changing a string:** write it in English in the code and build.
Xcode adds the new key to `Localizable.xcstrings` and marks it *New*. Open the
catalog, enter the Dutch translation, and check that no keys are *Stale* (no
longer used) or untranslated.

**Adding a language:** open `Localizable.xcstrings` and `InfoPlist.xcstrings`
in Xcode, click **+** and pick the language. Xcode adds it to the project's
known regions.

---

## 10. Design patterns used

| Pattern | Where | Why |
|---------|-------|-----|
| **Observable service / single source of truth** | `CaptivePortalService` (`ObservableObject` + `@Published`) | The SwiftUI views and the AppKit controller all read the same state. |
| **Observer (Combine)** | `StatusBarController.observeState()` | AppKit code reacts to state changes without the service knowing about the UI. |
| **State machine (enum)** | `ConnectionState` | One enum drives the icon color and the left-click action; impossible states cannot exist. |
| **Delegate** | `AppDelegate`, `CertificateTrustDelegate`, `NSWindowDelegate` on `StatusBarController` | Standard Cocoa hooks for app life cycle, TLS challenges and window closing. |
| **AppKit host + SwiftUI content** | `makePanel(title:rootView:)` → `NSPanel` + `NSHostingView` | AppKit gives full control over the menu bar item and panels; SwiftUI keeps the forms short. |
| **Dependency injection (light)** | Service passed to `StatusBarController(service:)` and to views via `.environmentObject` | No singletons for the service; one instance, made in `AppDelegate`. |
| **Namespace enum** | `KeychainHelper`, `CertificateTrustStore`, `DefaultsKey`, `KeychainKey` | A caseless `enum` with `static` members groups stateless helpers that must not be instantiated. |
| **Trust on first use + pinning** | `CertificateTrust.swift` | Safe use of self-signed certificates; see [section 6](#6-certificate-trust). |
| **Cache-aside** | `KeychainHelper.cache` | Avoids repeated Keychain prompts. |
| **Lazy window creation** | `preferencesWindow` / `aboutWindow` | Windows are made on first use and released on close (`windowWillClose`). |
| **Rules as data (configurable profile)** | `PortalProfile`, `ResponseRule`, `evaluateLogin` / `isSessionExpired` / `evaluateLogout` | Firmware differences are settings, not code: rules in a fixed order (failure, success, built-in detection), editable in *Settings → Portal*. See [section 5](#5-the-firewall-protocol). |
| **Pure functions, shared with the CLI** | `static` request builders and verdicts in `CaptivePortalService`, `PortalProfile` | No state, so `zwual-probe` compiles the same files and reaches the same verdicts as the app; also the natural unit-test targets. |
| **Tolerant reader** | `PortalProfile.init(from:)` | Decodes field by field: a profile JSON with missing keys (older version, hand-written) keeps the defaults. |
| **Session snapshot** | `profile`, `gwAddr`, `mpIdx` in `CaptivePortalService` | Read once at login; a change in Settings does not affect a running session. |
| **Generation counter** | `attempt`, `ifCurrent(_:_:)` | Stale results of an overtaken login, keepalive or logout are dropped; see [section 8](#8-concurrency-and-threading). |
| **Edit buffer (draft)** | `PortalDraft` in `PreferencesView` | The form edits rules as text, so typing a new line is not undone by converting on every keystroke. |

---

## 11. Coding style

There is no linter configuration. Follow the existing code:

- **Formatting:** 4-space indentation, opening brace on the same line, no
  trailing whitespace. Related assignments may be column-aligned
  (`let url  = …` / `let user = …`), as in the existing code.
- **Naming:** Swift API Design Guidelines. `UpperCamelCase` types,
  `lowerCamelCase` everything else, and argument labels that read as English
  (`acceptedFingerprint(forHost:)`, `checkCertificate(urlString:)`). No `get`
  prefix (`password(forKey:)`), and no one-letter names outside short closures
  and drawing math.
- **Access control:** make everything `private` unless another type needs it.
  State that others may read but only the owner may change is `private(set)`.
  Use `final` for classes that are not meant to be subclassed (all classes in
  the app are). Code that `zwual-probe` uses stays internal.
- **Structure:** group code inside a type with `// MARK: - Section` comments
  (*Login*, *Logout*, *Keepalive*, *Certificates*, …).
- **Errors:** errors are not thrown out of the service. Connection problems
  become `ConnectionState.failed` plus a localized, human-readable `lastError`
  (`friendlyError(_:url:)`); add a case there for new `NSURLError` codes rather
  than showing raw error text. A login the firewall rejects becomes
  `disconnected` plus `loginError` (see the state machine in
  [section 4](#4-architecture)).
- **Optionals:** use `guard let … else { return }` early. Avoid `!`, except for
  values that are guaranteed by constants (for example the `mailto:` URL in
  `AboutView`).
- **SwiftUI:** small computed sub-views (`connectionBadge`,
  `certificateSummary`) and helper functions (`untrustedCertificateBox(_:)`)
  instead of one long `body`. Fixed widths on the root view; the panel takes
  its size from the view (`fittingSize`).
- **Comments:** explain *why*, not *what*. Write them in English, since this is
  a public repository.
- **Strings:** all user-visible text must be localizable (see
  [section 9](#9-localization)).

---

## 12. Common changes, step by step

**Add a setting**
1. Add a `@State` field in `PreferencesView`, loaded from `UserDefaults`.
2. Add a `GridRow` to the `Grid` in `body`.
3. Store it in `save()`. A secret goes to `KeychainHelper`, never to
   `UserDefaults`.
4. Read it in `CaptivePortalService`. Add the key to the table in
   [section 7](#7-persistence).
5. Build and translate the new strings.

**Support a different firmware response**
- New `error_num` code → add a case to `message(forErrorNum:)`.
- Different error text without a code → add it to the default
  `loginFailure` rules in `PortalProfile`.
- Different expiry text or status → add it to the default `sessionExpired` rules;
  other expiry signals → `isSessionExpired(statusCode:body:finalURL:expectedPage:)`.
- Different endpoints → change the defaults in `PortalProfile`; keep the
  protocol table in [section 5](#5-the-firewall-protocol) up to date.
- For a single firewall, none of this needs code: users can set URLs and
  rules in *Settings → Portal*. Change the built-in detection only for
  behavior that many firmware versions share.

**Add a context-menu item**
Add an `NSMenuItem` in `StatusBarController.showContextMenu()`, with
`target = self` and an `@objc` action. Use `String(localized:)` for the title.
For a new window, follow `showAbout()`: an optional `NSWindow` property,
`makePanel(title:rootView:)`, `present(_:)`, and a check in `windowWillClose`.

**Change the app icon**
Replace `docs/AppIcon-1024.png` (1024 × 1024, transparent corners) and
regenerate the sizes:

```sh
D=ZWUAL/Assets.xcassets/AppIcon.appiconset
for pt in 16 32 128 256 512; do
  sips -z $pt $pt docs/AppIcon-1024.png --out $D/icon_${pt}x${pt}.png
  sips -z $((pt*2)) $((pt*2)) docs/AppIcon-1024.png --out $D/icon_${pt}x${pt}@2x.png
done
```

The menu bar icon is separate: it is drawn in
`StatusBarController.makeFirewallIcon()`.

---

## 13. Gotchas and known limitations

- **Changing the bundle identifier resets everything.** `UserDefaults` and
  the Keychain service are both tied to it. Users must enter their settings
  again.
- **Sandbox:** the app only has `com.apple.security.network.client`. Anything
  else (reading files, Apple Events, …) needs a new entitlement in
  `ZWUAL.entitlements`, and App Review will ask why.
- **ATS keys:** see [section 6](#6-certificate-trust). Do not add
  `NSAllowsLocalNetworking`.
- **No automated tests.** `CaptivePortalService.evaluateLoginResponse` (a pure
  `static` function, written to be testable), `extractGwAddr` and
  `CertificateTrustDelegate` are the best candidates for unit tests. A unit-test target would need to be added
  to the project first.
- **No logging.** For debugging, add `os.Logger` calls (subsystem = bundle
  identifier) and watch them in Console.app. Never log passwords or cookies.

---

## 14. Releasing

1. Set the version in the target's build settings:
   `MARKETING_VERSION` (vX.Y, shown to users; enter it without the `v`) and
   `CURRENT_PROJECT_VERSION`, the build number (YYYYMMDD##): the date of the
   build followed by a two-digit counter that starts at `01` for each day, for
   example the second build of a day ends in `02`. App Store Connect requires it
   to be numeric and higher than the last upload, which this format guarantees.
   Info.plist reads both through `$(…)` variables, and the About window shows
   them as *Version X.Y (YYYYMMDD##)*.
2. Check that `Localizable.xcstrings` has no untranslated or stale keys.
3. *Product → Archive* in Xcode, then *Distribute App → App Store Connect*.
4. In the App Review notes, explain:
   - why `NSAllowsArbitraryLoads` is needed: firewalls on local networks use
     HTTP or self-signed HTTPS, and certificates are checked by the app itself
     (pinning after explicit user approval);
   - how to test: a ZyWALL/USG with web authentication is needed. Offer a
     test account or a screen recording.
5. Do not use the Zyxel name or logo in the App Store listing, other than to
   say which firewalls the app works with. See the disclaimer in the README.
