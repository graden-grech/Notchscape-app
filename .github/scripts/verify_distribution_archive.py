#!/usr/bin/env python3
"""Check the app a customer actually extracts, not merely the ZIP's filename."""

import argparse
from verify_public_feature_flags import check_public_features, email_preview_enabled, google_preview_enabled
import json
import plistlib
import re
from pathlib import Path, PurePosixPath
import zipfile


APP_NAME = "Notchscape"


def validate_archive(path):
    with zipfile.ZipFile(path) as archive:
        paths = set()
        roots = set()
        for item in archive.infolist():
            parts = PurePosixPath(item.filename).parts
            if not parts or parts[0] == "/" or ".." in parts or "\\" in item.filename:
                raise ValueError("Unsafe archive entry")
            if item.filename in paths:
                raise ValueError("Duplicate archive entry")
            paths.add(item.filename)
            if any(part.endswith((".provisionprofile", ".mobileprovision")) for part in parts):
                raise ValueError("Public downloads must not contain provisioning profiles")
            if "FaceModels" in parts:
                raise ValueError("Local Face Unlock weights must not enter the public download")
            if "NotchscapeFaceVault.xpc" in parts:
                raise ValueError("The Face Vault development helper/profile is local-only, not a public customer download")
            if item.filename.endswith(".xpc/Contents/Info.plist"):
                if item.file_size > 1024 * 1024:
                    raise ValueError("Unexpectedly large helper metadata")
                helper = plistlib.loads(archive.read(item))
                if helper.get("CFBundleIdentifier") == "com.graden-grech.Notchscape.FaceVault" or helper.get("FaceVaultLocalDevelopmentOnly") is True:
                    raise ValueError("A local Face Vault development profile cannot be distributed publicly")
            if parts[0] != "__MACOSX":
                roots.add(parts[0])
            if "BoringNotchXPCHelper.xpc" in parts:
                raise ValueError("Old helper product name in customer archive")
        if roots != {APP_NAME + ".app"}:
            raise ValueError("The download must extract exactly one Notchscape.app")
        info_path = APP_NAME + ".app/Contents/Info.plist"
        if archive.getinfo(info_path).file_size > 1024 * 1024:
            raise ValueError("Unexpectedly large app metadata")
        info = plistlib.loads(archive.read(info_path))
        for key in ("CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"):
            if info.get(key) != APP_NAME:
                raise ValueError("Customer-facing {} must be Notchscape".format(key))
        if APP_NAME + ".app/Contents/MacOS/" + APP_NAME not in paths:
            raise ValueError("Branded executable is missing")
        check_public_features(info, email_preview=email_preview_enabled(),
                               google_preview=google_preview_enabled())
        if info.get("NotchFaceUnlockEnabled") is not False:
            raise ValueError("The public download must explicitly disable local-only Face Unlock")
        if info.get("NotchAccountsEnabled") is not True and info.get("SUFeedURL") != "https://raw.githubusercontent.com/graden-grech/Notchscape-app/main/appcast.xml":
            raise ValueError("Download does not use the Notchscape update feed")
        minimum = info.get("LSMinimumSystemVersion")
        if not isinstance(minimum, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", minimum):
            raise ValueError("Download must declare a valid minimum macOS version")
        minimum_parts = tuple(int(part) for part in minimum.split("."))
        if minimum_parts + (0,) * (3 - len(minimum_parts)) < (15, 0, 0):
            raise ValueError("Download must require macOS 15 or later to match its media framework")
        for key in ("NSCalendarsFullAccessUsageDescription", "NSRemindersFullAccessUsageDescription"):
            if not isinstance(info.get(key), str) or not info[key].strip():
                raise ValueError("Download is missing the full-access Calendar/Reminders purpose string")
        return {
            "app": APP_NAME + ".app",
            "version": info.get("CFBundleShortVersionString"),
            "build": info.get("CFBundleVersion"),
            "minimumSystemVersion": minimum,
            "accountsEnabled": info.get("NotchAccountsEnabled"),
            "note": "Branding/archive check only; signing, notarization and live update tests are separate.",
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(validate_archive(args.archive), indent=2))
    except (ValueError, KeyError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        parser.exit(1, "FAIL: {}\n".format(error))


if __name__ == "__main__":
    main()
