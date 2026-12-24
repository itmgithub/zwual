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
  author, contact and license) and **Quit ZWUAL** (⌘Q).
  Quitting logs you out first.

### Settings

| Field          | Description |
|----------------|-------------|
| Login URL      | The portal login page of your firewall, e.g. `https://192.168.1.1/user/login.html`. |
| Username       | Your portal user name. |
| Password       | Your portal password. Stored in the macOS **Keychain**, never in plain text. Once saved it is never shown again: leave the field empty to keep it, or type a new one to replace it. |
| Certificate    | Check the firewall's HTTPS certificate and, if it is self-signed, accept it. See *Security notes*. |

These fields are on the **Account** tab. Your settings are stored on your Mac
and stay there when you move the app to the Trash; see
*Removing ZWUAL and its data*.

#### General tab

| Setting  | Description |
|----------|-------------|
| Language | *System default*, English or Dutch. Quit and reopen ZWUAL to see the change. |
| Theme    | *System*, *Light* or *Dark*. The menu bar icon always follows the menu bar. |

These take effect without **Save**.

#### Portal tab (advanced)

This tab is for administrators and is hidden by default; hold the pointer over
the shield at the top of Settings to see how to show it. Leave it alone unless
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
administrator.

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
  certificate at once, and logs you out if you are connected to that firewall.
- If your login URL uses HTTPS, but the login page wants your password sent to a
  plain HTTP address, ZWUAL refuses and tells you so. If your administrator is
  sure that this is right, they can enter the full `http://` address in the
  Portal tab.
- ZWUAL can also connect to firewalls that use plain HTTP. Your username and
  password are then sent over the network **unencrypted**, so use HTTPS if your
  firewall supports it.
- ZWUAL runs in the macOS App Sandbox: it can only make outgoing network
  connections and has no access to your files.

## Removing ZWUAL and its data

Moving ZWUAL to the Trash does **not** delete your password and settings. To
remove everything:

1. Right-click the menu bar icon and choose **Quit ZWUAL**. This also logs you
   out.
2. Move ZWUAL to the Trash.
3. Open **Keychain Access** (search for it with Spotlight), select the *login*
   keychain, search for `nl.notmi.zwual` and delete the item found. This is your
   password.
4. In the Finder, choose **Go → Go to Folder…**, enter `~/Library/Containers/`
   and move the folder `nl.notmi.zwual` (the Finder may show it as *ZWUAL*) to
   the Trash. It holds your settings, cache and cookies.
5. Empty the Trash.

If you want to reinstall ZWUAL with a clean start, restart your Mac first,
because macOS can keep the old settings in memory.

See the [privacy policy](zwual-privacy-policy.md) for what ZWUAL stores and
which connections it makes.

## Languages

ZWUAL is available in **English** and **Dutch**. It follows the language of
macOS, unless you choose one in **Settings → General**. For other languages it
shows English.

## License

BSD 3-Clause. See [LICENSE.txt](LICENSE.txt).