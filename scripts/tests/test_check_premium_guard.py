"""Unit tests for scripts/check_premium_guard.py (offline, standard library only).

Run: python3 -m unittest discover -s scripts/tests
"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(SCRIPTS))

import check_premium_guard as guard  # noqa: E402


class UnguardedImportsTests(unittest.TestCase):
    def problems(self, source: str) -> list:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "File.swift"
            path.write_text(source, encoding="utf-8")
            return guard.unguarded_imports(path)

    def test_plain_import_is_reported(self):
        self.assertEqual(self.problems("import SwiftUI\nimport FTHamPremium\n"), [2])

    def test_imports_with_attributes_are_reported(self):
        for line in (
            "@testable import FTHamPremium",
            "  @preconcurrency import FTHamPremium",
            "@_spi(Testing) import FTHamPremium",
            "@_spi(Testing) @testable import FTHamPremium",
            "@_spi(A) @_spi(B) import FTHamPremium",
        ):
            with self.subTest(line=line):
                self.assertEqual(self.problems(line), [1])

    def test_guarded_import_is_accepted(self):
        self.assertEqual(self.problems("#if canImport(FTHamPremium)\n@testable import FTHamPremium\n#endif\n"), [])

    def test_import_in_the_else_branch_is_reported(self):
        self.assertEqual(self.problems("#if canImport(FTHamPremium)\n#else\nimport FTHamPremium\n#endif\n"), [3])

    def test_other_lines_are_ignored(self):
        self.assertEqual(self.problems("import FTHamPremiumKit\n// import FTHamPremium\nimport SwiftUI\n"), [])

    def test_long_attribute_line_does_not_backtrack(self):
        # In a separate process, so a slow pattern fails instead of hanging.
        code = "import check_premium_guard as g; assert g.IMPORT.match('@a() ' * 5000 + 'x') is None"
        subprocess.run([sys.executable, "-c", code], cwd=SCRIPTS, check=True, timeout=20)


if __name__ == "__main__":
    unittest.main()
