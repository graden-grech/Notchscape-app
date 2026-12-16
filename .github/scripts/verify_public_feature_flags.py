#!/usr/bin/env python3
"""Validate the supported sign-in providers and update feed for each distribution channel."""

import argparse
import os
import plistlib
import sys
from pathlib import Path


STABLE_UPDATE_FEED = "https://raw.githubusercontent.com/graden-grech/Notchscape-app/main/appcast.xml"


def check_public_features(info: dict, *, email_preview: bool = False,
                          google_preview: bool = False) -> None:
    if info.get("NotchAccountsEnabled") is False:
        return
    if info.get("NotchAccountsEnabled") is not True:
        raise ValueError("Accounts must be explicitly enabled or disabled.")
    if info.get("NotchMicrosoftWorkSignInEnabled") is not False:
        raise ValueError("Public builds must disable unverified Microsoft work sign-in.")

    is_preview = "SUFeedURL" not in info and (email_preview or google_preview)
    if is_preview:
        if info.get("NotchGoogleSignInEnabled") is not google_preview:
            raise ValueError("Accounts prerelease providers do not match the selected release channel.")
        if info.get("SUEnableAutomaticChecks") is not False:
            raise ValueError("The manual-download Accounts prerelease cannot use the stable update feed.")
        return

    if not isinstance(info.get("NotchGoogleSignInEnabled"), bool):
        raise ValueError("Stable builds must explicitly choose whether to offer Google sign-in.")
    if info.get("SUFeedURL") != STABLE_UPDATE_FEED or info.get("BNUpdateChannel") != "stable":
        raise ValueError("Account-enabled stable builds must use the canonical signed update feed.")


def email_preview_enabled() -> bool:
    return os.environ.get("NOTCHSCAPE_EMAIL_ACCOUNTS_PREVIEW") == "1"


def google_preview_enabled() -> bool:
    return os.environ.get("NOTCHSCAPE_GOOGLE_ACCOUNTS_PREVIEW") == "1"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("info_plist", type=Path)
    args = parser.parse_args()
    try:
        with args.info_plist.open("rb") as source:
            check_public_features(plistlib.load(source), email_preview=email_preview_enabled(),
                                  google_preview=google_preview_enabled())
    except (OSError, ValueError, TypeError, plistlib.InvalidFileException) as error:
        print(f"FAIL: public feature gate: {error}", file=sys.stderr)
        return 1
    print("PASS: public account feature flags match the selected release channel")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
