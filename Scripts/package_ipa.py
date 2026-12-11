"""Package and verify a device build for local signing."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import zipfile


def package(app, output, commit):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]:
        raise ValueError("Expected an iPhoneOS app")
    if info.get("CFBundleIdentifier") != "org.fengh7097.Noctia":
        raise ValueError("Unexpected bundle ID")
    with (app / info["CFBundleExecutable"]).open("rb") as executable:
        if executable.read(8) != struct.pack("<II", 0xFEEDFACF, 0x0100000C):
            raise ValueError("Expected an arm64 Mach-O executable")
    if (app / "_CodeSignature").exists() or (app / "embedded.mobileprovision").exists():
        raise ValueError("Expected an unsigned app without a provisioning profile")
    if not (app / "Frameworks" / "AetherEngine.framework" / "AetherEngine").is_file():
        raise ValueError("AetherEngine was not embedded")

    output.mkdir(parents=True, exist_ok=True)
    ipa = output / "Noctia-iOS-unsigned.ipa"
    with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for path in sorted(app.rglob("*")):
            if path.is_file():
                archive.write(path, Path("Payload") / path.relative_to(app.parent))
    with ipa.open("rb") as artifact:
        checksum = hashlib.file_digest(artifact, "sha256").hexdigest()
    metadata = {
        "commit": commit,
        "bundle_id": info["CFBundleIdentifier"],
        "minimum_ios": info["MinimumOSVersion"],
        "version": info["CFBundleShortVersionString"],
        "build": info["CFBundleVersion"],
        "platform": "iPhoneOS",
        "architecture": "arm64",
        "signed": False,
        "size_bytes": ipa.stat().st_size,
        "sha256": checksum,
    }
    receipt = json.dumps(metadata, indent=2) + "\n"
    (output / "build-metadata.json").write_text(receipt, encoding="utf-8")
    print(receipt, end="")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("commit")
    arguments = parser.parse_args()
    package(arguments.app, arguments.output, arguments.commit)
