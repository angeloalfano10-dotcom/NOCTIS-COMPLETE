#!/bin/bash
# Run by Xcode after the app is built. When a GoogleService-Info.plist is in App/NOCTIS, this registers the address Google
# sends the owner back to after they sign in (the "reversed client id"), which Google's sign-in needs and Xcode cannot
# read from that file by itself. With no file there is nothing to do, and the app says sign-in isn't set up.
set -e
SERVICE="${SRCROOT}/App/NOCTIS/GoogleService-Info.plist"
PLIST="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
[ -f "$SERVICE" ] || exit 0
REVERSED=$(/usr/libexec/PlistBuddy -c "Print :REVERSED_CLIENT_ID" "$SERVICE" 2>/dev/null || true)
[ -n "$REVERSED" ] || exit 0
/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0 dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string $REVERSED" "$PLIST"
