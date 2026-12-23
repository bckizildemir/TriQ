#!/usr/bin/env python3
"""Check TriQ's Firebase target wiring offline. Never contact Firebase."""
import json
import plistlib
import re
import sys
from pathlib import Path

PROD = "ttbp-9d652"
STAGING = "triq-staging-20261217"
PROD_APP = "app.berke.can.kizildemir.ttb"
STAGING_APP = f"{PROD_APP}.staging"


class WiringError(ValueError):
    pass


def check(root):
    aliases = json.loads((root / ".firebaserc").read_text())["projects"]
    if aliases != {"prod": PROD, "staging": STAGING}:
        raise WiringError("Firebase must have only pinned prod and staging aliases, without a default")
    project = (root / "TTB.xcodeproj/project.pbxproj").read_text()
    for name, app, environment, entitlement in (
        ("Debug", STAGING_APP, "Production", "TTB-Staging.entitlements"),
        ("Release", PROD_APP, "Staging", "TTB.entitlements"),
    ):
        pattern = rf'/\* {name} \*/ = \{{\s+isa = XCBuildConfiguration;[^{{}}]*?buildSettings = \{{(.*?)\}};'
        matches = [b for b in re.findall(pattern, project, re.S) if "INFOPLIST_FILE = TTB/Info.plist;" in b]
        if len(matches) != 1 or not all(
            item in matches[0] for item in (
                f"PRODUCT_BUNDLE_IDENTIFIER = {app};",
                f'EXCLUDED_SOURCE_FILE_NAMES = "GoogleService-Info-{environment}.plist";',
                f"CODE_SIGN_ENTITLEMENTS = TTB/{entitlement};",
            )
        ):
            raise WiringError(f"{name} bundle, plist exclusion or signing settings are not isolated")

    def plist(name):
        return plistlib.loads((root / "TTB" / name).read_bytes())

    prod = plist("GoogleService-Info-Production.plist")
    stage = plist("GoogleService-Info-Staging.plist")
    if prod.get("PROJECT_ID") != PROD or prod.get("BUNDLE_ID") != PROD_APP:
        raise WiringError("Release Firebase plist must match the production project and app")
    if stage.get("PROJECT_ID") != STAGING or stage.get("BUNDLE_ID") != STAGING_APP:
        raise WiringError("Debug Firebase plist must match the pinned staging project and app")
    if stage.get("STORAGE_BUCKET") not in (f"{STAGING}.firebasestorage.app", f"{STAGING}.appspot.com"):
        raise WiringError("Debug Firebase plist carries a non-staging Storage bucket")
    if stage.get("DATABASE_URL"):
        raise WiringError("Debug Firebase plist must not carry an explicit database URL")
    # The app stops at launch unless the plist matches these; CI and a fresh checkout copy the template.
    template = (root / "TTB/Secrets.xcconfig.template").read_text()
    for setting, key in (
        ("TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID", "GOOGLE_APP_ID"),
        ("TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY", "API_KEY"),
    ):
        pinned = re.search(rf"^{setting}[ \t]*=[ \t]*(\S+)[ \t]*$", template, re.M)
        if not pinned or pinned.group(1) != stage.get(key):
            raise WiringError(f"{setting} in TTB/Secrets.xcconfig.template does not match the staging plist")
    domains = plist("TTB-Staging.entitlements").get("com.apple.developer.associated-domains")
    if domains != [f"applinks:{STAGING}.web.app"]:
        raise WiringError("Debug entitlements must not register production links")


if __name__ == "__main__":
    try:
        check(Path(__file__).resolve().parents[1])
    except WiringError as error:
        print(f"Firebase wiring refused: {error}", file=sys.stderr)
        sys.exit(1)
    except (ValueError, KeyError, OSError, TypeError, plistlib.InvalidFileException):
        print("Firebase wiring refused: missing or malformed config", file=sys.stderr)
        sys.exit(1)
    print("Firebase wiring: pinned aliases, Debug/Release settings, plists and staging domains")
