#!/usr/bin/env python3
"""Prepare an AltStore-compatible IPA and a source using only the standard library."""

import argparse
import copy
import datetime
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import subprocess
import tempfile
from urllib.parse import unquote, urlsplit
import zipfile


REPOSITORY = "duoduo3697/javbus-next"
BUNDLE_ID = "io.github.jnext"
SOURCE_URL = f"https://github.com/{REPOSITORY}/releases/latest/download/altstore.json"


def digest(path):
    value = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def command(args):
    return subprocess.check_output(args, stderr=subprocess.PIPE)


def metadata_from_ipa(path):
    path = Path(path)
    with zipfile.ZipFile(path) as archive:
        require(archive.testzip() is None, "IPA CRC check failed")
        roots = set()
        for name in archive.namelist():
            parts = PurePosixPath(name).parts
            require(parts and parts[0] == "Payload", "Unexpected IPA root")
            require(".." not in parts, "Unsafe IPA path")
            require(not any(p.startswith("._") or p in {"__MACOSX", ".DS_Store"}
                            for p in parts), "macOS metadata in IPA")
            if len(parts) > 1:
                roots.add(parts[1])
        require(roots == {"Runner.app"}, "IPA must contain one Payload/Runner.app")
        info = plistlib.loads(archive.read("Payload/Runner.app/Info.plist"))
        require(info.get("CFBundleIdentifier") == BUNDLE_ID, "Unexpected bundle ID")
        require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"], "Not a device IPA")
        version = info["CFBundleShortVersionString"]
        build = info["CFBundleVersion"]
        require(re.fullmatch(r"\d+\.\d+\.\d+", version), "Invalid version")
        require(re.fullmatch(r"\d+", build), "Invalid build number")
        return {
            "file": path.name,
            "bundleIdentifier": BUNDLE_ID,
            "version": version,
            "buildVersion": build,
            "minOSVersion": info["MinimumOSVersion"],
            "size": path.stat().st_size,
            "sha256": digest(path),
            "privacy": {k: v for k, v in info.items()
                        if k.startswith("NS") and k.endswith("UsageDescription")},
        }


def prepare_ios(app, output):
    app, output = Path(app), Path(output)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == BUNDLE_ID, "Unexpected bundle ID")
    version = info["CFBundleShortVersionString"]
    output.mkdir(parents=True, exist_ok=True)
    ipa = output / f"jnext-{version}-ios-arm64.ipa"
    require(not ipa.exists(), "IPA already exists; use a new output directory")
    with tempfile.TemporaryDirectory(prefix="jnext-ipa-", dir=output) as staging:
        staging = Path(staging)
        target = staging / "Payload/Runner.app"
        shutil.copytree(app, target, symlinks=True)
        for path in sorted(target.rglob("*"), reverse=True):
            if path.name.startswith("._") or path.name in {"__MACOSX", ".DS_Store"}:
                if path.is_dir():
                    shutil.rmtree(path)
                else:
                    path.unlink()
        require(not any(p.is_symlink() for p in target.rglob("*")),
                "Review symlinks before packaging this App")
        require(not list(target.glob("PlugIns/*.appex")),
                "App extensions require an explicit permission review")
        binaries = []
        for path in target.rglob("*"):
            if not path.is_file():
                continue
            with path.open("rb") as stream:
                magic = stream.read(4)
            if magic not in {b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf",
                             b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"}:
                continue
            require(command(["lipo", "-archs", str(path)]).strip() == b"arm64",
                    "A binary is not device arm64")
            platform = command(["xcrun", "vtool", "-show-build", str(path)])
            require(b"platform IOS\n" in platform or
                    (b"LC_VERSION_MIN_IPHONEOS" in platform and b"LC_BUILD_VERSION" not in platform),
                    "A binary is not for iPhoneOS")
            binaries.append(str(path.relative_to(target)))
        require("Runner" in binaries, "Missing App executable")
        for framework in sorted((target / "Frameworks").glob("*.framework")):
            command(["codesign", "--force", "--sign", "-", "--timestamp=none", str(framework)])
        command(["codesign", "--force", "--sign", "-", "--timestamp=none", str(target)])
        command(["codesign", "--verify", "--deep", "--strict", str(target)])
        raw = command(["codesign", "-d", "--entitlements", ":-", str(target)])
        entitlements = plistlib.loads(raw) if raw.strip() else {}
        # User/team-specific values never belong in the source JSON.
        implicit = {"application-identifier", "com.apple.developer.team-identifier"}
        names = sorted(set(entitlements) - implicit)
        with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
            for path in sorted(staging.rglob("*")):
                archive.write(path, path.relative_to(staging).as_posix())
    metadata = metadata_from_ipa(ipa)
    metadata.update({"entitlements": names, "binaries": binaries,
                     "signing": "ad-hoc; AltStore must apply the device signature"})
    (output / "ios-metadata.json").write_text(
        json.dumps(metadata, ensure_ascii=False, indent=2) + "\n")
    return metadata


def version_key(version):
    return tuple(int(p) for p in version["version"].split(".")) + (int(version["buildVersion"]),)


def validate_source(source):
    require(source.get("identifier") == "io.github.jnext.source" and
            source.get("sourceURL") == SOURCE_URL, "Unexpected source identity or URL")
    apps = source.get("apps", [])
    require(len(apps) == 1 and apps[0].get("bundleIdentifier") == BUNDLE_ID,
            "The source must contain only JNext")
    app = apps[0]
    require("marketplaceID" not in app, "This source is for AltStore Classic")
    require(bool(app.get("versions")), "The source has no versions")
    previous = None
    for version in app["versions"]:
        require(re.fullmatch(r"\d+\.\d+\.\d+", version["version"]), "Invalid source version")
        require(re.fullmatch(r"\d+", version["buildVersion"]), "Invalid source build")
        key = version_key(version)
        require(previous is None or previous > key, "Versions must be unique and newest first")
        previous = key
        url = urlsplit(version["downloadURL"])
        expected = f"/{REPOSITORY}/releases/download/v{version['version']}/"
        filename = f"jnext-{version['version']}-ios-arm64.ipa"
        require(url.scheme == "https" and url.netloc == "github.com" and
                not url.query and not url.fragment and unquote(url.path) == expected + filename,
                "IPA URL must use this repository and the matching version tag")
        require(type(version["size"]) is int and 0 < version["size"] < 2 * 1024**3,
                "Invalid IPA size")
        require(re.fullmatch(r"[a-f0-9]{64}", version["sha256"]), "Invalid IPA SHA-256")
        # AltStore's ISO8601DateFormatter does not enable fractional seconds.
        require(re.fullmatch(r"\d{4}-\d{2}-\d{2}(?:T\d{2}:\d{2}:\d{2}Z)?", version["date"]),
                "Use an ISO date or a UTC timestamp without fractional seconds")
        datetime.datetime.fromisoformat(version["date"].replace("Z", "+00:00"))
    permissions = app["appPermissions"]
    require(isinstance(permissions["entitlements"], list) and
            all(isinstance(k, str) for k in permissions["entitlements"]), "Invalid entitlements")
    require(isinstance(permissions["privacy"], dict) and
            all(isinstance(k, str) and isinstance(v, str)
                for k, v in permissions["privacy"].items()), "Invalid privacy permissions")


def make_source(template, metadata, date, notes, previous=None):
    require(metadata["bundleIdentifier"] == BUNDLE_ID, "Unexpected bundle ID")
    source = copy.deepcopy(template)
    app = source["apps"][0]
    require(app["bundleIdentifier"] == BUNDLE_ID, "Unexpected template bundle ID")
    versions = []
    if previous is not None:
        validate_source(previous)
        old = previous["apps"][0]
        require(version_key(metadata)[:3] > version_key(old["versions"][0])[:3],
                "The version number must increase for the immutable release tag")
        require(int(metadata["buildVersion"]) > int(old["versions"][0]["buildVersion"]),
                "The build number must increase")
        versions = copy.deepcopy(old["versions"])
    current = {key: metadata[key] for key in
               ["version", "buildVersion", "minOSVersion", "size", "sha256"]}
    current.update({"date": date, "localizedDescription": notes,
                    "downloadURL": f"https://github.com/{REPOSITORY}/releases/download/"
                                   f"v{metadata['version']}/{metadata['file']}"})
    app["versions"] = [current] + versions
    app["appPermissions"] = {"entitlements": metadata["entitlements"],
                             "privacy": metadata["privacy"]}
    validate_source(source)
    return source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    ios = commands.add_parser("ios", help="Ad-hoc sign and package a device Runner.app")
    ios.add_argument("--app", required=True, type=Path)
    ios.add_argument("--output", required=True, type=Path)
    source = commands.add_parser("source", help="Generate an AltStore source from the verified IPA")
    source.add_argument("--ipa", required=True, type=Path)
    source.add_argument("--metadata", required=True, type=Path)
    source.add_argument("--template", default="distribution/altstore-source.template.json", type=Path)
    source.add_argument("--previous", type=Path)
    source.add_argument("--date", required=True)
    source.add_argument("--notes", required=True)
    source.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.command == "ios":
        result = prepare_ios(args.app, args.output)
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        metadata = json.loads(args.metadata.read_text())
        actual = metadata_from_ipa(args.ipa)
        require(all(actual[key] == metadata.get(key) for key in actual), "IPA metadata mismatch")
        result = make_source(json.loads(args.template.read_text()), metadata, args.date, args.notes,
                             json.loads(args.previous.read_text()) if args.previous else None)
        args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
        print(f"Source ready: {args.output}; stable URL after publication: {SOURCE_URL}")


if __name__ == "__main__":
    main()
