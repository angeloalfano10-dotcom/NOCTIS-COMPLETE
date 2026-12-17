#!/bin/bash
# Run by Xcode after the app is built. When a GoogleService-Info.plist is in App/NOCTIS, this registers the address Google
# sends the owner back to after they sign in (the "reversed client id"), which Google's sign-in needs and Xcode cannot
# read from that file by itself. With no file there is nothing to do, and the app says sign-in isn't set up.
# The app's own address for the widgets (noctis://) is already in the Info.plist: Google's is added next to it.
set -e
SERVICE="${SRCROOT}/App/NOCTIS/GoogleService-Info.plist"
PLIST="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
[ -f "$SERVICE" ] || exit 0
REVERSED=$(/usr/libexec/PlistBuddy -c "Print :REVERSED_CLIENT_ID" "$SERVICE" 2>/dev/null || true)
[ -n "$REVERSED" ] || exit 0
if /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes" "$PLIST" 2>/dev/null | grep -q "$REVERSED"; then exit 0; fi
/usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes" "$PLIST" >/dev/null 2>&1 || /usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes array" "$PLIST"
N=0
while /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:$N" "$PLIST" >/dev/null 2>&1; do N=$((N + 1)); done
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$N dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$N:CFBundleURLSchemes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$N:CFBundleURLSchemes:0 string $REVERSED" "$PLIST"
