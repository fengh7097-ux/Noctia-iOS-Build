import json
from pathlib import Path
import plistlib
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile


PACKAGER = Path(__file__).resolve().parents[1] / "Scripts" / "package_ipa.py"


class PackageIPATests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.app = self.root / "Noctia.app"
        self.app.mkdir()
        self.out = self.root / "Artifacts"
        self.info = {
            "CFBundleExecutable": "Noctia",
            "CFBundleIdentifier": "org.fengh7097.Noctia",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "1",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "MinimumOSVersion": "18.0",
        }
        (self.app / "Noctia").write_bytes(struct.pack("<II", 0xFEEDFACF, 0x0100000C))
        engine = self.app / "Frameworks" / "AetherEngine.framework"
        engine.mkdir(parents=True)
        (engine / "AetherEngine").write_bytes(b"fixture")

    def package(self):
        (self.app / "Info.plist").write_bytes(plistlib.dumps(self.info))
        return subprocess.run(
            [sys.executable, str(PACKAGER), str(self.app), str(self.out), "test-commit"],
            capture_output=True,
            text=True,
            encoding="utf-8",
        )

    def test_device_payload_includes_playback_engine_and_metadata(self):
        result = self.package()
        self.assertEqual(result.returncode, 0, result.stderr)
        with zipfile.ZipFile(self.out / "Noctia-iOS-unsigned.ipa") as archive:
            self.assertIn("Payload/Noctia.app/Noctia", archive.namelist())
            self.assertIn("Payload/Noctia.app/Frameworks/AetherEngine.framework/AetherEngine", archive.namelist())
        metadata = json.loads((self.out / "build-metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(metadata["commit"], "test-commit")
        self.assertFalse(metadata["signed"])
        self.assertEqual(metadata["architecture"], "arm64")

    def test_simulator_arm64_is_rejected(self):
        self.info["CFBundleSupportedPlatforms"] = ["iPhoneSimulator"]
        result = self.package()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("iPhoneOS", result.stderr)
        self.assertFalse((self.out / "Noctia-iOS-unsigned.ipa").exists())


if __name__ == "__main__":
    unittest.main()
