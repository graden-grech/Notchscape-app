import importlib.util
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("public_flags", ROOT / ".github/scripts/verify_public_feature_flags.py")
PUBLIC_FLAGS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PUBLIC_FLAGS)


class PublicFeatureFlagTests(unittest.TestCase):
    def test_only_explicit_false_passes(self):
        PUBLIC_FLAGS.check_public_features({"NotchAccountsEnabled": False})

    def test_missing_enabled_or_malformed_flag_fails(self):
        for info in [{}, *({"NotchAccountsEnabled": value} for value in [True, 0, 1, "false", None, [], {}])]:
            with self.subTest(info=info), self.assertRaises(ValueError):
                PUBLIC_FLAGS.check_public_features(info)

    def test_stable_accounts_require_canonical_feed_and_explicit_providers(self):
        info = dict(NotchAccountsEnabled=True, NotchGoogleSignInEnabled=True,
                    NotchMicrosoftWorkSignInEnabled=False, BNUpdateChannel="stable",
                    SUFeedURL=PUBLIC_FLAGS.STABLE_UPDATE_FEED)
        PUBLIC_FLAGS.check_public_features(info)
        PUBLIC_FLAGS.check_public_features(dict(info, NotchGoogleSignInEnabled=False))
        for changes in ({"NotchGoogleSignInEnabled": 1},
                        {"NotchMicrosoftWorkSignInEnabled": True},
                        {"BNUpdateChannel": "beta"},
                        {"SUFeedURL": "https://example.com/feed"}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                PUBLIC_FLAGS.check_public_features(dict(info, **changes))

    def test_ci_and_signed_build_run_the_gate(self):
        for path in [".github/workflows/cicd.yml", ".github/scripts/build_custom_signed_app.sh"]:
            self.assertIn("verify_public_feature_flags.py", (ROOT / path).read_text())

    def test_email_preview_is_explicit_and_cannot_enable_other_providers_or_updates(self):
        info = dict(NotchAccountsEnabled=True, NotchGoogleSignInEnabled=False,
                    NotchMicrosoftWorkSignInEnabled=False, SUEnableAutomaticChecks=False)
        PUBLIC_FLAGS.check_public_features(info, email_preview=True)
        with self.assertRaises(ValueError):
            PUBLIC_FLAGS.check_public_features(info)
        for key, value in [("NotchGoogleSignInEnabled", True),
                           ("NotchMicrosoftWorkSignInEnabled", True),
                           ("SUEnableAutomaticChecks", True),
                           ("SUFeedURL", "https://example.com/feed")]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                PUBLIC_FLAGS.check_public_features(dict(info, **{key: value}), email_preview=True)

    def test_google_preview_requires_google_and_rejects_microsoft_or_stable_feed(self):
        info = dict(NotchAccountsEnabled=True, NotchGoogleSignInEnabled=True,
                    NotchMicrosoftWorkSignInEnabled=False, SUEnableAutomaticChecks=False)
        PUBLIC_FLAGS.check_public_features(info, google_preview=True)
        for changes in ({"NotchGoogleSignInEnabled": False},
                        {"NotchMicrosoftWorkSignInEnabled": True},
                        {"SUFeedURL": "https://example.com/feed"}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                PUBLIC_FLAGS.check_public_features(dict(info, **changes), google_preview=True)
        with self.assertRaises(ValueError):
            PUBLIC_FLAGS.check_public_features(info)


if __name__ == "__main__":
    unittest.main()
