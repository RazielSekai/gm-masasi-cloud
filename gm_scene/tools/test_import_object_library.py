from __future__ import annotations

import base64
import hashlib
import json
import tempfile
import unittest
import zipfile
import struct
import zlib
from pathlib import Path

from import_object_library import (
    build_manifest_and_files, safe_relative_path, inspect_svg, inspect_webp, inspect_png,
    normalize_legacy_placement, normalize_visual_footprint, build_supabase_request_headers,
)


class ImportObjectLibraryTests(unittest.TestCase):
    @staticmethod
    def png_rgba(width: int = 1, height: int = 1, pixel: bytes = b"\x00\x00\x00\x00") -> bytes:
        def chunk(kind: bytes, payload: bytes) -> bytes:
            crc = zlib.crc32(kind + payload) & 0xFFFFFFFF
            return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", crc)
        ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
        raw = b"".join(b"\x00" + (pixel * width) for _ in range(height))
        return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

    @staticmethod
    def png_rgba_region(width: int, height: int, bounds: tuple[int, int, int, int]) -> bytes:
        def chunk(kind: bytes, payload: bytes) -> bytes:
            crc = zlib.crc32(kind + payload) & 0xFFFFFFFF
            return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", crc)
        left, top, right, bottom = bounds
        rows = []
        for y in range(height):
            row = bytearray()
            for x in range(width):
                row.extend(b"\xff\xff\xff\xff" if left <= x < right and top <= y < bottom else b"\x00\x00\x00\x00")
            rows.append(b"\x00" + bytes(row))
        ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
        return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b"")
    def make_archive(self, root: Path, *, bad_hash: bool = False, stale_qa: bool = False) -> Path:
        archive_path = root / "library.zip"
        image = self.png_rgba(1, 1)
        svg = b"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1 1'/>"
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
            "widthPx": 1,
            "heightPx": 1,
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
            "qaMetrics": (
                {
                    "alphaBoundsPx": [0, 0, 1, 1],
                    "visibleWidthPx": 1,
                    "visibleHeightPx": 1,
                    "visibleCoveragePct": 100.0,
                    "visibleCenterPx": [0.5, 0.5],
                    "centerDeviationPx": [0.0, 0.0],
                    "alphaThreshold": 96,
                }
                if stale_qa else {"visibleCoveragePct": 42.5}
            ),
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
        self.assertEqual((asset["visualFootprintW"], asset["visualFootprintH"]), (1.0, 1.0))
        self.assertEqual(asset["gameplayProperties"]["providesCover"], True)
        self.assertEqual(asset["gameplayProperties"]["coverLevel"], "half")
        self.assertEqual(asset["sourceMetadata"]["sourceAsset"]["gameplayProperties"]["doorState"], "closed")
        self.assertIn("assets/prop_door_01/1.2.0.png", files)
        self.assertIn("source/prop_door_01/1.2.0.svg", files)


    def test_legacy_png_svg_manifest_aliases_are_normalized(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            with zipfile.ZipFile(archive, "r") as source:
                entries = {name: source.read(name) for name in source.namelist()}
            for name in list(entries):
                if name.endswith(".json"):
                    doc = json.loads(entries[name])
                    if "assets" in doc:
                        for asset in doc["assets"]:
                            asset["format"] = "png+svg"
                            asset["source"] = asset.pop("sourceFile")
                            asset.pop("sourceFormat", None)
                            asset["sha256"] = {
                                "png": asset.pop("sha256Png"),
                                "svg": asset.pop("sha256Svg"),
                            }
                            asset["renderLayer"] = "environment"
                            asset["placementType"] = "ground"
                    entries[name] = json.dumps(doc, ensure_ascii=False).encode()
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as target:
                for name, data in entries.items():
                    target.writestr(name, data)
            manifest, files, report = build_manifest_and_files(archive)
        asset = manifest["assets"][0]
        self.assertEqual(report["assetCount"], 1)
        self.assertEqual(asset["format"], "png")
        self.assertEqual(asset["renderLayer"], "fiziksel-nesne")
        self.assertEqual(asset["placementType"], "floor")
        self.assertIn("source/prop_door_01/1.2.0.svg", files)
        self.assertEqual(asset["sourceMetadata"]["sourceAsset"]["format"], "png+svg")

    def test_embedded_png_svg_is_allowed_only_when_it_matches_primary_png(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            image = self.png_rgba()
            image_node = (
                b'<image width="1" height="1" '
                b'href="data:image/png;base64,' + base64.b64encode(image) + b'"/>'
            )
            svg = b'<svg xmlns="http://www.w3.org/2000/svg">' + image_node + image_node + b'</svg>'
            with zipfile.ZipFile(archive, "r") as source:
                entries = {name: source.read(name) for name in source.namelist()}
            svg_path = next(name for name in entries if name.endswith("prop_door_01.svg"))
            entries[svg_path] = svg
            svg_hash = hashlib.sha256(svg).hexdigest()
            for name in list(entries):
                if name.endswith(".json"):
                    doc = json.loads(entries[name])
                    if "assets" in doc:
                        doc["assets"][0]["sha256Svg"] = svg_hash
                    entries[name] = json.dumps(doc, ensure_ascii=False).encode()
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as target:
                for name, data in entries.items():
                    target.writestr(name, data)
            manifest, files, report = build_manifest_and_files(archive)
        self.assertIn("source/prop_door_01/1.2.0.svg", files)
        self.assertTrue(any(w["code"] == "embedded-raster-svg" for w in report["warnings"]))

    def test_embedded_png_svg_mismatch_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            embedded = self.png_rgba(1, 1, b"\xff\x00\x00\xff")
            svg = (
                b'<svg xmlns="http://www.w3.org/2000/svg"><image width="1" height="1" '
                b'href="data:image/png;base64,' + base64.b64encode(embedded) + b'"/></svg>'
            )
            with zipfile.ZipFile(archive, "r") as source:
                entries = {name: source.read(name) for name in source.namelist()}
            svg_path = next(name for name in entries if name.endswith("prop_door_01.svg"))
            entries[svg_path] = svg
            svg_hash = hashlib.sha256(svg).hexdigest()
            for name in list(entries):
                if name.endswith(".json"):
                    doc = json.loads(entries[name])
                    if "assets" in doc:
                        doc["assets"][0]["sha256Svg"] = svg_hash
                    entries[name] = json.dumps(doc, ensure_ascii=False).encode()
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as target:
                for name, data in entries.items():
                    target.writestr(name, data)
            with self.assertRaisesRegex(ValueError, "ana görselle uyuşmuyor"):
                build_manifest_and_files(archive)

    def test_unprofiled_legacy_placement_still_warns_instead_of_guessing(self):
        placement, provenance = normalize_legacy_placement(
            "legacy.unknown.asset", {"assetId": "legacy.unknown.asset"}
        )
        self.assertEqual(placement, "floor")
        self.assertEqual(provenance, "unprofiled-legacy-floor-fallback")

    def test_v3_1_placement_profile_maps_families_and_semantic_exceptions(self):
        cases = {
            "gm.ship.ship_anchor": "deck",
            "gm.ship.porthole_frame": "wall",
            "gm.ship.hanging_lantern_bracket": "wall_mount",
            "gm.manor.royal_throne": "floor",
            "gm.manor.tapestry_panel": "wall",
            "gm.manor.chandelier_floor_unit": "ceiling",
            "gm.tundra.snow_fir_tree": "floor",
            "gm.tundra.hanging_ice_pillar": "ceiling",
            "gm.ruins.rubble_heap": "floor",
            "gm.ruins.relief_slab": "wall",
            "gm.undercroft.barred_iron_cell_gate": "wall",
            "gm.undercroft.wall_torch_bracket": "wall_mount",
            "gm.cult_sanctum.votive_niche_lantern": "wall_mount",
            "gm.desert.desert_barrel_cactus": "floor",
        }
        for asset_id, expected in cases.items():
            with self.subTest(asset_id=asset_id):
                self.assertEqual(
                    normalize_legacy_placement(asset_id, {"assetId": asset_id})[0],
                    expected,
                )
        self.assertEqual(
            normalize_legacy_placement(
                "legacy.explicit.roof", {"placementType": "roof"}
            )[0],
            "roof",
        )
        self.assertEqual(
            normalize_legacy_placement(
                "legacy.ground.alias", {"placementType": "ground"}
            )[0],
            "floor",
        )

    def test_visual_footprint_fallback_is_exactly_renderer_legacy_geometry(self):
        visual_w, visual_h, provenance = normalize_visual_footprint(
            {"assetId": "legacy.prop"}, 2.0, 1.5
        )
        self.assertEqual((visual_w, visual_h), (2.0, 1.5))
        self.assertEqual(provenance, "visual-footprint-equals-physical-footprint")
        visual_w, visual_h, provenance = normalize_visual_footprint(
            {"visualFootprintW": 2.5}, 2.0, 1.5
        )
        self.assertEqual((visual_w, visual_h), (2.5, 1.5))
        self.assertEqual(provenance, "visual-footprint-equals-physical-footprint")
        visual_w, visual_h, provenance = normalize_visual_footprint(
            {"visualFootprintW": 2.5, "visualFootprintH": 1.75}, 2.0, 1.5
        )
        self.assertEqual((visual_w, visual_h), (2.5, 1.75))
        self.assertIsNone(provenance)

    def test_named_anchors_map_to_explicit_pivot_coordinates(self):
        from import_object_library import anchor_xy
        self.assertEqual(anchor_xy("center"), {"x": 0.5, "y": 0.5})
        self.assertEqual(anchor_xy("bottom-center"), {"x": 0.5, "y": 1.0})
        self.assertEqual(anchor_xy("top-center"), {"x": 0.5, "y": 0.0})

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

    def test_png_signature_dimensions_crc_and_alpha_are_checked(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            manifest, files, report = build_manifest_and_files(archive)
        self.assertEqual(report["assetCount"], 1)
        self.assertEqual(report["warnings"], [])
        self.assertTrue(any(
            n["code"] == "visual-footprint-normalized"
            for n in report["normalizations"]
        ))
        self.assertEqual(report["visualDiagnostics"]["analysedPngCount"], 1)
        self.assertEqual(report["visualDiagnostics"]["reviewCandidateCount"], 1)
        self.assertIn(
            "visible-alpha-pixels-under-5-percent",
            report["visualDiagnostics"]["candidates"][0]["reasons"],
        )
        self.assertTrue(any(path.endswith(".png") for path in files))

    def test_stale_source_qa_metrics_are_reported_without_rewriting_metadata(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp), stale_qa=True)
            manifest, _, report = build_manifest_and_files(archive)
        diagnostics = report["visualDiagnostics"]
        self.assertEqual(diagnostics["sourceQaComparedCount"], 1)
        self.assertEqual(diagnostics["sourceQaMismatchCount"], 1)
        candidate = diagnostics["candidates"][0]
        self.assertIn("source-qa-metrics-stale", candidate["reasons"])
        self.assertIn("alphaBoundsPx", candidate["qaMismatchFields"])
        self.assertEqual(manifest["assets"][0]["sourceMetadata"]["sourceAsset"]["qaMetrics"]["alphaBoundsPx"], [0, 0, 1, 1])

    def test_png_alpha_geometry_decodes_all_five_scanline_filters(self):
        def chunk(kind: bytes, payload: bytes) -> bytes:
            crc = zlib.crc32(kind + payload) & 0xFFFFFFFF
            return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", crc)

        width, height, bpp = 2, 5, 4
        previous = bytes(width * bpp)
        scanlines = []
        for y, filter_type in enumerate((0, 1, 2, 3, 4)):
            raw = bytearray()
            raw.extend(bytes((20 + y, 100, 200, 255)))
            raw.extend(bytes((40 + y, 110, 210, 0)))
            filtered = bytearray()
            for i, value in enumerate(raw):
                left = raw[i - bpp] if i >= bpp else 0
                up = previous[i]
                upper_left = previous[i - bpp] if i >= bpp else 0
                if filter_type == 0:
                    predictor = 0
                elif filter_type == 1:
                    predictor = left
                elif filter_type == 2:
                    predictor = up
                elif filter_type == 3:
                    predictor = (left + up) // 2
                else:
                    base = left + up - upper_left
                    distances = (abs(base - left), abs(base - up), abs(base - upper_left))
                    predictor = left if distances[0] <= distances[1] and distances[0] <= distances[2] else (
                        up if distances[1] <= distances[2] else upper_left
                    )
                filtered.append((value - predictor) & 0xFF)
            scanlines.append(bytes((filter_type,)) + bytes(filtered))
            previous = bytes(raw)

        ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
        png = (
            b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(b"".join(scanlines)))
            + chunk(b"IEND", b"")
        )
        diagnostics = inspect_png(png, width, height, "prop.filter-test")["alphaDiagnostics"]
        self.assertEqual(diagnostics["alphaBoundsPx"], [0, 0, 1, 5])
        self.assertEqual(diagnostics["visiblePixelCount"], 5)
        self.assertAlmostEqual(diagnostics["visiblePixelCoveragePct"], 50.0)

    def test_png_alpha_geometry_diagnostics_measure_bounds_and_center_offset(self):
        image = self.png_rgba_region(128, 128, (80, 10, 120, 40))
        info = inspect_png(image, 128, 128, "prop.offset-test")
        diagnostics = info["alphaDiagnostics"]
        self.assertEqual(diagnostics["alphaBoundsPx"], [80, 10, 120, 40])
        self.assertAlmostEqual(diagnostics["centerOffsetPx"][0], 36.0)
        self.assertAlmostEqual(diagnostics["centerOffsetPx"][1], -39.0)
        self.assertAlmostEqual(diagnostics["centerOffsetMagnitudePx"], 53.08, places=2)
        self.assertAlmostEqual(diagnostics["visiblePixelCoveragePct"], 7.324, places=3)
        self.assertAlmostEqual(diagnostics["alphaBoundsAreaPct"], 7.324, places=3)

    def test_svg_scripts_and_external_references_are_rejected(self):
        for svg in (
            b'<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>',
            b'<svg xmlns="http://www.w3.org/2000/svg"><image href="https://evil.invalid/x.png"/></svg>',
            b'<!DOCTYPE svg [<!ENTITY x SYSTEM "file:///etc/passwd">]><svg/>',
            b'<not-svg/>',
        ):
            with self.subTest(svg=svg), self.assertRaises(ValueError):
                inspect_svg(svg, "unsafe.asset")

    def test_invalid_png_content_is_rejected_before_staging(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            with zipfile.ZipFile(archive, "r") as src:
                entries = {name: src.read(name) for name in src.namelist()}
            png_name = next(name for name in entries if name.endswith(".png"))
            entries[png_name] = b"not-a-png"
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as dst:
                for name, data in entries.items():
                    dst.writestr(name, data)
            with self.assertRaisesRegex(ValueError, "PNG imzası"):
                build_manifest_and_files(archive)


    def test_webp_requires_real_image_chunk_and_checks_dimensions(self):
        payload = b"\x2f\x00\x00\x00\x00"
        chunk = b"VP8L" + struct.pack("<I", len(payload)) + payload + b"\x00"
        body = b"WEBP" + chunk
        webp = b"RIFF" + struct.pack("<I", len(body)) + body
        info = inspect_webp(webp, 1, 1, "webp.asset")
        self.assertEqual((info["width"], info["height"]), (1, 1))
        self.assertFalse(info["hasAlpha"])

        vp8x = bytes([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        header_only_chunk = b"VP8X" + struct.pack("<I", len(vp8x)) + vp8x
        header_only_body = b"WEBP" + header_only_chunk
        header_only = b"RIFF" + struct.pack("<I", len(header_only_body)) + header_only_body
        with self.assertRaisesRegex(ValueError, "görüntü chunk"):
            inspect_webp(header_only, 1, 1, "webp.header-only")

        with self.assertRaisesRegex(ValueError, "metadata ile uyuşmuyor"):
            inspect_webp(webp, 2, 1, "webp.bad-size")

    def test_svg_event_handler_attributes_are_rejected(self):
        svg = b'<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"/>'
        with self.assertRaisesRegex(ValueError, "olay işleyicisi"):
            inspect_svg(svg, "svg.event-handler")

    def test_png_pixel_budget_rejects_extreme_image_dimensions(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            with zipfile.ZipFile(archive, "r") as src:
                entries = {name: src.read(name) for name in src.namelist()}

            def chunk(kind: bytes, payload: bytes) -> bytes:
                crc = zlib.crc32(kind + payload) & 0xFFFFFFFF
                return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", crc)

            ihdr = struct.pack(">IIBBBBB", 8192, 8192, 8, 6, 0, 0, 0)
            huge_header_png = bytes((0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)) + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"")) + chunk(b"IEND", b"")
            for name in list(entries):
                if name.endswith(".json"):
                    doc = json.loads(entries[name])
                    if "assets" in doc:
                        doc["assets"][0]["widthPx"] = 8192
                        doc["assets"][0]["heightPx"] = 8192
                    entries[name] = json.dumps(doc, ensure_ascii=False).encode()
                elif name.endswith(".png"):
                    entries[name] = huge_header_png
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as dst:
                for name, data in entries.items():
                    dst.writestr(name, data)
            with self.assertRaisesRegex(ValueError, "piksel bütçesi"):
                build_manifest_and_files(archive)

    def test_duplicate_zip_members_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = self.make_archive(Path(tmp))
            with zipfile.ZipFile(archive, "a", zipfile.ZIP_DEFLATED) as dst:
                dst.writestr("duplicate.txt", "one")
                dst.writestr("duplicate.txt", "two")
            with self.assertRaisesRegex(ValueError, "yinelenen dosya yolu"):
                build_manifest_and_files(archive)

    def test_unsafe_paths_are_rejected(self):
        for value in ("../outside.png", "assets/../outside.png", "assets//file.png", "/root/file.png"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                safe_relative_path(value)


    def test_opaque_secret_key_uses_apikey_without_bearer_header(self):
        key = "sb_secret_example_random_value_checksum"
        headers = build_supabase_request_headers(key, "application/octet-stream")
        self.assertEqual(headers["apikey"], key)
        self.assertNotIn("Authorization", headers)
        self.assertEqual(headers["Content-Type"], "application/octet-stream")
        self.assertEqual(headers["Accept"], "application/json")

    def test_legacy_service_role_jwt_uses_apikey_and_bearer_headers(self):
        key = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIn0.signature"
        headers = build_supabase_request_headers(key)
        self.assertEqual(headers["apikey"], key)
        self.assertEqual(headers["Authorization"], f"Bearer {key}")

    def test_publishable_key_is_rejected_for_library_publish(self):
        with self.assertRaisesRegex(ValueError, "sb_publishable"):
            build_supabase_request_headers("sb_publishable_example_key")


if __name__ == "__main__":
    unittest.main()
