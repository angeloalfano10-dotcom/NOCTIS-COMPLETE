"""Only for the quick pictures on a build machine: takes Google's sign-in code, the widgets and the tests out of the checkout, so the
app builds in a few minutes. The demo the pictures use never signs in. Never run this on a copy you want to keep."""
import os, re

if os.environ.get("GITHUB_ACTIONS") != "true":
    raise SystemExit("This changes the source files: it only runs on GitHub's build machines.")

def cut(text, start, end):
    a = text.index(start)
    return text[:a] + text[text.index(end, a):]

p = "project.yml"
s = open(p, encoding="utf-8").read()
s = cut(s, "  Firebase:\n    url", "targets:\n")
s = cut(s, "      - package: Firebase\n", "    configFiles:\n")
s = cut(s, "    postBuildScripts:\n", "  NoctisWidgets:\n")
s = cut(s, "  NoctisWidgets:\n", "schemes:\n")
s = s.replace("        NOCTISTests: [test]\n        NOCTISUITests: [test]\n", "").replace(
    "      targets:\n        - NOCTISTests\n        - NOCTISUITests\n", "")
open(p, "w", encoding="utf-8").write(s)

p = "App/NOCTIS/NoctisApp.swift"
s = open(p, encoding="utf-8").read()
s = s.replace("import GoogleSignIn\n", "")
s = re.sub(r"FirebaseAccountService\(appleEnabled: appleEnabled\)", "SampleAccount(person: nil)", s)
s = s.replace("GIDSignIn.sharedInstance.handle(url)", "_ = url")
open(p, "w", encoding="utf-8").write(s)
os.remove("App/NOCTIS/Services/FirebaseAccountService.swift")
