#!/usr/bin/env python3
"""Before the app goes to the App Store: the things Apple turns an app away for that a file can show.

It reads the project (no network, no build) and says, in plain words, what is fine, what must be fixed before submitting
(STOP) and what only needs a look (note). It can't see the App Store Connect forms or the live website; docs/APP_STORE.md
covers those.

    python3 Tools/preflight/store_check.py          # the project
    python3 Tools/preflight/store_check.py --live   # also read offhours.tech (needs the internet)

Exit status is 1 if anything says STOP.
"""
import plistlib
import re
import struct
import subprocess
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "App" / "NOCTIS"

results = []  # (kind, text)


def ok(text):
    results.append(("ok", text))


def stop(text):
    results.append(("STOP", text))


def note(text):
    results.append(("note", text))


def read(path):
    try:
        return path.read_text(encoding="utf-8")
    except OSError:
        return ""


def swift_files():
    return sorted(APP.rglob("*.swift"))


# 1. Sign in with Apple (guideline 4.8) ---------------------------------------------------------------------------------
features = read(ROOT / "Config" / "Features.xcconfig")
siwa = re.search(r"^\s*SIGN_IN_WITH_APPLE\s*=\s*(\w+)", features, re.M)
offers_google = "signInWithGoogle" in "".join(read(p) for p in swift_files())
if offers_google and (not siwa or siwa.group(1) != "YES"):
    stop("Sign in with Apple is off, and the app offers Google sign-in. Apple's guideline 4.8 turns that app away. "
         "Join the Apple Developer Program, then set SIGN_IN_WITH_APPLE = YES in Config/Features.xcconfig (README, step 'Sign in with Apple').")
elif offers_google:
    ok("Sign in with Apple is on next to Google sign-in (guideline 4.8).")
    if not (ROOT / "Config" / "NOCTIS-AppleSignIn.entitlements").exists():
        stop("Sign in with Apple is on, but Config/NOCTIS-AppleSignIn.entitlements is missing.")

# 2. The Firebase file ----------------------------------------------------------------------------------------------------
plist_path = APP / "GoogleService-Info.plist"
if not plist_path.exists():
    stop("App/NOCTIS/GoogleService-Info.plist is missing, so the build says sign-in isn't set up and a reviewer can't sign in "
         "(guideline 2.1). README, 'Firebase', has the click-by-click steps.")
else:
    try:
        info = plistlib.loads(plist_path.read_bytes())
        if info.get("BUNDLE_ID") != "tech.offhours.noctis":
            stop(f"GoogleService-Info.plist is for the app '{info.get('BUNDLE_ID')}', not tech.offhours.noctis.")
        elif not info.get("REVERSED_CLIENT_ID"):
            stop("GoogleService-Info.plist has no REVERSED_CLIENT_ID: turn on Google as a sign-in method in Firebase and download the file again.")
        else:
            ok("GoogleService-Info.plist is there and is for tech.offhours.noctis.")
    except Exception as error:  # a damaged file
        stop(f"GoogleService-Info.plist can't be read ({error}).")

# 3. The app icon: no transparency -----------------------------------------------------------------------------------------
icons = sorted((APP / "Resources" / "Assets.xcassets" / "AppIcon.appiconset").glob("*.png"))
if not icons:
    stop("There is no app icon.")
for icon in icons:
    data = icon.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        stop(f"{icon.name} isn't a PNG.")
        continue
    width, height, depth, colour = struct.unpack(">IIBB", data[16:26])
    has_alpha = colour in (4, 6) or b"tRNS" in data[:4096]
    if (width, height) != (1024, 1024):
        stop(f"{icon.name} is {width}x{height}; the App Store icon is 1024x1024.")
    elif has_alpha:
        stop(f"{icon.name} has a transparent channel. The App Store turns that icon away; save it without transparency.")
    else:
        ok(f"{icon.name}: 1024x1024, no transparency.")

# 4. Privacy manifest -----------------------------------------------------------------------------------------------------
import subprocess
for name in ("noctis-body.bin", "alps.bin"):
    model = APP / "Resources" / "Model" / name
    kept = subprocess.run(["git", "ls-files", "--error-unmatch", str(model)], cwd=APP, capture_output=True).returncode == 0
    if model.exists() and kept:
        ok(f"{name} is in the app.")
    else:
        stop(f"{name} is missing or not in git, so the app would show no " + ("NOCTIS." if name.startswith("noctis") else "mountains."))

manifest = APP / "Resources" / "PrivacyInfo.xcprivacy"
try:
    data = plistlib.loads(manifest.read_bytes())
    if data.get("NSPrivacyTracking"):
        stop("PrivacyInfo.xcprivacy says the app tracks. It doesn't; fix the file (and the App Privacy answers).")
    else:
        kinds = [d["NSPrivacyCollectedDataType"].replace("NSPrivacyCollectedDataType", "") for d in data.get("NSPrivacyCollectedDataTypes", [])]
        ok("PrivacyInfo.xcprivacy: no tracking; data types declared: " + ", ".join(kinds) + ".")
        note("The App Privacy answers in App Store Connect must say the same as PrivacyInfo.xcprivacy (docs/APP_STORE.md lists them).")
except Exception as error:
    stop(f"PrivacyInfo.xcprivacy is missing or can't be read ({error}).")

# 5. The app's Info.plist (from project.yml) ------------------------------------------------------------------------------
spec = read(ROOT / "project.yml")
if re.search(r"ITSAppUsesNonExemptEncryption:\s*false", spec):
    ok("Export compliance: ITSAppUsesNonExemptEncryption is false, so App Store Connect doesn't ask on every upload.")
else:
    stop("ITSAppUsesNonExemptEncryption isn't set to false in project.yml.")
asks = sorted(set(re.findall(r"(NS\w+UsageDescription)", spec)))
# Read-only permissions the owner may opt into: Apple Calendar and optional Apple Health comparison. No microphone or background audio.
known = {"NSCalendarsFullAccessUsageDescription", "NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription"}  # Apple demands the Update string next to the HealthKit entitlement, even for a read-only app (ITMS-90683)
unknown = [a for a in asks if a not in known]
if unknown or "UIBackgroundModes:" in spec:
    stop("Review new permissions or background modes (" + ", ".join(unknown or ["UIBackgroundModes"]) + "). Sleep uses the bedside device only.")
else:
    ok("No phone microphone permission or background audio mode.")
    if "NSCalendarsFullAccessUsageDescription" in asks:
        note("The app asks for calendar access (Apple Calendar, read only). The App Privacy answers and the notice must say so (docs/APP_STORE.md).")
    if "NSHealthShareUsageDescription" in asks:
        note("The app optionally asks for Health sleep read access (`HKCategoryType(.sleepAnalysis)`, read only, kept on phone). docs/APP_STORE.md documents this.")
if re.search(r"NSAllowsArbitraryLoads|NSAppTransportSecurity", spec):
    stop("project.yml loosens App Transport Security. Everything the app talks to is https; remove it.")
else:
    ok("Everything goes over https (no App Transport Security exceptions).")
for line in spec.splitlines():
    if re.match(r"\s*(MARKETING_VERSION|CURRENT_PROJECT_VERSION):", line):
        note("Version setting: " + line.strip())

# 6. What Apple wants to find in the app ----------------------------------------------------------------------------------
sources = {p: read(p) for p in swift_files()}
everything = "\n".join(sources.values())
if "Delete account and data" in everything and "deleteEverything" in everything:
    ok("The app can delete the account and its data from inside the app (guideline 5.1.1(v)).")
else:
    stop("There is no way to delete the account inside the app (guideline 5.1.1(v)).")
if "Agree and continue" in everything and "sharingAllowed" in everything:
    ok("The app asks the owner to agree before anything is sent to NOCTIS's services, and can take that back (guideline 5.1.2(i)).")
else:
    stop("The agreement before sharing is missing (guideline 5.1.2(i)).")
if "Look around with sample data" in everything:
    ok("A reviewer without a NOCTIS can look around with sample data (guideline 2.1).")
else:
    stop("There is no preview for a reviewer without the device (guideline 2.1).")
if re.search(r"offhours\.tech/privacy", everything):
    ok("The privacy notice is linked from inside the app.")
    note("Check by hand: https://offhours.tech/privacy must be the notice in docs/PRIVACY_POLICY.md, not just the website's.")
else:
    stop("The app doesn't link a privacy notice.")

# 7. Nothing half-finished or debug-only leaks into a release --------------------------------------------------------------
for path, text in sources.items():
    rel = path.relative_to(ROOT)
    if re.search(r"\b(TODO|FIXME|XXX)\b", text):
        stop(f"{rel} has a TODO or FIXME.")
    if "/Demo/" in str(path) and not text.lstrip().startswith("#if DEBUG"):
        stop(f"{rel} is demo code and isn't wrapped in #if DEBUG, so it would ship.")
lab = next((text for path, text in sources.items() if path.name == "TestLab.swift"), "")
if "struct TestLabView" in lab and "#if DEBUG" not in lab.split("struct TestLabView")[0]:
    stop("The testing page (TestLab.swift) isn't wrapped in #if DEBUG, so it would ship (guideline 2.3.1).")
if not any(kind == "STOP" and "TODO" in text for kind, text in results):
    ok("No TODO or FIXME left in the app, and the debug demo is compiled out of release builds.")

# 8. The words ------------------------------------------------------------------------------------------------------------
lint = subprocess.run([sys.executable, str(ROOT / "Tools" / "lint" / "copy_lint.py")], capture_output=True, text=True)
if lint.returncode == 0:
    ok("Copy check passed (no exclamation marks, emoji or stray 'AI').")
else:
    stop("Copy check found problems:\n" + lint.stdout.strip())

# The review notes: nothing left to fill in, short enough for App Store Connect, and every label they quote is one the app shows.
listing = read(ROOT / "docs" / "APP_STORE_LISTING.md")
box = re.search(r"## Notes for App Review\n.*?```\n(.*?)```", listing, re.S)
if not box:
    stop("docs/APP_STORE_LISTING.md has no notes for App Review to paste.")
else:
    review = box.group(1).strip()
    shown = everything.replace("’", "'")
    unknown_labels = [label for label in re.findall(r'"([^"]+)"', review) if f'"{label}"' not in shown]
    if re.search(r"\[[A-Z ]{4,}\]|https?://example", review):
        stop("The notes for App Review still have something to fill in inside the text to paste (guideline 2.1).")
    if len(review) > 4000:
        stop(f"The notes for App Review are {len(review)} characters; App Store Connect takes 4,000.")
    if unknown_labels:
        stop("The notes for App Review name labels the app doesn't show: " + ", ".join(unknown_labels) + ".")
    if not any(kind == "STOP" and "notes for App Review" in text for kind, text in results):
        ok("The notes for App Review are ready to paste, and every label in them is in the app.")

# 9. Things the files can't show -------------------------------------------------------------------------------------------
disclosure = read(APP / "Screens" / "ConsentSheet.swift")
services = re.findall(r'static let (?:assistantService|googleService) = "([^"]+)"', disclosure)
note("The agreement sheet names these services: " + ", ".join(services) + ". They must be the ones NOCTIS really uses.")
note("Weather uses Open-Meteo's free service, which is for non-commercial use only. Selling the app or the device needs their paid plan "
     "(or another forecast source) before launch.")
note("In App Store Connect: privacy policy URL, support URL, age rating, App Privacy answers, review notes with the preview steps "
     "and a short video of the device (docs/APP_STORE.md).")


# 10. The live website (only with --live) ----------------------------------------------------------------------------------
def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "noctis-store-check"})
    with urllib.request.urlopen(request, timeout=20) as response:
        return response.status, response.read().decode("utf-8", "replace")


def words(html):
    html = re.sub(r"(?is)<(script|style).*?</\1>", " ", html)
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", html)).lower()


if "--live" in sys.argv:
    try:
        status, html = fetch("https://offhours.tech/privacy")
        page = words(html)
        if status != 200:
            stop(f"https://offhours.tech/privacy answers {status}. App Store Connect needs a working privacy policy URL (guideline 5.1.1(i)).")
        else:
            missing = [name for name, needle in (("the app", "noctis app"), ("Apple Calendar", "apple calendar"),
                                                 ("account deletion", "delete your account"), ("Google sign-in", "google")) if needle not in page]
            if missing:
                stop("https://offhours.tech/privacy doesn't cover the app yet (no mention of: " + ", ".join(missing) + "). "
                     "Guideline 5.1.1(i): the notice must say what the app collects, who gets it, how long, and how to delete it. "
                     "Publish docs/PRIVACY_POLICY.md there.")
            else:
                ok("https://offhours.tech/privacy covers the app.")
            if re.search(r"snore clip|short recordings|saved to your app", page):
                stop("https://offhours.tech/privacy says short recordings (snore clips) are saved to the app. The app and its notice say NOCTIS "
                     "never records audio for sleep tracking (numbers only). One of them is wrong; Apple reads both (guideline 2.3.1, 5.1.1).")
            if "[confirm" in page:
                stop("https://offhours.tech/privacy still has a [CONFIRM] mark in it.")
    except Exception as error:
        stop(f"Couldn't read https://offhours.tech/privacy ({error}).")
    try:
        status, html = fetch("https://offhours.tech/")
        page = words(html)
        ok("https://offhours.tech answers (support URL).") if status == 200 else stop(f"https://offhours.tech answers {status}.")
        if "hello@offhours.tech" not in page:
            note("The home page doesn't show hello@offhours.tech; the support URL should give an easy way to reach you (guideline 1.5).")
        if re.search(r"processed (entirely )?on[- ]the[- ]device|stays on (the|your) device", page):
            stop("The home page says sound or conversations are processed on the device. NOCTIS's assistant runs on an online voice service "
                 "(see the privacy notice). A false claim is grounds for removal (guideline 2.3.1).")
    except Exception as error:
        stop(f"Couldn't read https://offhours.tech ({error}).")

# Output ------------------------------------------------------------------------------------------------------------------
width = {"ok": "  ok  ", "STOP": " STOP ", "note": " note "}
for kind, text in results:
    print(f"[{width[kind]}] {text}")
stops = sum(1 for kind, _ in results if kind == "STOP")
print()
if stops:
    print(f"{stops} thing(s) to fix before the App Store will take this app.")
    sys.exit(1)
print("Nothing here stops the app going to the App Store. Read the notes, then docs/APP_STORE.md.")
