"""Unit tests for scripts/set_marketing_version.py (offline, standard library only).

Run with: python3 -m unittest discover -s scripts/tests -v
"""

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import set_marketing_version as smv  # noqa: E402

MACRO = "$(FTHAM_DEV_SUFFIX_$(ACTION))"


def project(release_line="MARKETING_VERSION = 1.3.2;", release_extra=""):
    """Cut-down project.pbxproj with the app's Debug and Release configurations
    and a test target that must be left alone."""
    return f"""\
		AAAA /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				GENERATE_INFOPLIST_FILE = YES;
				MARKETING_VERSION = "1.3.2-debug";
				SWIFT_VERSION = 5.0;
			}};
			name = Debug;
		}};
		BBBB /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				GENERATE_INFOPLIST_FILE = YES;
{release_extra}				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
				);
				{release_line}
				SWIFT_VERSION = 5.0;
			}};
			name = Release;
		}};
		CCCC /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				MARKETING_VERSION = 1.0;
			}};
			name = Release;
		}};
"""


class SetMarketingVersionTests(unittest.TestCase):

    def test_release_gets_suffix_macro_and_dev_setting(self):
        text, debug, release = smv.set_marketing_version(project(), "1.3.3")
        self.assertEqual((debug, release), (1, 1))
        self.assertIn(f'\t\t\t\tMARKETING_VERSION = "1.3.3{MACRO}";', text)
        self.assertEqual(text.count('FTHAM_DEV_SUFFIX_build = "-dev";'), 1)

    def test_dev_setting_lands_in_the_release_block_only(self):
        text, _, _ = smv.set_marketing_version(project(), "1.3.3")
        debug_block = text[: text.index("name = Debug;")]
        release_block = text[text.index("BBBB"): text.index("name = Release;")]
        self.assertNotIn("FTHAM_DEV_SUFFIX_build", debug_block)
        self.assertIn("FTHAM_DEV_SUFFIX_build", release_block)

    def test_debug_keeps_its_suffix(self):
        text, _, _ = smv.set_marketing_version(project(), "1.3.3")
        self.assertIn('MARKETING_VERSION = "1.3.3-debug";', text)
        self.assertNotIn("1.3.2", text)

    def test_other_targets_are_untouched(self):
        text, _, _ = smv.set_marketing_version(project(), "1.3.3")
        self.assertIn("MARKETING_VERSION = 1.0;", text)

    def test_bumping_twice_is_idempotent(self):
        once, _, _ = smv.set_marketing_version(project(), "1.3.3")
        twice, debug, release = smv.set_marketing_version(once, "1.3.3")
        self.assertEqual(once, twice)
        self.assertEqual((debug, release), (1, 1))

    def test_bumping_a_project_that_already_has_the_suffix(self):
        existing = project(
            release_line=f'MARKETING_VERSION = "1.3.2{MACRO}";',
            release_extra='\t\t\t\tFTHAM_DEV_SUFFIX_build = "-dev";\n',
        )
        text, _, release = smv.set_marketing_version(existing, "1.4.0")
        self.assertEqual(release, 1)
        self.assertIn(f'MARKETING_VERSION = "1.4.0{MACRO}";', text)
        self.assertEqual(text.count("FTHAM_DEV_SUFFIX_build"), 1)

    def test_rejects_versions_that_are_not_x_y_z(self):
        for bad in ("1.3", "1.3.3-dev", "v1.3.3", ""):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                smv.set_marketing_version(project(), bad)

    def test_main_fails_without_a_release_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "project.pbxproj"
            path.write_text("MARKETING_VERSION = 1.0;\n", encoding="utf-8")
            self.assertEqual(smv.main(["set_marketing_version.py", str(path), "1.3.3"]), 1)
            self.assertEqual(path.read_text(encoding="utf-8"), "MARKETING_VERSION = 1.0;\n")

    def test_main_writes_the_project(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "project.pbxproj"
            path.write_text(project(), encoding="utf-8")
            self.assertEqual(smv.main(["set_marketing_version.py", str(path), "1.3.3"]), 0)
            self.assertIn(f'"1.3.3{MACRO}"', path.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
