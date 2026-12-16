#!/usr/bin/env python3
"""Keep stable builds account-free and validate manual Accounts prereleases."""

import argparse
import os
import plistlib
import sys
from pathlib import Path


def check_public_features(info: dict, *, email_preview: bool = False,
                          google_preview: bool = False) -> None:
    if (email_preview or google_preview) and info.get("NotchAccountsEnabled") is True:
        if (info.get("NotchGoogleSignInEnabled") is not google_preview
                or info.get("NotchMicrosoftWorkSignInEnabled") is not False):
            raise ValueError("Accounts prerelease providers do not match the selected release channel.")
        if info.get("SUEnableAutomaticChecks") is not False or "SUFeedURL" in info:
            raise ValueError("The manual-download Accounts prerelease cannot use the stable update feed.")
        return
    if info.get("NotchAccountsEnabled") is not False:
        raise ValueError("Stable builds must explicitly disable Accounts.")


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
