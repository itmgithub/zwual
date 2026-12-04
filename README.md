# ZWUAL — ZyWall User Agent Login

> **Disclaimer:** ZWUAL is an independent project and is in no way affiliated
> with, connected to, endorsed by or supported by Zyxel.

ZWUAL is a small macOS menu bar app that logs you in to the web
authentication (captive portal) of a ZyWALL / USG firewall with one click,
keeps the session alive in the background, and logs you out again when you
are done or quit the app.

No browser tab to keep open and no session that silently times out.

---

## Using the app

ZWUAL lives only in the menu bar (no Dock icon). The icon is a circle with a
diode symbol, and its color shows the connection state:

| Icon color          | State                                          |
|---------------------|------------------------------------------------|
| White / black       | Not connected. After a rejected login (for example a wrong password) Settings opens and shows the reason. |
| Orange              | Connecting…                                    |
| Red                 | Connected: the firewall lets your traffic through |
| Gray                | The firewall could not be reached (network, timeout or certificate problem; the reason is shown in Settings) |

- **Left click:** log in when not connected, log out when connected.
  On first use (nothing configured yet) it opens Settings.
- **Right click:** menu with **Settings…** (⌘,), **About ZWUAL** (version,
  developer, contact and license) and **Quit ZWUAL** (⌘Q).
  Quitting logs you out first.

### Settings

| Field          | Description |
|----------------|-------------|
| Login URL      | The portal login page of your firewall, e.g. `https://192.168.1.1/user/login.html`. |
| Username       | Your portal user name. |
| Password       | Your portal password. Stored in the macOS **Keychain**, never in plain text. Once saved it is never shown again: leave the field empty to keep it, or type a new one to replace it. |
| Certificate    | Check the firewall's HTTPS certificate and, if it is self-signed, accept it. See *Security notes*. |

The login URL and username are stored in the app's user defaults.

## How it works

ZWUAL talks to the firewall the same way the portal's own web page does:

1. **Find the gateway.** It requests the configured login URL and follows
   redirects. The firewall's redirect contains `gw_addr` (gateway address) and
   `mp_idx` (portal profile index). If they are missing, it uses the scheme,
   host and port of the login URL.
2. **Log in.** It sends a form `POST` to `{gw_addr}/weblogin.cgi` with
   `username`, `password` and `mp_idx`. If the firewall rejects the login, it
   redirects back to its login page with an `error_num` code (for example `-1`
   for a wrong password). ZWUAL translates that code into a readable message.
3. **Keep alive.** Every 30 seconds it calls
   `{gw_addr}/access.cgi?callback=getTimes`. If the firewall reports the
   session as expired (`-1`, HTTP 401/403), the icon goes back to "not connected".
   Short network failures are ignored and retried.
4. **Log out.** It sends `POST {gw_addr}/setuser.cgi?external` with
   `perform=logout`, then clears the session cookies.

### Security notes (VERY IMPORTANT)

- Firewalls usually serve the portal with a **self-signed certificate**.
  ZWUAL always accepts certificates that macOS trusts. An invalid certificate
  (self-signed, expired, wrong host name) is refused until you accept it in
  **Settings → Certificate**: click *Check certificate*, compare the shown
  SHA-256 fingerprint with the one on your firewall, and click *Accept
  certificate*. ZWUAL remembers that exact certificate per host. If the
  firewall later presents a different invalid certificate, the login fails again
  and Settings opens so you can review it. *Forget* removes an accepted
  certificate.
- App Transport Security is relaxed (`NSAllowsArbitraryLoads`) so that HTTP and
  self-signed HTTPS portals can be reached at all. The certificate check above
  is done by the app itself.
- The app runs in the macOS App Sandbox with only the outgoing network
  (`network.client`) entitlement.

## Languages

The UI is available in **English** and **Dutch**. ZWUAL follows the macOS
system language. If your system language is not supported, it shows English.
Translations live in `ZWUAL/Localizable.xcstrings` (Xcode String Catalog); to
add a language, open the catalog in Xcode and add it there.

## For developers

How to build the app, how the code is organized, and how to change it is
described in [DEVELOPER.md](DEVELOPER.md).

## License

BSD 3-Clause. See [LICENSE](LICENSE).