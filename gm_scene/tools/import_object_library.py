#!/usr/bin/env python3
"""Build and optionally publish a GM Masası scene-object asset library.

The source ZIP is read-only. The tool verifies package manifests and SHA-256
hashes, normalizes source metadata into Asset Manifest V1, stages PNG/SVG files,
and optionally uploads immutable, versioned objects to Supabase Storage before
publishing the manifest through the service-role-only RPC.
"""
from __future__ import annotations

import argparse
import base64
import binascii
import hashlib
import json
import os
import posixpath
import re
import sys
import struct
import zlib
import xml.etree.ElementTree as ET
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path, PurePosixPath
from typing import Any

BUCKET_DEFAULT = "gm-scene-assets"
ASSET_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$")
VERSION_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$")
PLACEMENT_TYPES = {"floor", "wall", "wall_mount", "water", "deck", "roof", "ceiling"}
LAYER_MAP = {
    "object": "fiziksel-nesne",
    "wall": "fiziksel-nesne",
    "foliage": "fiziksel-nesne",
    "environment": "fiziksel-nesne",
    "ground_object": "fiziksel-nesne",
    "ground_detail": "zemin-dekoru",
    "creature": "karakter-tokeni",
    "light": "ust-katman",
    "floorDecor": "zemin-dekoru",
    "zemin-dekoru": "zemin-dekoru",
    "fiziksel-nesne": "fiziksel-nesne",
    "yuzey-esyasi": "yuzey-esyasi",
    "karakter-tokeni": "karakter-tokeni",
    "ust-katman": "ust-katman",
}
MAX_ARCHIVE_BYTES = 128 * 1024 * 1024
MAX_ARCHIVE_UNCOMPRESSED_BYTES = 512 * 1024 * 1024
MAX_ARCHIVE_MEMBERS = 50000
MAX_COMPRESSION_RATIO = 200
MAX_FILE_BYTES = 6 * 1024 * 1024
MAX_METADATA_BYTES = 32 * 1024
MAX_DECODED_PIXELS = 16_777_216
MAX_DECODED_IMAGE_BYTES = 128 * 1024 * 1024

# Explicit compatibility profile for the seven v3.1 batches whose historical
# manifests omitted placementType. Unknown legacy IDs still fail closed to floor
# with a report warning; only these known generator namespaces are inferred.
LEGACY_V31_PLACEMENT_PREFIXES = {
    "gm.ship.": "deck",
    "gm.manor.": "floor",
    "gm.tundra.": "floor",
    "gm.ruins.": "floor",
    "gm.undercroft.": "floor",
    "gm.cult_sanctum.": "floor",
    "gm.desert.": "floor",
}
LEGACY_V31_PLACEMENT_OVERRIDES = {
    "gm.ship.hanging_lantern_bracket": "wall_mount",
    "gm.ship.porthole_frame": "wall",
    "gm.ship.storm_shutter_pair": "wall",
    "gm.manor.tapestry_panel": "wall",
    "gm.manor.chandelier_floor_unit": "ceiling",
    "gm.undercroft.barred_iron_cell_gate": "wall",
    "gm.undercroft.reinforced_cell_door": "wall",
    "gm.undercroft.iron_manacles_pair": "wall_mount",
    "gm.undercroft.wall_shackle_ring": "wall_mount",
    "gm.undercroft.bone_rack_wall_panel": "wall",
    "gm.undercroft.wall_torch_bracket": "wall_mount",
    "gm.undercroft.sluice_pipe_valve": "wall_mount",
    "gm.cult_sanctum.secret_door_gear_plate": "wall_mount",
    "gm.cult_sanctum.concealed_wall_latch": "wall_mount",
    "gm.cult_sanctum.false_bookcase_trigger": "wall_mount",
    "gm.cult_sanctum.votive_niche_lantern": "wall_mount",
    "gm.tundra.hanging_ice_pillar": "ceiling",
    "gm.ruins.lion_mask_spout": "wall",
    "gm.ruins.relief_slab": "wall",
    "gm.ruins.serpent_guardian_relief": "wall",
    "gm.ruins.stone_shield_emblem": "wall",
    "gm.ruins.sun_god_relief_fragment": "wall",
}


def fail(message: str) -> None:
    raise ValueError(message)


def safe_relative_path(value: Any, *, suffix: str | None = None) -> str:
    if not isinstance(value, str) or not value or len(value) > 240:
        fail(f"Güvenli göreli dosya yolu bekleniyor: {value!r}")
    path = PurePosixPath(value)
    raw_parts = value.split("/")
    if path.is_absolute() or "\\" in value or any(part in ("", ".", "..") for part in raw_parts):
        fail(f"Güvenli olmayan dosya yolu: {value!r}")
    if not re.fullmatch(r"[A-Za-z0-9._/-]+", value):
        fail(f"Dosya yolunda desteklenmeyen karakter var: {value!r}")
    if suffix and path.suffix.lower() != suffix.lower():
        fail(f"Dosya uzantısı {suffix} olmalı: {value!r}")
    return value


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def source_format(asset: dict[str, Any]) -> str:
    """Normalize legacy package format labels without changing source metadata."""
    value = str(asset.get("format", "")).lower()
    return "png" if value == "png+svg" else value


def source_svg_file(asset: dict[str, Any]) -> Any:
    """Accept the historical 'source' field as the SVG sourceFile alias."""
    return asset.get("sourceFile") or asset.get("source")


def source_hash(asset: dict[str, Any], kind: str) -> Any:
    """Read both current flat SHA fields and historical nested sha256 objects."""
    field = "sha256Png" if kind == "png" else "sha256Svg"
    explicit = asset.get(field)
    if explicit is not None:
        return explicit
    legacy = asset.get("sha256")
    if isinstance(legacy, dict):
        return legacy.get(kind)
    if kind == "png" and isinstance(legacy, str):
        return legacy
    return None


def normalize_legacy_placement(asset_id: str, source: dict[str, Any]) -> tuple[str, str | None]:
    """Resolve omitted placementType only for known v3.1 asset namespaces."""
    value = source.get("placementType")
    if value is not None:
        return ("floor" if value == "ground" else value), ("ground-alias" if value == "ground" else None)
    if asset_id in LEGACY_V31_PLACEMENT_OVERRIDES:
        return LEGACY_V31_PLACEMENT_OVERRIDES[asset_id], "v3.1-explicit-asset-override"
    for prefix, placement in LEGACY_V31_PLACEMENT_PREFIXES.items():
        if asset_id.startswith(prefix):
            return placement, f"v3.1-family-default:{prefix}"
    return "floor", "unprofiled-legacy-floor-fallback"


def normalize_visual_footprint(source: dict[str, Any], footprint_w: float, footprint_h: float) -> tuple[float, float, str | None]:
    """Fill absent visual bounds with the exact geometry the renderer already falls back to."""
    raw_w, raw_h = source.get("visualFootprintW"), source.get("visualFootprintH")
    visual_w = float(footprint_w if raw_w is None else raw_w)
    visual_h = float(footprint_h if raw_h is None else raw_h)
    if not (0 < visual_w <= 60 and 0 < visual_h <= 44):
        fail(f"visualFootprintW/H geçersiz: {source.get('assetId', 'unknown')}")
    provenance = "visual-footprint-equals-physical-footprint" if raw_w is None or raw_h is None else None
    return visual_w, visual_h, provenance


def archive_json(archive: zipfile.ZipFile, member: str) -> dict[str, Any]:
    try:
        value = json.loads(archive.read(member).decode("utf-8"))
    except KeyError as exc:
        fail(f"ZIP içinde manifest bulunamadı: {member}")
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        fail(f"Manifest JSON olarak okunamadı ({member}): {exc}")
    if not isinstance(value, dict):
        fail(f"Manifest kökü nesne olmalı: {member}")
    return value


def archive_member(root: str, relative: str) -> str:
    safe_relative_path(relative)
    name = posixpath.join(root, relative) if root else relative
    if name.startswith("/") or any(part == ".." for part in PurePosixPath(name).parts):
        fail(f"ZIP yolu kök dışına çıkıyor: {name}")
    return name


def anchor_xy(value: Any) -> dict[str, float]:
    # Canonical pivot aliases used by older hand-authored object batches.
    named_anchors = {
        "center": {"x": 0.5, "y": 0.5},
        "bottom-center": {"x": 0.5, "y": 1.0},
        "top-center": {"x": 0.5, "y": 0.0},
    }
    if isinstance(value, str) and value in named_anchors:
        return dict(named_anchors[value])
    if isinstance(value, dict):
        x, y = value.get("x"), value.get("y")
        if isinstance(x, (int, float)) and isinstance(y, (int, float)) and 0 <= x <= 1 and 0 <= y <= 1:
            return {"x": float(x), "y": float(y)}
    fail(f"Desteklenmeyen anchor tanımı: {value!r}")


def normalize_gameplay_properties(source: Any) -> dict[str, Any]:
    if not isinstance(source, dict):
        fail("gameplayProperties nesne olmalı")
    result: dict[str, Any] = {}
    for key in ("blocksMovement", "blocksVision", "interactable", "walkable", "supportsItems"):
        value = source.get(key)
        if value is not None:
            if not isinstance(value, bool):
                fail(f"{key} boolean olmalı")
            result[key] = value

    cover = source.get("providesCover")
    if isinstance(cover, bool):
        result["providesCover"] = cover
    elif isinstance(cover, str):
        if cover not in {"none", "half", "three-quarters", "full"}:
            fail(f"Tanınmayan providesCover değeri: {cover}")
        result["providesCover"] = cover != "none"
        result["coverLevel"] = cover

    collision = source.get("collisionFootprint")
    if collision is not None:
        if not isinstance(collision, dict) or set(collision) != {"x", "y", "w", "h"}:
            fail("collisionFootprint x/y/w/h alanlarını içermeli")
        if not all(isinstance(collision[k], (int, float)) for k in ("x", "y", "w", "h")):
            fail("collisionFootprint değerleri sayısal olmalı")
        result["collisionFootprint"] = {k: float(collision[k]) for k in ("x", "y", "w", "h")}
    return result



def inspect_png(data: bytes, expected_width: int, expected_height: int, asset_id: str) -> dict[str, Any]:
    signature = b"\x89PNG\r\n\x1a\n"
    if not data.startswith(signature) or len(data) < 45:
        fail(f"Geçerli PNG imzası/başlığı yok: {asset_id}")
    offset, width, height = 8, None, None
    saw_ihdr = saw_idat = saw_iend = has_alpha = False
    idat_parts: list[bytes] = []
    while offset + 12 <= len(data):
        length = struct.unpack(">I", data[offset:offset + 4])[0]
        kind = data[offset + 4:offset + 8]
        end = offset + 12 + length
        if end > len(data):
            fail(f"PNG chunk sınırı bozuk: {asset_id}")
        payload = data[offset + 8:offset + 8 + length]
        expected_crc = struct.unpack(">I", data[offset + 8 + length:end])[0]
        if (zlib.crc32(kind + payload) & 0xFFFFFFFF) != expected_crc:
            fail(f"PNG CRC doğrulaması başarısız: {asset_id}")
        if not saw_ihdr:
            if kind != b"IHDR" or length != 13:
                fail(f"PNG ilk chunk IHDR değil: {asset_id}")
            width, height, depth, color_type, compression, filtering, interlace = struct.unpack(">IIBBBBB", payload)
            allowed_depths = {0: (1, 2, 4, 8, 16), 2: (8, 16), 3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}
            channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
            if width < 1 or height < 1 or depth not in allowed_depths.get(color_type, ()) or width * height > MAX_DECODED_PIXELS:
                fail(f"PNG IHDR alanları veya piksel bütçesi geçersiz: {asset_id}")
            if compression != 0 or filtering != 0 or interlace not in (0, 1):
                fail(f"PNG kodlama yöntemi desteklenmiyor: {asset_id}")
            row_bytes = (width * channels[color_type] * depth + 7) // 8
            decoded_budget = (row_bytes + 1) * height + (7 * height if interlace else 0)
            if decoded_budget > MAX_DECODED_IMAGE_BYTES:
                fail(f"PNG açılmış piksel verisi bellek sınırını aşıyor: {asset_id}")
            has_alpha = color_type in (4, 6)
            saw_ihdr = True
        elif kind == b"tRNS":
            has_alpha = True
        elif kind == b"IDAT":
            saw_idat = True
            idat_parts.append(payload)
        elif kind == b"IEND":
            if length != 0:
                fail(f"PNG IEND chunk geçersiz: {asset_id}")
            saw_iend = True
            offset = end
            break
        offset = end
    if not (saw_ihdr and saw_idat and saw_iend) or offset != len(data):
        fail(f"PNG chunk akışı tamamlanmamış veya sonunda fazla veri var: {asset_id}")
    if (width, height) != (expected_width, expected_height):
        fail(f"PNG gerçek boyutu metadata ile uyuşmuyor: {asset_id} ({width}x{height} != {expected_width}x{expected_height})")
    try:
        decoder = zlib.decompressobj()
        decoded = decoder.decompress(b"".join(idat_parts), decoded_budget + 1)
        if len(decoded) > decoded_budget or decoder.unconsumed_tail:
            fail(f"PNG açılmış piksel verisi bellek sınırını aşıyor: {asset_id}")
        decoded += decoder.flush()
        if not decoder.eof or decoder.unused_data or len(decoded) > decoded_budget:
            fail(f"PNG IDAT akışı tamamlanmamış veya sınırı aşıyor: {asset_id}")
        if not interlace and len(decoded) != decoded_budget:
            fail(f"PNG satır verisi gerçek boyutlarla uyuşmuyor: {asset_id}")
    except zlib.error as exc:
        fail(f"PNG piksel verisi çözülemiyor: {asset_id}: {exc}")

    # Review-only visible-alpha geometry. The source library uses RGBA8 PNGs;
    # unsupported PNG encodings still pass the existing structural checks.
    alpha_diagnostics = None
    if color_type == 6 and depth == 8 and interlace == 0:
        bytes_per_pixel = 4
        previous = bytearray(row_bytes)
        min_x, min_y, max_x, max_y = width, height, -1, -1
        visible_pixels = 0

        def paeth_predictor(left: int, up: int, upper_left: int) -> int:
            base = left + up - upper_left
            distances = (abs(base - left), abs(base - up), abs(base - upper_left))
            return left if distances[0] <= distances[1] and distances[0] <= distances[2] else (
                up if distances[1] <= distances[2] else upper_left
            )

        for y in range(height):
            row_start = y * (row_bytes + 1)
            filter_type = decoded[row_start]
            row = bytearray(decoded[row_start + 1:row_start + 1 + row_bytes])
            if filter_type not in (0, 1, 2, 3, 4):
                fail(f"PNG satır filtresi geçersiz: {asset_id}")
            for i in range(row_bytes):
                left = row[i - bytes_per_pixel] if i >= bytes_per_pixel else 0
                up = previous[i]
                upper_left = previous[i - bytes_per_pixel] if i >= bytes_per_pixel else 0
                if filter_type == 0:
                    predictor = 0
                elif filter_type == 1:
                    predictor = left
                elif filter_type == 2:
                    predictor = up
                elif filter_type == 3:
                    predictor = (left + up) // 2
                else:
                    predictor = paeth_predictor(left, up, upper_left)
                row[i] = (row[i] + predictor) & 0xFF
            for x in range(width):
                if row[x * bytes_per_pixel + 3] >= 96:
                    visible_pixels += 1
                    min_x, min_y = min(min_x, x), min(min_y, y)
                    max_x, max_y = max(max_x, x), max(max_y, y)
            previous = row

        if visible_pixels:
            bounds = [min_x, min_y, max_x + 1, max_y + 1]
            visible_width_px, visible_height_px = max_x + 1 - min_x, max_y + 1 - min_y
            center_x, center_y = (min_x + max_x + 1) / 2, (min_y + max_y + 1) / 2
            center_offset_x, center_offset_y = center_x - width / 2, center_y - height / 2
            center_offset_magnitude = (center_offset_x ** 2 + center_offset_y ** 2) ** 0.5
            visible_width_pct = visible_width_px / width * 100
            visible_height_pct = visible_height_px / height * 100
            bounds_area_pct = visible_width_px * visible_height_px / (width * height) * 100
        else:
            bounds = None
            visible_width_px = visible_height_px = 0
            center_x = center_y = center_offset_x = center_offset_y = center_offset_magnitude = None
            visible_width_pct = visible_height_pct = bounds_area_pct = 0.0

        alpha_diagnostics = {
            "threshold": 96,
            "alphaBoundsPx": bounds,
            "visibleWidthPx": visible_width_px,
            "visibleHeightPx": visible_height_px,
            "visibleCenterPx": [center_x, center_y] if center_x is not None else None,
            "centerOffsetPx": [center_offset_x, center_offset_y] if center_offset_x is not None else None,
            "visiblePixelCount": visible_pixels,
            "visiblePixelCoveragePct": visible_pixels / (width * height) * 100,
            "alphaBoundsAreaPct": bounds_area_pct,
            "visibleWidthPct": visible_width_pct,
            "visibleHeightPct": visible_height_pct,
            "centerOffsetMagnitudePx": center_offset_magnitude,
        }

    return {"width": width, "height": height, "hasAlpha": has_alpha, "alphaDiagnostics": alpha_diagnostics}


def inspect_webp(data: bytes, expected_width: int, expected_height: int, asset_id: str) -> dict[str, Any]:
    if len(data) < 26 or data[:4] != b"RIFF" or data[8:12] != b"WEBP":
        fail(f"Geçerli WebP RIFF imzası yok: {asset_id}")
    declared = struct.unpack("<I", data[4:8])[0]
    if declared != len(data) - 8:
        fail(f"WebP RIFF uzunluğu uyuşmuyor: {asset_id}")
    offset, width, height, alpha, image_chunk = 12, None, None, False, False
    while offset + 8 <= len(data):
        kind = data[offset:offset + 4]
        length = struct.unpack("<I", data[offset + 4:offset + 8])[0]
        start, end = offset + 8, offset + 8 + length
        if end > len(data):
            fail(f"WebP chunk sınırı bozuk: {asset_id}")
        payload = data[start:end]
        if kind == b"VP8X":
            if length < 10:
                fail(f"WebP VP8X chunk kısa: {asset_id}")
            alpha = bool(payload[0] & 0x10)
            width = 1 + int.from_bytes(payload[4:7], "little")
            height = 1 + int.from_bytes(payload[7:10], "little")
        elif kind == b"VP8L":
            if length < 5 or payload[0] != 0x2F:
                fail(f"WebP VP8L başlığı geçersiz: {asset_id}")
            b1, b2, b3, b4 = payload[1:5]
            width = 1 + b1 + ((b2 & 0x3F) << 8)
            height = 1 + (b2 >> 6) + (b3 << 2) + ((b4 & 0x0F) << 10)
            alpha = alpha or bool((b4 >> 4) & 1)
            image_chunk = True
        elif kind == b"VP8 ":
            if length < 10 or payload[3:6] != b"\x9d\x01\x2a":
                fail(f"WebP VP8 başlığı geçersiz: {asset_id}")
            width = struct.unpack("<H", payload[6:8])[0] & 0x3FFF
            height = struct.unpack("<H", payload[8:10])[0] & 0x3FFF
            image_chunk = True
        offset = end + (length & 1)
    if offset != len(data) or not image_chunk or width is None or height is None:
        fail(f"WebP görüntü chunk'ı eksik veya akış bozuk: {asset_id}")
    if (width, height) != (expected_width, expected_height):
        fail(f"WebP gerçek boyutu metadata ile uyuşmuyor: {asset_id} ({width}x{height} != {expected_width}x{expected_height})")
    return {"width": width, "height": height, "hasAlpha": alpha}


def inspect_svg(data: bytes, asset_id: str) -> dict[str, Any]:
    if not data or b"<!DOCTYPE" in data.upper() or b"<!ENTITY" in data.upper():
        fail(f"SVG boş veya DTD/entity içeriyor: {asset_id}")
    try:
        root = ET.fromstring(data)
    except ET.ParseError as exc:
        fail(f"SVG XML olarak okunamıyor: {asset_id}: {exc}")
    local = root.tag.rsplit("}", 1)[-1].lower()
    if local != "svg":
        fail(f"SVG kök elemanı svg değil: {asset_id}")
    blocked = {"script", "foreignobject", "iframe", "object", "embed"}
    embedded_png_hashes: list[str] = []
    for node in root.iter():
        tag = node.tag.rsplit("}", 1)[-1].lower() if isinstance(node.tag, str) else ""
        if tag in blocked:
            fail(f"Güvensiz SVG öğesi ({tag}): {asset_id}")
        for key, value in node.attrib.items():
            attr = key.rsplit("}", 1)[-1].lower()
            raw = str(value).strip()
            if attr.startswith("on"):
                fail(f"SVG olay işleyicisi özniteliği yasak: {asset_id}/{attr}")
            if attr == "href" and raw and not raw.startswith("#"):
                # Some older packs preserve the original PNG inside an SVG
                # wrapper. Permit only a bounded, valid PNG data URI; external
                # URLs, SVG data URIs, and every other non-fragment reference
                # remain prohibited.
                prefix = "data:image/png;base64,"
                if not raw.startswith(prefix):
                    fail(f"SVG dış kaynak bağlantısı yasak: {asset_id}")
                encoded = raw[len(prefix):]
                if not encoded or len(encoded) > ((MAX_FILE_BYTES + 2) // 3) * 4:
                    fail(f"SVG gömülü PNG boyutu geçersiz: {asset_id}")
                try:
                    embedded_png = base64.b64decode(encoded, validate=True)
                except (binascii.Error, ValueError) as exc:
                    fail(f"SVG gömülü PNG base64 verisi geçersiz: {asset_id}: {exc}")
                if len(embedded_png) > MAX_FILE_BYTES or len(embedded_png) < 24:
                    fail(f"SVG gömülü PNG boyutu sınırı aşıldı: {asset_id}")
                if not embedded_png.startswith(b"\x89PNG\r\n\x1a\n"):
                    fail(f"SVG gömülü veri PNG değil: {asset_id}")
                embedded_width, embedded_height = struct.unpack(">II", embedded_png[16:24])
                inspect_png(embedded_png, embedded_width, embedded_height, asset_id + "/embedded-png")
                embedded_png_hashes.append(sha256(embedded_png))
            lowered = raw.lower().replace(" ", "")
            if "javascript:" in lowered or "@import" in lowered:
                fail(f"SVG içinde çalıştırılabilir/dış CSS yasak: {asset_id}")
            if "url(" in lowered:
                for target in re.findall(r"url\((.*?)\)", lowered):
                    if not target.strip("'\"").startswith("#"):
                        fail(f"SVG dış paint/resource bağlantısı yasak: {asset_id}")
        if tag == "style" and node.text:
            css = node.text.lower().replace(" ", "")
            if "@import" in css or "javascript:" in css:
                fail(f"SVG style içinde dış/çalıştırılabilir CSS yasak: {asset_id}")
            for target in re.findall(r"url\((.*?)\)", css):
                if not target.strip("'\"").startswith("#"):
                    fail(f"SVG style içinde dış kaynak yasak: {asset_id}")
    return {
        "isSvg": True,
        "hasAlpha": True,
        "embeddedPngSha256": embedded_png_hashes,
    }


def inspect_asset_bytes(data: bytes, fmt: str, width: int, height: int, asset_id: str) -> dict[str, Any]:
    if not data or len(data) > MAX_FILE_BYTES:
        fail(f"Asset dosya boyutu 1..6 MiB aralığında olmalı: {asset_id}")
    if fmt == "png":
        return inspect_png(data, width, height, asset_id)
    if fmt == "webp":
        return inspect_webp(data, width, height, asset_id)
    if fmt == "svg":
        return inspect_svg(data, asset_id)
    fail(f"Desteklenmeyen görsel biçimi: {asset_id}.{fmt}")


def build_manifest_and_files(zip_path: Path) -> tuple[dict[str, Any], dict[str, bytes], dict[str, Any]]:
    if zip_path.stat().st_size > MAX_ARCHIVE_BYTES:
        fail(f"Kaynak ZIP çok büyük: {zip_path.stat().st_size} bayt")
    with zipfile.ZipFile(zip_path) as archive:
        infos = archive.infolist()
        if len(infos) > MAX_ARCHIVE_MEMBERS:
            fail(f"ZIP dosya girdisi sınırını aşıyor: {len(infos)}")
        member_names = [info.filename for info in infos]
        if len(member_names) != len(set(member_names)):
            fail("ZIP içinde yinelenen dosya yolu var")
        expanded_bytes = sum(info.file_size for info in infos if not info.is_dir())
        if expanded_bytes > MAX_ARCHIVE_UNCOMPRESSED_BYTES:
            fail(f"ZIP açılmış toplam veri sınırını aşıyor: {expanded_bytes} bayt")
        for info in infos:
            if info.is_dir():
                continue
            mode = (info.external_attr >> 16) & 0o170000
            if mode == 0o120000:
                fail(f"ZIP sembolik bağlantı içeremez: {info.filename}")
            if info.file_size > 0 and info.compress_size == 0:
                fail(f"ZIP sıkıştırma bilgisi geçersiz: {info.filename}")
            if info.compress_size > 0 and info.file_size / info.compress_size > MAX_COMPRESSION_RATIO:
                fail(f"ZIP sıkıştırma oranı güvenlik sınırını aşıyor: {info.filename}")
            safe_relative_path(info.filename)
        names = set(member_names)
        masters = [n for n in names if PurePosixPath(n).name == "MASTER_MANIFEST.json"]
        if len(masters) != 1:
            fail(f"ZIP içinde tek bir MASTER_MANIFEST.json bekleniyor; bulunan: {len(masters)}")
        master_path = masters[0]
        root = posixpath.dirname(master_path)
        master = archive_json(archive, master_path)
        packages = master.get("packages")
        source_assets = master.get("assets")
        if not isinstance(packages, list) or not isinstance(source_assets, list):
            fail("Master manifest packages[] ve assets[] içermeli")
        if int(master.get("packageCount", -1)) != len(packages):
            fail("Master manifest packageCount ile packages[] sayısı uyuşmuyor")
        if int(master.get("assetCount", -1)) != len(source_assets):
            fail("Master manifest assetCount ile assets[] sayısı uyuşmuyor")
        if len(source_assets) > 5000:
            fail("Asset sayısı motor sınırını aşıyor")

        package_by_asset: dict[str, tuple[dict[str, Any], dict[str, Any], str]] = {}
        package_reports = []
        for package in packages:
            if not isinstance(package, dict):
                fail("Paket tanımı nesne olmalı")
            manifest_rel = safe_relative_path(package.get("path"))
            manifest_path = archive_member(root, manifest_rel)
            package_manifest = archive_json(archive, manifest_path)
            package_id = package_manifest.get("packageId") or package.get("packageId")
            package_root = posixpath.dirname(manifest_path)
            entries = package_manifest.get("assets")
            if not isinstance(entries, list):
                fail(f"Paket assets[] içermiyor: {manifest_path}")
            declared = package_manifest.get("assetCount")
            if declared is not None and int(declared) != len(entries):
                fail(f"Paket assetCount uyuşmuyor: {package_id}")
            if package.get("assetCount") is not None and int(package["assetCount"]) != len(entries):
                fail(f"Master/paket assetCount uyuşmuyor: {package_id}")
            for entry in entries:
                if not isinstance(entry, dict):
                    fail(f"Paket asset kaydı nesne değil: {package_id}")
                asset_id = str(entry.get("assetId", ""))
                if not ASSET_ID_RE.fullmatch(asset_id):
                    fail(f"Geçersiz assetId: {asset_id!r}")
                if asset_id in package_by_asset:
                    fail(f"Asset birden fazla pakette tanımlı: {asset_id}")
                package_by_asset[asset_id] = (entry, package_manifest, package_root)
            package_reports.append({
                "packageId": package_id,
                "assetCount": len(entries),
                "manifest": manifest_rel,
            })

        if len(package_by_asset) != len(source_assets):
            fail(
                "Master manifest ile paket manifestleri aynı sayıda farklı asset içermiyor "
                f"(master={len(source_assets)}, paketler={len(package_by_asset)})"
            )

        normalized: list[dict[str, Any]] = []
        staged_files: dict[str, bytes] = {}
        warnings: list[dict[str, str]] = []
        normalizations: list[dict[str, str]] = []
        visual_review_candidates: list[dict[str, Any]] = []
        png_visual_analysed = 0
        source_qa_compared_count = 0
        source_qa_mismatch_count = 0
        seen_versions: set[tuple[str, str]] = set()
        for source in source_assets:
            if not isinstance(source, dict):
                fail("Master asset kaydı nesne olmalı")
            asset_id = str(source.get("assetId", ""))
            version = str(source.get("version", ""))
            if not ASSET_ID_RE.fullmatch(asset_id) or not VERSION_RE.fullmatch(version):
                fail(f"Geçersiz assetId/version: {asset_id}@{version}")
            identity = (asset_id, version)
            if identity in seen_versions:
                fail(f"Yinelenen asset sürümü: {asset_id}@{version}")
            seen_versions.add(identity)
            if asset_id not in package_by_asset:
                fail(f"Asset paket manifestinde bulunamadı: {asset_id}")
            package_entry, package_manifest, package_root = package_by_asset[asset_id]
            if str(package_entry.get("version")) != version:
                fail(f"Master/paket asset sürümü uyuşmuyor: {asset_id}")
            if package_entry.get("file") != source.get("file"):
                fail(f"Master/paket metadata uyuşmazlığı: {asset_id}.file")
            if source_svg_file(package_entry) != source_svg_file(source):
                fail(f"Master/paket metadata uyuşmazlığı: {asset_id}.sourceFile")
            if source_format(package_entry) != source_format(source):
                fail(f"Master/paket metadata uyuşmazlığı: {asset_id}.format")
            for hash_kind in ("png", "svg"):
                if source_hash(package_entry, hash_kind) != source_hash(source, hash_kind):
                    fail(f"Master/paket metadata uyuşmazlığı: {asset_id}.sha256{hash_kind.title()}")

            fmt = source_format(source)
            if fmt not in {"png", "webp", "svg"}:
                fail(f"Desteklenmeyen görsel formatı: {asset_id}.{fmt}")
            source_file = source_svg_file(source)
            source_fmt = str(source.get("sourceFormat", "svg")).lower()
            if source_file is not None and source_fmt != "svg":
                fail(f"Kaynak SVG formatı bekleniyordu: {asset_id}")

            source_rel = safe_relative_path(source.get("file"), suffix=f".{fmt}")
            archive_png_path = archive_member(package_root, source_rel)
            try:
                image_bytes = archive.read(archive_png_path)
            except KeyError:
                fail(f"Asset görsel dosyası ZIP içinde yok: {archive_png_path}")
            width, height = source.get("widthPx"), source.get("heightPx")
            if not isinstance(width, int) or not isinstance(height, int) or not 1 <= width <= 8192 or not 1 <= height <= 8192:
                fail(f"Asset piksel ölçüleri geçersiz: {asset_id}")
            image_info = inspect_asset_bytes(image_bytes, fmt, width, height, asset_id)
            alpha_diagnostics = image_info.get("alphaDiagnostics") if fmt == "png" else None
            if alpha_diagnostics is not None:
                png_visual_analysed += 1
                review_reasons = []
                center_offset_magnitude = alpha_diagnostics.get("centerOffsetMagnitudePx")
                if center_offset_magnitude is not None and center_offset_magnitude > 32:
                    review_reasons.append("alpha-center-offset-over-32px")
                if alpha_diagnostics.get("visiblePixelCoveragePct", 0) < 5:
                    review_reasons.append("visible-alpha-pixels-under-5-percent")

                source_qa = source.get("qaMetrics")
                qa_mismatch_fields: list[str] = []
                if isinstance(source_qa, dict) and source_qa.get("alphaBoundsPx") is not None:
                    source_qa_compared_count += 1
                    if source_qa.get("alphaThreshold", 96) == alpha_diagnostics["threshold"]:
                        if source_qa.get("alphaBoundsPx") != alpha_diagnostics.get("alphaBoundsPx"):
                            qa_mismatch_fields.append("alphaBoundsPx")
                        for field in ("visibleWidthPx", "visibleHeightPx"):
                            if field in source_qa and abs(float(source_qa[field]) - float(alpha_diagnostics[field])) > 0.51:
                                qa_mismatch_fields.append(field)
                        for field in ("visibleCenterPx", "centerDeviationPx"):
                            current_pair = (
                                alpha_diagnostics.get("visibleCenterPx") if field == "visibleCenterPx"
                                else alpha_diagnostics.get("centerOffsetPx")
                            )
                            source_pair = source_qa.get(field)
                            if (
                                current_pair is not None and isinstance(source_pair, list) and len(source_pair) == 2
                                and any(abs(float(source_pair[i]) - float(current_pair[i])) > 0.51 for i in range(2))
                            ):
                                qa_mismatch_fields.append(field)
                        if "visibleCoveragePct" in source_qa and abs(
                            float(source_qa["visibleCoveragePct"]) - float(alpha_diagnostics["alphaBoundsAreaPct"])
                        ) > 0.05:
                            qa_mismatch_fields.append("visibleCoveragePct")
                    if qa_mismatch_fields:
                        source_qa_mismatch_count += 1
                        review_reasons.append("source-qa-metrics-stale")
                if review_reasons:
                    review_placement, _ = normalize_legacy_placement(asset_id, source)
                    visual_review_candidates.append({
                        "assetId": asset_id,
                        "name": str(source.get("name") or asset_id),
                        "placementType": review_placement,
                        "alphaBoundsPx": alpha_diagnostics.get("alphaBoundsPx"),
                        "visiblePixelCoveragePct": alpha_diagnostics.get("visiblePixelCoveragePct"),
                        "alphaBoundsAreaPct": alpha_diagnostics.get("alphaBoundsAreaPct"),
                        "centerOffsetMagnitudePx": center_offset_magnitude,
                        "centerOffsetPx": alpha_diagnostics.get("centerOffsetPx"),
                        "qaMismatchFields": qa_mismatch_fields,
                        "reasons": review_reasons,
                    })
            expected_png = source_hash(source, "png")
            if expected_png is not None:
                if not isinstance(expected_png, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", expected_png):
                    fail(f"Asset SHA-256 biçimi geçersiz: {asset_id}")
                if sha256(image_bytes).lower() != expected_png.lower():
                    fail(f"Asset SHA-256 uyuşmazlığı: {asset_id}")
            if fmt in {"png", "webp"} and not image_info.get("hasAlpha"):
                warnings.append({"assetId": asset_id, "code": "opaque-raster", "message": "Raster görselde alfa kanalı görünmüyor."})

            storage_file = f"assets/{asset_id}/{version}.{fmt}"
            if storage_file in staged_files:
                fail(f"Storage yolu çakışması: {storage_file}")
            staged_files[storage_file] = image_bytes

            storage_source = None
            if source_file is None:
                fail(f"Her obje için özgün SVG sourceFile zorunlu: {asset_id}")
            if source_file is not None:
                source_rel = safe_relative_path(source_file, suffix=".svg")
                archive_svg_path = archive_member(package_root, source_rel)
                try:
                    svg_bytes = archive.read(archive_svg_path)
                except KeyError:
                    fail(f"Kaynak SVG ZIP içinde yok: {archive_svg_path}")
                if not svg_bytes or len(svg_bytes) > MAX_FILE_BYTES:
                    fail(f"Kaynak SVG boyutu 1..6 MiB aralığında olmalı: {asset_id}")
                svg_info = inspect_svg(svg_bytes, asset_id)
                embedded_hashes = svg_info.get("embeddedPngSha256", [])
                if embedded_hashes:
                    if any(value != sha256(image_bytes) for value in embedded_hashes):
                        fail(f"SVG içindeki gömülü PNG ana görselle uyuşmuyor: {asset_id}")
                    warnings.append({
                        "assetId": asset_id,
                        "code": "embedded-raster-svg",
                        "message": "SVG kaynak dosyası gömülü PNG sarmalayıcısıdır; korunur ancak düzenlenebilir vektör path'leri içermez.",
                    })
                expected_svg = source_hash(source, "svg")
                if expected_svg is not None:
                    if not isinstance(expected_svg, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", expected_svg):
                        fail(f"Kaynak SVG SHA-256 biçimi geçersiz: {asset_id}")
                    if sha256(svg_bytes).lower() != expected_svg.lower():
                        fail(f"SVG SHA-256 uyuşmazlığı: {asset_id}")
                storage_source = f"source/{asset_id}/{version}.svg"
                if storage_source in staged_files:
                    fail(f"Storage yolu çakışması: {storage_source}")
                staged_files[storage_source] = svg_bytes

            variants_source = source.get("variants", [])
            if not isinstance(variants_source, list) or len(variants_source) > 64:
                fail(f"variants[] geçersiz: {asset_id}")
            state_options: list[str] = []
            image_variants: list[dict[str, str]] = []
            if all(isinstance(v, str) for v in variants_source):
                # A single "default" entry is a sentinel, not a user-selectable state.
                state_options = [] if variants_source == ["default"] else variants_source[:]
            elif all(isinstance(v, dict) for v in variants_source):
                ids = set()
                for variant in variants_source:
                    variant_id = str(variant.get("id", ""))
                    if not ASSET_ID_RE.fullmatch(variant_id) or variant_id in ids:
                        fail(f"Varyant kimliği geçersiz/tekrarlı: {asset_id}/{variant_id}")
                    ids.add(variant_id)
                    variant_fmt = str(variant.get("format", fmt)).lower()
                    if variant_fmt not in {"png", "webp", "svg"}:
                        fail(f"Varyant biçimi geçersiz: {asset_id}/{variant_id}")
                    rel = safe_relative_path(variant.get("file"), suffix=f".{variant_fmt}")
                    member = archive_member(package_root, rel)
                    try:
                        variant_bytes = archive.read(member)
                    except KeyError:
                        fail(f"Varyant dosyası ZIP içinde yok: {member}")
                    variant_info = inspect_asset_bytes(variant_bytes, variant_fmt, width, height, asset_id + "/" + variant_id)
                    variant_hash = variant.get("sha256")
                    if variant_hash is not None:
                        if not isinstance(variant_hash, str) or not re.fullmatch(r"[0-9a-fA-F]{64}", variant_hash):
                            fail(f"Varyant SHA-256 biçimi geçersiz: {asset_id}/{variant_id}")
                        if sha256(variant_bytes).lower() != variant_hash.lower():
                            fail(f"Varyant SHA-256 uyuşmazlığı: {asset_id}/{variant_id}")
                    if variant_fmt in {"png", "webp"} and not variant_info.get("hasAlpha"):
                        warnings.append({"assetId": asset_id, "code": "opaque-variant", "message": f"{variant_id} varyantında alfa kanalı görünmüyor."})
                    variant_file = f"variants/{asset_id}/{version}/{variant_id}.{variant_fmt}"
                    staged_files[variant_file] = variant_bytes
                    image_variants.append({"id": variant_id, "file": variant_file, "format": variant_fmt})
            else:
                fail(f"variants[] string durumları veya dosyalı nesnelerden oluşmalı: {asset_id}")

            explicit_states = source.get("stateOptions")
            if explicit_states is not None:
                if not isinstance(explicit_states, list) or not all(isinstance(v, str) for v in explicit_states):
                    fail(f"stateOptions geçersiz: {asset_id}")
                state_options.extend(explicit_states)
            if len(set(state_options)) != len(state_options) or any(not ASSET_ID_RE.fullmatch(v) for v in state_options):
                fail(f"stateOptions tekrarlı veya geçersiz: {asset_id}")

            layer_source = source.get("renderLayer", "object")
            if layer_source not in LAYER_MAP:
                fail(f"Tanınmayan renderLayer: {asset_id}/{layer_source}")
            placement, placement_source = normalize_legacy_placement(asset_id, source)
            if placement not in PLACEMENT_TYPES:
                fail(f"Tanınmayan placementType: {asset_id}/{placement}")
            if placement_source is not None:
                normalizations.append({
                    "assetId": asset_id,
                    "code": "placement-type-normalized",
                    "message": placement_source,
                })
                if placement_source == "unprofiled-legacy-floor-fallback":
                    warnings.append({
                        "assetId": asset_id,
                        "code": "unprofiled-legacy-placement-defaulted-floor",
                        "message": "Bu asset v3.1 yerleşim profilinde tanımlı değil; floor varsayıldı ve manuel QA gerektiriyor.",
                    })
            allowed = source.get("allowedRotations")
            if allowed is not None:
                if (
                    not isinstance(allowed, list) or not allowed or len(allowed) > 360
                    or any(not isinstance(v, int) or not 0 <= v <= 359 for v in allowed)
                    or len(set(allowed)) != len(allowed)
                    or int(source.get("defaultRotation", 0)) not in allowed
                ):
                    fail(f"allowedRotations geçersiz: {asset_id}")

            width, height = source.get("widthPx"), source.get("heightPx")
            fw, fh = source.get("footprintW"), source.get("footprintH")
            if (
                not isinstance(width, int) or not isinstance(height, int)
                or not 1 <= width <= 8192 or not 1 <= height <= 8192
                or not isinstance(fw, (int, float)) or not 0 < fw <= 60
                or not isinstance(fh, (int, float)) or not 0 < fh <= 44
            ):
                fail(f"Asset ölçüleri geçersiz: {asset_id}")

            visual_w, visual_h, visual_source = normalize_visual_footprint(source, float(fw), float(fh))
            if visual_source is not None:
                normalizations.append({
                    "assetId": asset_id,
                    "code": "visual-footprint-normalized",
                    "message": visual_source,
                })

            gameplay = normalize_gameplay_properties(source.get("gameplayProperties", {}))
            metadata = {
                "library": {
                    "id": master.get("libraryId"),
                    "name": master.get("libraryName"),
                    "version": master.get("libraryVersion"),
                },
                "package": {
                    "id": package_manifest.get("packageId"),
                    "name": package_manifest.get("packageName"),
                    "version": package_manifest.get("packageVersion"),
                },
                "sourceAsset": source,
            }
            if len(json.dumps(metadata, ensure_ascii=False, separators=(",", ":")).encode("utf-8")) > MAX_METADATA_BYTES:
                fail(f"Kaynak metadata 32 KiB sınırını aşıyor: {asset_id}")

            asset: dict[str, Any] = {
                "assetId": asset_id,
                "version": version,
                "name": str(source.get("name") or asset_id),
                "category": str(source.get("category") or "diger"),
                "file": storage_file,
                "format": fmt,
                "widthPx": width,
                "heightPx": height,
                "footprintW": float(fw),
                "footprintH": float(fh),
                "visualFootprintW": visual_w,
                "visualFootprintH": visual_h,
                "anchor": anchor_xy(source.get("anchor")),
                "defaultRotation": float(source.get("defaultRotation", 0)),
                "renderLayer": LAYER_MAP[layer_source],
                "placementType": placement,
                "variants": image_variants,
                "stateOptions": state_options,
                "tags": source.get("tags", []),
                "gameplayProperties": gameplay,
                "sourceMetadata": metadata,
            }
            if storage_source:
                asset["sourceFile"] = storage_source
            if allowed is not None:
                asset["allowedRotations"] = allowed[:]
            normalized.append(asset)

        manifest = {"manifestVersion": 1, "assets": normalized}
        manifest_bytes = json.dumps(manifest, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        if len(manifest_bytes) > 4 * 1024 * 1024:
            fail("Normalize edilmiş manifest Supabase RPC 4 MiB sınırını aşıyor")
        report = {
            "sourceLibraryId": master.get("libraryId"),
            "sourceLibraryVersion": master.get("libraryVersion"),
            "packageCount": len(packages),
            "assetCount": len(normalized),
            "fileCount": len(staged_files),
            "totalFileBytes": sum(len(value) for value in staged_files.values()),
            "expandedArchiveBytes": expanded_bytes,
            "warnings": warnings,
            "normalizations": normalizations,
            "visualDiagnostics": {
                "policy": "Review-only PNG alpha geometry; no anchor or footprint values are changed.",
                "alphaThreshold": 96,
                "analysedPngCount": png_visual_analysed,
                "reviewCandidateCount": len(visual_review_candidates),
                "centerOffsetReviewCount": sum(
                    "alpha-center-offset-over-32px" in item["reasons"] for item in visual_review_candidates
                ),
                "lowPixelCoverageReviewCount": sum(
                    "visible-alpha-pixels-under-5-percent" in item["reasons"] for item in visual_review_candidates
                ),
                "sourceQaComparedCount": source_qa_compared_count,
                "sourceQaMismatchCount": source_qa_mismatch_count,
                "candidates": visual_review_candidates,
            },
            "packages": package_reports,
        }
        return manifest, staged_files, report


def write_bundle(out_dir: Path, manifest: dict[str, Any], files: dict[str, bytes], report: dict[str, Any]) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    for relative, data in files.items():
        target = out_dir.joinpath(*PurePosixPath(relative).parts)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    full_report = dict(report)
    full_report["files"] = [
        {"path": path, "bytes": len(data), "sha256": sha256(data)}
        for path, data in sorted(files.items())
    ]
    (out_dir / "import-report.json").write_text(
        json.dumps(full_report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


def build_supabase_request_headers(key: str, content_type: str = "application/json") -> dict[str, str]:
    """Build authentication headers for legacy JWT and current opaque Supabase API keys.

    Legacy service_role keys are HS256 JWTs and must be sent as both apikey and
    Authorization: Bearer. Current sb_secret keys are opaque API keys, not JWTs;
    they must be sent on apikey only so the hosted gateway can resolve them to
    the service_role Postgres role. A publishable key is never valid for publish.
    """
    if not isinstance(key, str) or not key or key != key.strip():
        fail("Supabase sunucu anahtarı boş olamaz veya başında/sonunda boşluk içeremez")
    if key.startswith("sb_publishable_"):
        fail("Yayımlama için sb_publishable anahtarı kullanılamaz; sb_secret veya eski service_role JWT anahtarı gerekli")
    if key.startswith("sb_secret_"):
        headers = {
            "apikey": key,
            "Content-Type": content_type,
            "Accept": "application/json",
        }
    elif key.startswith("sb_"):
        fail("Tanınmayan Supabase API anahtarı türü; sb_secret veya eski service_role JWT anahtarı gerekli")
    else:
        headers = {
            "apikey": key,
            "Authorization": f"Bearer {key}",
            "Content-Type": content_type,
            "Accept": "application/json",
        }
    return headers


def http_request(url: str, method: str, key: str, body: bytes | None = None,
                 content_type: str = "application/json") -> bytes:
    request = urllib.request.Request(
        url,
        data=body,
        method=method,
        headers=build_supabase_request_headers(key, content_type),
    )
    try:
        with urllib.request.urlopen(request, timeout=90) as response:
            return response.read()
    except urllib.error.HTTPError as exc:
        details = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"Supabase {method} {url} başarısız ({exc.code}): {details}") from exc


def publish_bundle(base_url: str, service_key: str, bucket: str,
                   manifest: dict[str, Any], files: dict[str, bytes]) -> dict[str, Any]:
    base_url = base_url.rstrip("/")
    bucket_info = json.loads(http_request(
        f"{base_url}/storage/v1/bucket/{urllib.parse.quote(bucket, safe='')}", "GET", service_key
    ).decode("utf-8"))
    if bucket_info.get("id") != bucket or bucket_info.get("public") is not True:
        fail(f"{bucket} bucket'ı mevcut ve public olmalı")
    size_limit = int(bucket_info.get("file_size_limit") or MAX_FILE_BYTES)
    if any(len(data) > size_limit for data in files.values()):
        fail(f"Bir dosya Storage limitini ({size_limit} bayt) aşıyor")

    uploaded = 0
    reused = 0
    for relative, data in sorted(files.items()):
        encoded_path = "/".join(urllib.parse.quote(part, safe="") for part in relative.split("/"))
        url = f"{base_url}/storage/v1/object/{urllib.parse.quote(bucket, safe='')}/{encoded_path}"
        mime = "image/svg+xml" if relative.lower().endswith(".svg") else (
            "image/webp" if relative.lower().endswith(".webp") else "image/png"
        )
        try:
            http_request(url, "POST", service_key, data, mime)
            uploaded += 1
        except RuntimeError as upload_error:
            # A retry is safe only when the immutable existing object has the
            # exact expected bytes. Never overwrite an existing version.
            public_url = f"{base_url}/storage/v1/object/public/{urllib.parse.quote(bucket, safe='')}/{encoded_path}"
            try:
                existing = urllib.request.urlopen(
                    urllib.request.Request(public_url, headers={"Accept": mime}), timeout=60
                ).read()
            except Exception:
                raise upload_error
            if sha256(existing) != sha256(data):
                raise RuntimeError(
                    f"Storage'da aynı yol farklı içerikle mevcut; üzerine yazılmadı: {relative}"
                ) from upload_error
            reused += 1

    body = json.dumps({"p_manifest": manifest}, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    result = json.loads(http_request(
        f"{base_url}/rest/v1/rpc/s02_scene_asset_manifest_publish_v1",
        "POST", service_key, body
    ).decode("utf-8"))
    if result.get("status") != "published" or int(result.get("submitted_count", -1)) != len(manifest["assets"]):
        fail(f"Manifest RPC beklenmeyen sonuç döndürdü: {result}")
    return {"uploadedFiles": uploaded, "reusedVerifiedFiles": reused, "manifestResult": result}


def main() -> int:
    parser = argparse.ArgumentParser(description="GM Masası nesne kütüphanesini doğrula ve aktarım paketi hazırla.")
    parser.add_argument("--zip", required=True, type=Path, help="Kaynak MASTER_MANIFEST içeren ZIP arşivi")
    parser.add_argument("--out", type=Path, default=Path("build/gm-scene-object-assets"))
    parser.add_argument("--publish", action="store_true", help="Storage'a yükle ve manifest RPC'sini yayımla")
    parser.add_argument("--bucket", default=BUCKET_DEFAULT)
    args = parser.parse_args()

    manifest, files, report = build_manifest_and_files(args.zip)
    write_bundle(args.out, manifest, files, report)
    print(json.dumps({
        "status": "prepared",
        **report,
        "output": str(args.out),
        "publishRequested": args.publish,
    }, ensure_ascii=False, indent=2))

    if args.publish:
        url = os.environ.get("SUPABASE_URL", "").strip()
        key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()
        if not url or not key:
            fail("--publish için SUPABASE_URL ve SUPABASE_SERVICE_ROLE_KEY ortam değişkenleri gerekli")
        result = publish_bundle(url, key, args.bucket, manifest, files)
        print(json.dumps({"status": "published", **result}, ensure_ascii=False, indent=2))
    else:
        print("Kuru çalıştırma: Supabase'e dosya yüklenmedi ve katalog RPC'si çağrılmadı.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"HATA: {exc}", file=sys.stderr)
        raise SystemExit(1)
