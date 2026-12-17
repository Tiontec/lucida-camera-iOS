"""Publish the newest verified release to a static HTTPS mirror directory.

On the mirror host, run after each public release:
python3 tools/sync_ios_release.py https://your-domain.example/ios /srv/www/ios
Configure the app's domestic source to https://your-domain.example/ios/latest.json.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
from urllib.parse import urlparse
from urllib.request import urlopen
import zipfile
import plistlib

REPO = "Tiontec/lucida-camera-iOS"


def sync(base, directory):
    url = urlparse(base)
    if url.scheme != "https" or not url.hostname or url.query or url.fragment or url.username:
        raise ValueError("Use a public HTTPS directory")
    with urlopen(f"https://api.github.com/repos/{REPO}/releases/latest", timeout=30) as r:
        release = json.load(r)
    tag = release["tag_name"]
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag) or release["draft"] or release["prerelease"]:
        raise ValueError("Expected a stable release")
    name = f"LucidaRebuild-ios-{tag[1:]}-unsigned.ipa"
    asset = next(a for a in release["assets"] if a["name"] == name)
    path = f"https://github.com/{REPO}/releases/download/{tag}/{name}"
    if asset["browser_download_url"] != path:
        raise ValueError("Unexpected asset URL")
    directory.mkdir(parents=True, exist_ok=True)
    tmp = directory / (name + ".part")
    h = hashlib.sha256()
    try:
        with urlopen(path, timeout=120) as r, tmp.open("wb") as out:
            while True:
                chunk = r.read(1024 * 1024)
                if not chunk:
                    break
                h.update(chunk)
                out.write(chunk)
        if tmp.stat().st_size != asset["size"] or "sha256:" + h.hexdigest() != asset["digest"]:
            raise ValueError("IPA checksum mismatch")
        with zipfile.ZipFile(tmp) as z:
            info = plistlib.loads(z.read("Payload/LucidaRebuild.app/Info.plist"))
            if z.testzip() or info["CFBundleShortVersionString"] != tag[1:] or info["CFBundleIdentifier"] != "com.lucida.rebuild.ios":
                raise ValueError("Wrong application or version")
        os.replace(tmp, directory / name)
        record = {k: release[k] for k in ("tag_name", "draft", "prerelease", "body")}
        record["assets"] = [dict(name=name, size=asset["size"], digest=asset["digest"],
                                 browser_download_url=base.rstrip("/") + "/" + name)]
        manifest = directory / "latest.json.tmp"
        manifest.write_text(json.dumps(record, ensure_ascii=False), encoding="utf-8")
        os.replace(manifest, directory / "latest.json")
        print("Verified", name, h.hexdigest())
    finally:
        if tmp.exists():
            tmp.unlink()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    sync(args.base, args.directory)
