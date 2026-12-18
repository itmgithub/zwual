# ZWUAL — Zero Web User Agent Login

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

These fields are on the **Account** tab. Your settings are stored only on
your Mac.

#### Portal tab (advanced)

This tab is for administrators and is hidden by default; the
[developer guide](DEVELOPER.md) explains how to show it. Leave it alone unless
ZWUAL does not work with your firewall, or your IT administrator gives you
different settings. It has two parts:

- **URLs and form fields**: the addresses ZWUAL uses to log in, to keep the
  session alive and to log out, and the names of the username and password
  fields of the firewall's login form.
- **Recognition rules**: how ZWUAL can tell whether logging in, keeping the
  session alive or logging out worked. Each step has a *Succeeded when* and a
  *Failed when* box, with one rule per line:

  | Rule               | Matches when |
  |--------------------|--------------|
  | `Login denied`     | the firewall's page contains this text |
  | `status:401`       | the firewall answers with this error code (`4xx` = any code from 400 to 499) |
  | `url:redirect.cgi` | the firewall sends you to an address that contains this text |

  Upper and lower case do not matter. If a *Failed when* rule matches, the step
  failed, whatever else matches. If you filled in *Succeeded when* rules and
  none matches, the step failed too.

  The boxes already contain ZWUAL's standard rules. **Restore defaults** brings
  them back if you changed them.

**Copy profile** and **Paste profile** copy all Portal settings to and from the
clipboard, so you can pass them to a colleague or get them from your
administrator. Administrators can find the right settings for a firewall with
the `zwual-probe` tool, described in the [developer guide](DEVELOPER.md).

## How it works

ZWUAL does what you would otherwise do in the firewall's login page in your
browser:

1. **Log in.** It opens the login page you configured and sends your username
   and password. If the firewall refuses (for example a wrong password or a
   locked account), ZWUAL shows the reason in Settings.
2. **Stay logged in.** Every 30 seconds it checks the session with the
   firewall, which also keeps it from timing out. If the session has ended,
   the icon goes back to "not connected". Short network problems are ignored.
3. **Log out.** When you click the icon again or quit ZWUAL, it logs you out
   at the firewall.

### Security notes (VERY IMPORTANT)

- Firewalls usually use a **self-signed certificate** for their login page.
  ZWUAL always accepts certificates that macOS trusts. Any other certificate
  (self-signed, expired, wrong host name) is refused until you accept it in
  **Settings → Certificate**: click *Check certificate*, compare the shown
  SHA-256 fingerprint with the one on your firewall, and click *Accept
  certificate*. ZWUAL remembers that exact certificate for that firewall. If
  the firewall later shows a different certificate, the login fails and
  Settings opens so you can check it. *Forget* removes an accepted
  certificate.
- ZWUAL can also connect to firewalls that use plain HTTP or a self-signed
  certificate. It checks certificates itself, as described above.
- ZWUAL runs in the macOS App Sandbox: it can only make outgoing network
  connections and has no access to your files.

## Languages

ZWUAL is available in **English** and **Dutch** and follows the language of
macOS. For other languages it shows English.

## For developers

How to build the app, how the code is organized, and how to change it is
described in [DEVELOPER.md](DEVELOPER.md).

## License

BSD 3-Clause. See [LICENSE.txt](LICENSE.txt).