"""Teste les hooks réels dans des dépôts jetables."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PUBSPEC = "familly_mdm/pubspec.yaml"
INITIAL = "name: familly_mdm\nversion: 0.1.0+1  # Flutter\n"


class VersionTest(unittest.TestCase):
    def git(self, *args, check=True):
        result = subprocess.run(
            ["git", "-c", "user.name=Test", "-c", "user.email=test@example.org", *args],
            cwd=self.repo, env=self.env, capture_output=True, text=True,
        )
        if check and result.returncode:
            self.fail(result.stdout + result.stderr)
        return result.stdout if check else result

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        self.git("init", "-q", "-b", "main")
        app = self.repo / "familly_mdm"
        shutil.copytree(ROOT / ".githooks", app / ".githooks")
        (app / "tool").mkdir()
        shutil.copy(ROOT / "tool/bump_version.py", app / "tool")
        self.git("config", "core.hooksPath", "familly_mdm/.githooks")
        self.pubspec = self.repo / PUBSPEC
        self.pubspec.write_text(INITIAL)
        self.stage("lib/app.dart")
        self.git("add", ".")
        self.git("commit", "-qm", "Initial")

    def stage(self, path, text="contenu"):
        file = self.repo / "familly_mdm" / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        self.git("add", "--", file)

    def test_one_increment_per_commit_even_on_retry(self):
        self.stage("lib/main.dart")
        self.stage("android/app/src/main/Activity.kt")
        self.git("hook", "run", "pre-commit")
        self.git("commit", "-qm", "Fonctionnalité")
        self.assertIn("0.1.1+2  # Flutter", self.git("show", f"HEAD:{PUBSPEC}"))
        self.git("rm", "familly_mdm/lib/main.dart")
        self.git("commit", "-qm", "Suppression")
        self.assertIn("0.1.2+3", self.pubspec.read_text())
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_docs_tests_and_unstaged_code_do_not_increment(self):
        self.stage("docs/guide.md")
        self.stage("README.md")
        self.stage("test/widget_test.dart")
        self.stage("android/app/src/test/ActivityTest.kt")
        self.stage("android/.kotlin/sessions/session.salive")
        (self.repo / "familly_mdm/lib/app.dart").write_text("// local\n")
        self.git("commit", "-qm", "Documentation")
        self.assertEqual(self.git("show", f"HEAD:{PUBSPEC}"), INITIAL)

    def test_only_staged_dependencies_are_committed(self):
        staged = INITIAL + "dependencies:\n  a: ^1.0.0\n"
        self.stage("pubspec.yaml", staged)
        self.pubspec.write_text(staged + "  b: ^2.0.0\n")
        self.git("commit", "-qm", "Dépendance")
        expected = staged.replace("0.1.0+1", "0.1.1+2")
        self.assertEqual(self.git("show", f"HEAD:{PUBSPEC}"), expected)
        self.assertEqual(self.pubspec.read_text(), expected + "  b: ^2.0.0\n")

    def test_path_commit_keeps_other_staged_changes(self):
        self.stage("pubspec.yaml", INITIAL + "description: à venir\n")
        self.stage("ios/Runner/Parent.swift")
        self.git("commit", "-qm", "iOS", "--", "familly_mdm/ios")
        expected = INITIAL.replace("0.1.0+1", "0.1.1+2")
        self.assertEqual(self.git("show", f"HEAD:{PUBSPEC}"), expected)
        self.assertEqual(self.git("show", f":{PUBSPEC}"), expected + "description: à venir\n")
        self.assertEqual(self.git("diff"), "")

    def test_manual_minor_and_build_are_respected(self):
        self.stage("pubspec.yaml", INITIAL.replace("0.1.0+1", "0.2.0+8"))
        self.stage("lib/pairing.dart")
        self.git("commit", "-qm", "Association")
        self.assertIn("0.2.0+8", self.git("show", f"HEAD:{PUBSPEC}"))

    def test_incomplete_unstaged_pubspec_is_left_alone(self):
        self.stage("lib/pairing.dart")
        self.pubspec.write_text("version: ")
        self.git("commit", "-qm", "Association")
        self.assertIn("0.1.1+2", self.git("show", f"HEAD:{PUBSPEC}"))
        self.assertEqual(self.pubspec.read_text(), "version: ")

    def test_invalid_version_stops_the_commit(self):
        self.stage("pubspec.yaml", INITIAL.replace("0.1.0+1", "abc"))
        result = self.git("commit", "-qm", "Invalide", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Version Flutter invalide", result.stderr)
        self.assertEqual(self.git("show", f"HEAD:{PUBSPEC}"), INITIAL)

    def test_merge_of_branches_at_the_same_version(self):
        self.git("switch", "-qc", "feature")
        self.stage("lib/feature.dart")
        self.git("commit", "-qm", "Fonctionnalité")
        self.git("switch", "-q", "main")
        self.stage("lib/main.dart")
        self.git("commit", "-qm", "Correction")
        result = self.git("merge", "--no-edit", "feature", check=False)
        self.assertIn("git merge --continue", result.stderr)
        self.git("-c", "core.editor=true", "merge", "--continue")
        self.assertIn("0.1.2+3", self.git("show", f"HEAD:{PUBSPEC}"))
        self.assertEqual(self.git("status", "--porcelain"), "")


if __name__ == "__main__":
    unittest.main()
