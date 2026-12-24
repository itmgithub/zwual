# Privacy Policy for ZWUAL

_Last updated: December 24, 2026_

ZWUAL ("the App", "we") is a menu bar application that logs you in to the web authentication portal (captive portal) of your (ZyWALL / USG) firewall.

**The short version: ZWUAL does not collect, store on our servers, or share any of your data. We don't even have servers.**

## Data we do not collect

- We do not collect personal information, usage data, analytics, or crash reports. Apple may share crash reports and usage statistics with us if you allow this in macOS, or if you test the App through TestFlight. The App itself plays no part in that; Apple's privacy policy applies.
- We do not use tracking cookies, trackers, advertising identifiers, or third-party SDKs. The App only accepts the session cookies of your firewall, which it needs to keep you logged in, and clears them when logging out.
- We do not transmit any data to us. The App only communicates as described under "Network traffic" below.

## Data stored on your device

To let you log in with one click, the App stores the following information **locally on your Mac**:

- In the macOS Keychain: your portal password. It is not synchronized through iCloud Keychain;
- In the App's preferences: the login URL of your firewall, your portal username, the portal settings (addresses, form fields and recognition rules), whether the Portal tab is shown, the language and theme you chose, and the host name and fingerprint of each certificate you accepted;
- In the App's cache: macOS may temporarily keep pages and addresses received from your firewall.

The App does not send this data anywhere, except for the login credentials and session requests described under "Network traffic". Backups of your Mac, such as Time Machine, may contain it. If you use *Copy profile*, the portal settings are placed on the clipboard, without your username and password unless you typed those into the portal settings yourself.

## Removing your data

**Moving the App to the Trash does not delete this data.** To delete it yourself:

1. Quit ZWUAL (right-click its menu bar icon and choose *Quit ZWUAL*). This also logs you out.
2. Move ZWUAL to the Trash.
3. Open *Keychain Access* (search for it with Spotlight), select the *login* keychain, search for `nl.notmi.zwual` and delete the item found. This removes your password.
4. In the Finder, choose *Go > Go to Folder…*, enter `~/Library/Containers/`, and move the folder `nl.notmi.zwual` (the Finder may show it as *ZWUAL*) to the Trash. This removes the preferences, cache and cookies.
5. Empty the Trash.

Copies in backups remain until you delete those backups.

## Network traffic

When you use the App, it connects to:

- The firewall login URL you have configured, and any address that page redirects to;
- The firewall address given by that login page, or the addresses you entered in the portal settings, to log you in, keep your session alive and log you out. Your username and password are sent to this address. It is normally your own firewall, but it can be a different host name than the login URL; and
- Services that macOS itself may contact, such as Apple's services, or a certificate authority to check a certificate.

If your firewall uses `http://` instead of `https://`, your username and password are sent over the network unencrypted.

We have no ability to view, intercept, or store this traffic.

## Children

The App is not directed at children and collects no data from anyone, including children under 13.

## Changes to this policy

If we ever change this policy, we will update this page and the "Last updated" date. The App will always remain a no-data-collection product unless you are explicitly informed otherwise before an update.

## Contact

Questions? Contact: **zwual -a-t- notmi -d-o-t- nl**

---

### License

To the extent possible under law, the author has waived all copyright and
related rights to this document (zwual-privacy-policy.md) via CC0 1.0 Universal:
https://creativecommons.org/publicdomain/zero/1.0/. This dedication does not
apply to the software described in this document, which is licensed
separately under [see LICENSE.txt].
