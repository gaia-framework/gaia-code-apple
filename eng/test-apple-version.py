"""Exercise the CI release planner with real GitVersion and local Git histories."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class VersionTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.repo = Path(work.name)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Apple version test")
        self.git("config", "user.email", "test@example.invalid")
        for name in ("GitVersion.yml", "SDK_REVISION"):
            shutil.copy(ROOT / name, self.repo)
        self.git("add", ".")
        self.git("commit", "-qm", "Initial app")
        for branch in ("main", "develop"):
            self.git("update-ref", f"refs/remotes/origin/{branch}", "HEAD")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.repo, text=True).strip()

    def plan(self, branch, source="", head="", build="17", error=None):
        env = os.environ.copy()
        env.pop("GITHUB_OUTPUT", None)
        result = subprocess.run(
            [sys.executable, ROOT / "eng/apple-version.py", "--branch", branch,
             "--source", source, "--head", head, "--build", build],
            cwd=self.repo, env=env, text=True, capture_output=True)
        if error:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)
            return
        self.assertEqual(result.returncode, 0, result.stderr)
        return dict(line.split("=", 1) for line in result.stdout.splitlines())

    def test_feature_and_develop_do_not_publish(self):
        self.git("switch", "-qc", "develop")
        self.git("commit", "--allow-empty", "-qm", "Development")
        info = self.plan("develop")
        self.assertIn("-alpha.", info["version"])
        self.assertEqual(info["tag"], "")
        self.assertEqual(info["build"], "17")
        self.assertEqual(self.plan("feature/browser")["tag"], "")
        self.assertEqual(self.plan("pull/7/merge")["tag"], "")
        self.assertEqual(self.plan("main")["tag"], "")

    def test_fork_with_only_the_contributor_branch(self):
        for name in ("main", "develop"):
            self.git("update-ref", "-d", f"refs/remotes/origin/{name}")
        self.git("branch", "-m", "feature/reader")
        self.git("update-ref", "refs/remotes/origin/feature/reader", "HEAD")
        for branch in ("feature/reader", "pull/10/merge"):
            plan = self.plan(branch)
            self.assertEqual(plan["revision"], self.git("rev-parse", "HEAD"))
            self.assertEqual(plan["tag"], "")
        self.assertEqual(self.git("branch", "--format=%(refname:short)"), "feature/reader")

    def check_merge(self, source):
        target = source.split("/")[1]
        self.git("switch", "-qc", source)
        self.git("commit", "--allow-empty", "-qm", "Prepare release")
        self.assertTrue(self.plan(source)["version"].startswith(f"{target}-beta."))
        head = self.git("rev-parse", "HEAD")
        self.git("switch", "-q", "main")
        self.git("merge", "--no-ff", "-qm", f"Merge pull request #1 from example/{source}", head)
        self.git("branch", "-D", source)
        self.plan("main", source, "0" * 40, error="exact reviewed")
        values = self.plan("main", source, head)
        self.assertEqual(values["marketing"], target)
        self.assertEqual(values["tag"], f"apple-v{target}")
        self.assertEqual(values["revision"], self.git("rev-parse", "HEAD"))
        self.git("tag", values["tag"])
        self.assertEqual(values, self.plan("main", source, head))

    def test_first_release_and_retry(self):
        self.check_merge("release/0.1.0")

    def test_hotfix_and_retry(self):
        self.git("tag", "apple-v1.0.0")
        self.check_merge("hotfix/1.0.1")

    def test_rejects_invalid_inputs(self):
        self.plan("release/1.2", error="Expected release")
        self.plan("main", "release/1.2.3", self.git("rev-parse", "HEAD"), error="exact reviewed")
        self.plan("main", build="0", error="positive integer")
        self.plan("main", build="1\u0662", error="positive integer")
        (self.repo / "SDK_REVISION").write_text("develop\n")
        self.plan("develop", error="SDK_REVISION")


if __name__ == "__main__":
    unittest.main()
