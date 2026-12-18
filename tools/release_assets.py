"""Verify the three raw upload-artifact files and publish them together."""
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import zipfile


def gh(*args):
    return subprocess.check_output(["gh", *args])


def api(route):
    return json.loads(gh("api", "repos/" + os.environ["GH_REPO"] + "/" + route))


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def validate(name, data, version, build, sha):
    if name.endswith(".md"):
        require(data == Path("CHANGES.md").read_bytes(), "Release notes differ")
        require(data.decode().startswith("# " + version + " 更新说明"), "Incorrect changelog")
        return
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        require(z.testzip() is None, "Damaged package")
        if name.endswith(".zip"):
            require(z.comment.decode() == sha, "Source commit differs")
            paths = ["project.yml", "CHANGES.md", ".github/workflows/ios.yml", "Widget/LucidaWidget.swift"]
            paths.extend(p.as_posix() for p in Path("Rebuild/Sources").rglob("*.swift"))
            for path in paths:
                require(z.read(path) == Path(path).read_bytes(), "Source mismatch: " + path)
        else:
            prefix = "Payload/LucidaRebuild.app/"
            info = plistlib.loads(z.read(prefix + "Info.plist"))
            require(info["CFBundleShortVersionString"] == version and info["CFBundleVersion"] == build,
                    "IPA version or build differs")
            require(info["CFBundleIdentifier"] == "com.lucida.rebuild.ios", "Wrong app")
            require(z.getinfo(prefix + info["CFBundleExecutable"]).file_size > 0, "Missing executable")
            widget = prefix + "PlugIns/LucidaWidget.appex/"
            extension = plistlib.loads(z.read(widget + "Info.plist"))
            require(extension["CFBundleIdentifier"] == info["CFBundleIdentifier"] + ".widget", "Wrong widget")
            require(extension["CFBundleShortVersionString"] == version and extension["CFBundleVersion"] == build,
                    "Widget version or build differs")
            require(z.getinfo(widget + extension["CFBundleExecutable"]).file_size > 0, "Missing widget executable")


def publish():
    sha = os.environ["GITHUB_SHA"]
    run = os.environ["GITHUB_RUN_ID"]
    project = Path("project.yml").read_text()
    version = re.search(r'MARKETING_VERSION: "(\d+\.\d+\.\d+)"', project)[1]
    build = re.search(r'CURRENT_PROJECT_VERSION: "(\d+)"', project)[1]
    tag = "v" + version
    base = "LucidaRebuild-ios-" + version
    names = [base + suffix for suffix in ("-unsigned.ipa", ".zip", "-CHANGES.md")]
    if api("commits/main")["sha"] != sha:
        print("Newer main commit available, skipping")
        return
    if subprocess.run(["gh", "release", "view", tag], capture_output=True).returncode == 0:
        print("Release exists, keeping current assets", tag)
        return
    require(api("actions/runs/" + run)["head_sha"] == sha, "Run SHA differs")
    items = api("actions/runs/" + run + "/artifacts")["artifacts"]
    folder = Path("assets")
    folder.mkdir(exist_ok=True)
    digests = {}
    for name in names:
        artifact, = [a for a in items if a["name"] == name and not a["expired"]]
        data = gh("api", "repos/" + os.environ["GH_REPO"] + "/actions/artifacts/" + str(artifact["id"]) + "/zip")
        if zipfile.is_zipfile(io.BytesIO(data)):
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                if z.namelist() == [name]:
                    data = z.read(name)
        validate(name, data, version, build, sha)
        digests[name] = "sha256:" + hashlib.sha256(data).hexdigest()
        require(digests[name] == artifact["digest"], "Artifact digest mismatch")
        (folder / name).write_bytes(data)
        print(name, digests[name])
    gh("release", "create", tag, "--draft", "--target", sha, "--title", "澄影重构版 iOS " + version,
       "--notes-file", str(folder / names[2]), *(str(folder / name) for name in names))
    release_id = next(r["id"] for r in api("releases") if r["tag_name"] == tag and r["draft"])
    assets = api("releases/" + str(release_id) + "/assets")
    require({a["name"]: a["digest"] for a in assets} == digests, "Release digest mismatch")
    require(api("commits/main")["sha"] == sha, "Head changed, leaving draft for review")
    gh("release", "edit", tag, "--draft=false", "--latest")
    print("Published", api("releases/tags/" + tag)["html_url"])


if __name__ == "__main__":
    publish()
