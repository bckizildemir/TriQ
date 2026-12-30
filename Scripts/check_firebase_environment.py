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
PLACEHOLDER_KEY = "A-PLACEHOLDER-NOT-A-REAL-KEY-0000000000"[:39].ljust(39, "0")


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
        return plistlib.loads((root / name).read_bytes())

    # The Release guard is a build phase of the app target: without it a placeholder could be archived.
    phase = "Check Release Firebase config */"
    if project.count(phase) != 2 or "Scripts/check_release_config.sh\\\"" not in project:
        raise WiringError("the TTB target must run Scripts/check_release_config.sh as a build phase")

    template = (root / "TTB/Secrets.xcconfig.template").read_text()

    def pinned(text, setting):
        found = re.search(rf"^{setting}[ \t]*=[ \t]*(\S+)[ \t]*$", text, re.M)
        return found.group(1) if found else None

    # The tracked examples hold no key and name no real project: CI and forks build on them.
    examples = {}
    for environment, app in (("Staging", STAGING_APP), ("Production", PROD_APP)):
        name = f"Config/Firebase/GoogleService-Info-{environment}.example.plist"
        example = examples[environment] = plist(name)
        if (
            example.get("API_KEY") != PLACEHOLDER_KEY
            or example.get("PROJECT_ID") != f"triq-{environment.lower()}-placeholder"
            or example.get("BUNDLE_ID") != app
        ):
            raise WiringError(f"{name} must stay a keyless placeholder for {app}")
    if pinned(template, "TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY") != PLACEHOLDER_KEY:
        raise WiringError("TTB/Secrets.xcconfig.template must hold the placeholder API key, not a real one")
    app_id = pinned(template, "TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID")
    if not app_id:
        raise WiringError("TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID is empty in TTB/Secrets.xcconfig.template")

    # The local files, when this checkout has them (Scripts/local-config.sh). Placeholder copies are fine.
    def local(environment):
        path = root / f"TTB/GoogleService-Info-{environment}.plist"
        if not path.exists():
            return None
        found = plistlib.loads(path.read_bytes())
        return None if found == examples[environment] else found

    prod = local("Production")
    if prod is not None and (prod.get("PROJECT_ID") != PROD or prod.get("BUNDLE_ID") != PROD_APP):
        raise WiringError("Release Firebase plist must match the production project and app")
    stage = local("Staging")
    if stage is not None:
        if stage.get("PROJECT_ID") != STAGING or stage.get("BUNDLE_ID") != STAGING_APP:
            raise WiringError("Debug Firebase plist must match the pinned staging project and app")
        if stage.get("STORAGE_BUCKET") not in (f"{STAGING}.firebasestorage.app", f"{STAGING}.appspot.com"):
            raise WiringError("Debug Firebase plist carries a non-staging Storage bucket")
        if stage.get("DATABASE_URL"):
            raise WiringError("Debug Firebase plist must not carry an explicit database URL")
        if stage.get("GOOGLE_APP_ID") != app_id:
            raise WiringError("TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID does not match the staging plist")
        # The app stops at launch unless the plist matches what Secrets.xcconfig pins.
        secrets = root / "TTB/Secrets.xcconfig"
        key = pinned(secrets.read_text(), "TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY") if secrets.exists() else None
        if key != stage.get("API_KEY"):
            raise WiringError(
                "TTB/Secrets.xcconfig does not pin the staging plist's API key: run Scripts/local-config.sh"
            )
    domains = plist("TTB/TTB-Staging.entitlements").get("com.apple.developer.associated-domains")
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
    print("Firebase wiring: pinned aliases, Debug/Release settings, example and local plists, Release build phase and staging domains")
