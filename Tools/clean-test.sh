#!/bin/sh
# Removes everything ZWUAL stores, so the app starts as a fresh install:
# - the password in the login keychain
# - the settings in UserDefaults (login URL, username, portal profile,
#   accepted certificates, Portal-tab visibility)
# - the session cookies
#
# Reading the app's sandbox container needs Full Disk Access for the
# terminal (System Settings → Privacy & Security).
set -u

BUNDLE_ID="nl.itmon.zwual"
CONTAINER="$HOME/Library/Containers/$BUNDLE_ID/Data"
PREFS="$CONTAINER/Library/Preferences/$BUNDLE_ID"

# 1. Quit the app, so it cannot write its settings back
if pgrep -x ZWUAL >/dev/null; then
    echo "Quitting ZWUAL…"
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" 2>/dev/null || pkill -x ZWUAL
    sleep 2
    pkill -x ZWUAL 2>/dev/null
fi

# 2. Keychain: remove every item of the app (repeat until none is left)
count=0
while security delete-generic-password -s "$BUNDLE_ID" >/dev/null 2>&1; do
    count=$((count + 1))
done
echo "Keychain: $count item(s) removed"

# 3. UserDefaults: in the sandbox container, plus the plain domain in case an
#    unsandboxed build ever ran
defaults delete "$PREFS" >/dev/null 2>&1 && echo "Settings (container) removed"
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 && echo "Settings (unsandboxed) removed"
rm -f "$PREFS.plist" "$HOME/Library/Preferences/$BUNDLE_ID.plist" 2>/dev/null

# 4. Cookies of the last session
rm -rf "$CONTAINER/Library/Cookies" "$CONTAINER/Library/HTTPStorages" 2>/dev/null

# 5. Flush the preferences cache, otherwise the app may still see the old values
killall cfprefsd 2>/dev/null

# Check
if [ -d "$CONTAINER" ] && ! ls "$CONTAINER" >/dev/null 2>&1; then
    echo "WARNING: no access to $CONTAINER."
    echo "Give the terminal Full Disk Access, or delete ~/Library/Containers/$BUNDLE_ID in Finder."
    exit 1
fi
if defaults read "$PREFS" captivePortalURL >/dev/null 2>&1; then
    echo "WARNING: the login URL is still stored."
    exit 1
fi
echo "ZWUAL is clean."
