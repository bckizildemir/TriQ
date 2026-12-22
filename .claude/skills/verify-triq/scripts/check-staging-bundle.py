#!/usr/bin/env python3
"""Inspect a built or installed verify-triq app without running it."""
from __future__ import annotations

import plistlib
import re
import sys
from pathlib import Path

STAGING_PROJECT = "triq-staging-20261217"
STAGING_BUNDLE_ID = "app.berke.can.kizildemir.ttb.staging"
STAGING_PLIST = "GoogleService-Info-Staging.plist"


def read_plist(path: Path) -> dict:
    if not path.is_file() or path.is_symlink():
        raise ValueError(f"{path.name} is missing or not a regular bundle file")
    try:
        with path.open("rb") as stream:
            data = plistlib.load(stream)
    except Exception:
        # Invalid plist parsers can quote input; never surface Firebase config values.
        raise ValueError(f"{path.name} could not be read as a plist") from None
    if not isinstance(data, dict):
        raise ValueError(f"{path.name} is not a plist dictionary")
    return data


def check_no_other_firebase_config(app: Path) -> None:
    """Refuse any Firebase config in the bundle other than the root staging plist.

    Bundle lookups also search .lproj folders and nested bundles, and app code can load a
    plist by any name, so a check of two names at the root is not enough.
    """
    staging = app / STAGING_PLIST
    for path in sorted(app.rglob("*.plist")):
        relative = path.relative_to(app)
        if path == staging:
            continue
        if path.name.startswith("GoogleService-Info"):
            raise ValueError(f"bundle contains another Firebase config ({relative}); only the root staging plist is allowed")
        if path.is_symlink() or not path.is_file():
            continue
        try:
            with path.open("rb") as stream:
                data = plistlib.load(stream)
        except Exception:
            continue
        if isinstance(data, dict) and (
            ("PROJECT_ID" in data and data.get("PROJECT_ID") != STAGING_PROJECT)
            or ("GOOGLE_APP_ID" in data and "PROJECT_ID" not in data)
        ):
            raise ValueError(f"bundle contains a non-staging Firebase config ({relative})")


def check_bundle(app: Path, staging_reference: Path) -> None:
    if not app.is_dir() or app.is_symlink():
        raise ValueError("no regular .app bundle was supplied")
    for unsafe_name in ("GoogleService-Info.plist", "GoogleService-Info-Production.plist"):
        candidate = app / unsafe_name
        if candidate.exists() or candidate.is_symlink():
            raise ValueError(f"bundle contains {unsafe_name}; only the staging plist is allowed")
    check_no_other_firebase_config(app)
    if read_plist(app / "Info.plist").get("CFBundleIdentifier") != STAGING_BUNDLE_ID:
        raise ValueError("app does not have the pinned TriQ staging bundle identifier")
    config = read_plist(app / STAGING_PLIST)
    if config.get("PROJECT_ID") != STAGING_PROJECT:
        raise ValueError(f"Firebase project must be {STAGING_PROJECT}; placeholders are not allowed")
    if config.get("BUNDLE_ID") != STAGING_BUNDLE_ID:
        raise ValueError("Firebase configuration does not match the pinned staging bundle identifier")
    app_id = config.get("GOOGLE_APP_ID")
    sender = config.get("GCM_SENDER_ID")
    if (
        not isinstance(sender, str)
        or re.fullmatch(r"[0-9]+", sender) is None
        or not isinstance(app_id, str)
        or re.fullmatch(rf"1:{sender}:ios:[0-9a-fA-F]+", app_id) is None
    ):
        raise ValueError("staging Firebase app and sender identifiers are missing or inconsistent")
    api_key = config.get("API_KEY")
    if not isinstance(api_key, str) or not api_key.strip():
        raise ValueError("staging Firebase API key is missing")
    if config.get("STORAGE_BUCKET") not in (
        f"{STAGING_PROJECT}.firebasestorage.app",
        f"{STAGING_PROJECT}.appspot.com",
    ):
        raise ValueError("storage bucket is not the pinned staging project's default bucket")
    if config.get("DATABASE_URL"):
        raise ValueError("an explicit Realtime Database URL is not supported by verify-triq")
    # Require an independently downloaded, trusted reference. Auth follows the API key,
    # so a familiar PROJECT_ID alone cannot prove the app is isolated.
    if app.resolve() in staging_reference.resolve().parents:
        raise ValueError("the staging reference must be saved separately from the app bundle")
    if config != read_plist(staging_reference):
        raise ValueError("bundled Firebase config does not match the trusted staging reference")


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: check-staging-bundle.py APP_BUNDLE STAGING_REFERENCE_PLIST", file=sys.stderr)
        return 2
    try:
        check_bundle(Path(sys.argv[1]), Path(sys.argv[2]))
    except ValueError as error:
        print(f"verify-triq: refused app: {error}", file=sys.stderr)
        return 1
    print(f"staging Firebase: {STAGING_PROJECT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
