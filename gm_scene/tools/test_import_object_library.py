from __future__ import annotations

import hashlib
import json
import tempfile
import unittest
import zipfile
from pathlib import Path

from import_object_library import build_manifest_and_files, safe_relative_path


class ImportObjectLibraryTests(unittest.TestCase):
    def make_archive(self, root: Path, *, bad_hash: bool = False) -> Path:
        archive_path = root / "library.zip"
        image = b"\x89PNG\r\n\x1a\nfixture-image"
        svg = b"<svg xmlns='http://www.w3.org/2000/svg'/>"
        png_hash = hashlib.sha256(image).hexdigest()
        svg_hash = hashlib.sha256(svg).hexdigest()
        asset = {
            "assetId": "prop_door_01",
            "version": "1.2.0",
            "name": "Ahşap Kapı",
            "category": "yapi/kapi",
            "file": "assets/prop_door_01.png",
            "sourceFile": "assets/prop_door_01.svg",
            "format": "png",
            "sourceFormat": "svg",
            "widthPx": 512,
            "heightPx": 512,
            "footprintW": 1,
            "footprintH": 1,
            "anchor": "center",
            "defaultRotation": 0,
            "allowedRotations": [0, 90, 180, 270],
            "renderLayer": "wall",
            "placementType": "wall",
            "variants": ["default"],
            "tags": ["kapı", "ahşap"],
            "gameplayProperties": {
                "blocksMovement": True,
                "blocksVision": True,
                "providesCover": "half",
                "interactable": True,
                "doorState": "closed",
            },
            "sha256Png": "0" * 64 if bad_hash else png_hash,
            "sha256Svg": svg_hash,
            "qaMetrics": {"visibleCoveragePct": 42.5},
        }
        package_manifest = {
            "schemaVersion": "1.2.0",
            "packageId": "gm-masasi-test-pack",
            "packageName": "Test Paketi",
            "packageVersion": "1.2.0",
            "assetCount": 1,
            "assets": [asset],
        }
        master_manifest = {
            "schemaVersion": "1.2.0",
            "libraryId": "gm-masasi-test-library",
            "libraryName": "GM Masası Test Kütüphanesi",
            "libraryVersion": "1.2.0",
            "packageCount": 1,
            "assetCount": 1,
            "packages": [{
                "packageId": "gm-masasi-test-pack",
                "path": "gm_masasi_objeler_paket01/manifest.json",
                "assetCount": 1,
                "version": "1.2.0",
            }],
            "assets": [asset],
        }
        base = "gm_masasi_objeler_kutuphanesi_01-11_v1_2"
        with zipfile.ZipFile(archive_path, "w", zipfile.ZIP_DEFLATED) as zf:
            zf.writestr(f"{base}/MASTER_MANIFEST.json", json.dumps(master_manifest, ensure_ascii=False))
            zf.writestr(
                f"{base}/gm_masasi_objeler_paket01/manifest.json",
                json.dumps(package_manifest, ensure_ascii=False),
            )
            zf.writestr(f"{base}/gm_masasi_objeler_paket01/assets/prop_door_01.png", image)
            zf.writestr(f"{base}/gm_masasi_objeler_paket01/assets/prop_door_01.svg", svg)
        return archive_path

    def test_transforms_library_metadata_without_losing_original_fields(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            manifest, files, report = build_manifest_and_files(archive)
        asset = manifest["assets"][0]
        self.assertEqual(report["packageCount"], 1)
        self.assertEqual(report["assetCount"], 1)
        self.assertEqual(report["fileCount"], 2)
        self.assertEqual(asset["anchor"], {"x": 0.5, "y": 0.5})
        self.assertEqual(asset["renderLayer"], "fiziksel-nesne")
        self.assertEqual(asset["placementType"], "wall")
        self.assertEqual(asset["allowedRotations"], [0, 90, 180, 270])
        self.assertEqual(asset["stateOptions"], [])
        self.assertEqual(asset["gameplayProperties"]["providesCover"], True)
        self.assertEqual(asset["gameplayProperties"]["coverLevel"], "half")
        self.assertEqual(asset["sourceMetadata"]["sourceAsset"]["gameplayProperties"]["doorState"], "closed")
        self.assertIn("assets/prop_door_01/1.2.0.png", files)
        self.assertIn("source/prop_door_01/1.2.0.svg", files)

    def test_stateful_object_variants_remain_state_options(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            # Rewrite the two manifests consistently with a stateful object.
            with zipfile.ZipFile(archive, "r") as source:
                entries = {name: source.read(name) for name in source.namelist()}
            for name in list(entries):
                if name.endswith(".json"):
                    doc = json.loads(entries[name])
                    if "assets" in doc:
                        doc["assets"][0]["variants"] = ["closed", "open_empty", "open_full", "locked"]
                    entries[name] = json.dumps(doc, ensure_ascii=False).encode()
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as target:
                for name, data in entries.items():
                    target.writestr(name, data)
            manifest, _, _ = build_manifest_and_files(archive)
        self.assertEqual(
            manifest["assets"][0]["stateOptions"],
            ["closed", "open_empty", "open_full", "locked"],
        )

    def test_hash_mismatch_is_rejected_before_staging(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp), bad_hash=True)
            with self.assertRaisesRegex(ValueError, "SHA-256 uyuşmazlığı"):
                build_manifest_and_files(archive)

    def test_unsafe_paths_are_rejected(self):
        for value in ("../outside.png", "assets/../outside.png", "assets//file.png", "/root/file.png"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                safe_relative_path(value)


if __name__ == "__main__":
    unittest.main()
