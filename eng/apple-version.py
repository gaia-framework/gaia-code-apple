"""Derive Apple bundle versions from the exact tested commit, without changing its checkout."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


COMPONENT = r"(?:0|[1-9][0-9]*)"
VERSION = rf"{COMPONENT}\.{COMPONENT}\.{COMPONENT}"
RELEASE = rf"(?:release|hotfix)/({VERSION})"
SHA = r"[0-9a-f]{40}"


def git(*args, directory=None):
    return subprocess.check_output(["git", *args], cwd=directory, text=True).strip()


def calculate(branch, revision, source, head):
    # GitVersion needs real branch refs even when Actions checked out a detached
    # merge commit and GitHub has already deleted the reviewed release branch.
    with tempfile.TemporaryDirectory() as work:
        def local(*args):
            return git(*args, directory=work)

        local("init", "-q")
        # Expose only the app's apple-v tags as SemVer inputs, like gaia-ios.
        local("fetch", "-q", "--no-tags", git("rev-parse", "--show-toplevel"), revision,
              "+refs/tags/apple-v*:refs/tags/v*",
              "+refs/remotes/origin/*:refs/remotes/origin/*")
        local("switch", "-q", "-C", branch, revision)
        if source:
            local("branch", "--", source, head)
        for name in ("main", "develop"):
            ref = f"refs/remotes/origin/{name}"
            if name != branch and local("for-each-ref", "--format=%(objectname)", ref):
                local("branch", name, ref)
        # A fork can contain just the contributor's branch. Give GitVersion a
        # local base for preview builds only, without fetching an upstream repo.
        if branch.startswith(("feature/", "pull/")) and not local(
                "for-each-ref", "--format=%(refname)", "refs/heads/main", "refs/heads/develop"):
            local("branch", "develop", revision)

        env = {key: value for key, value in os.environ.items() if not key.startswith("GITHUB_")}
        tool = env.get("GITVERSION_EXE", "dotnet-gitversion")
        raw = subprocess.check_output(
            [tool, "/config", "GitVersion.yml", "/nonormalize", "/nocache", "/output", "json"],
            cwd=work, env=env, text=True)
        info = json.loads(raw)
        if info["Sha"] != revision or info["BranchName"] != branch:
            raise ValueError("GitVersion used a different commit or branch.")
        return info


def validate_branch(branch, revision, source, head):
    if source or head:
        parents = git("show", "-s", "--format=%P", revision).split()
        if (branch != "main" or not re.fullmatch(RELEASE, source)
                or len(parents) != 2 or parents[1] != head):
            raise ValueError("Expected main to merge the exact reviewed release or hotfix head.")
    if branch.startswith(("release/", "hotfix/")) and not re.fullmatch(RELEASE, branch):
        raise ValueError("Expected release/X.Y.Z or hotfix/X.Y.Z.")
    if branch.startswith("-") or git("check-ref-format", "--branch", branch) != branch:
        raise ValueError("Invalid build branch.")


def validate_version(branch, marketing, version):
    if not re.fullmatch(VERSION, marketing) or not re.fullmatch(VERSION + r"(?:-[0-9A-Za-z.-]+)?", version):
        raise ValueError("Unexpected GitVersion output.")
    if branch == "develop" and not re.fullmatch(VERSION + r"-alpha\.\d+", version, re.ASCII):
        raise ValueError(f"Expected an alpha build, got {version}.")
    if candidate := re.fullmatch(RELEASE, branch):
        if marketing != candidate[1] or not re.fullmatch(VERSION + r"-beta\.\d+", version, re.ASCII):
            raise ValueError(f"Unexpected candidate {version} for {branch}.")


def release_tag(source, revision, marketing, version):
    if not source:
        return ""
    if version != source.split("/")[1] or marketing != version:
        raise ValueError(f"GitVersion calculated {version} for {source}.")
    tag = f"apple-v{version}"
    if git("tag", "--list", tag) and git("rev-parse", f"refs/tags/{tag}^{{commit}}") != revision:
        raise ValueError(f"{tag} already belongs to another commit.")
    return tag


def plan(branch, build, source="", head=""):
    if not re.fullmatch(r"[1-9]\d*", build, re.ASCII):
        raise ValueError("The build number must be a positive integer.")
    sdk = Path("SDK_REVISION").read_text().strip()
    if not re.fullmatch(SHA, sdk):
        raise ValueError("SDK_REVISION must contain one complete commit ID.")

    revision = git("rev-parse", "HEAD")
    validate_branch(branch, revision, source, head)
    info = calculate(branch, revision, source, head)
    marketing = info["MajorMinorPatch"]
    version = info["SemVer"]
    validate_version(branch, marketing, version)
    tag = release_tag(source, revision, marketing, version)
    return {
        "revision": revision,
        "sdk": sdk,
        "version": version,
        "marketing": marketing,
        "build": build,
        "tag": tag,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--branch", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--source", default="")
    parser.add_argument("--head", default="")
    args = parser.parse_args()
    values = plan(**vars(args))
    lines = "".join(f"{name}={value}\n" for name, value in values.items())
    print(lines, end="")
    if output := os.getenv("GITHUB_OUTPUT"):
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(lines)
