#!/usr/bin/env python3
"""Build and optionally publish a GM Masası scene-object asset library.

The source ZIP is read-only. The tool verifies package manifests and SHA-256
hashes, normalizes source metadata into Asset Manifest V1, stages PNG/SVG files,
and optionally uploads immutable, versioned objects to Supabase Storage before
publishing the manifest through the service-role-only RPC.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import posixpath
import re
import sys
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
    "light": "ust-katman",
    "floorDecor": "zemin-dekoru",
    "zemin-dekoru": "zemin-dekoru",
    "fiziksel-nesne": "fiziksel-nesne",
    "yuzey-esyasi": "yuzey-esyasi",
    "karakter-tokeni": "karakter-tokeni",
    "ust-katman": "ust-katman",
}
MAX_ARCHIVE_BYTES = 128 * 1024 * 1024
MAX_FILE_BYTES = 6 * 1024 * 1024
MAX_METADATA_BYTES = 32 * 1024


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
    if value == "center":
        return {"x": 0.5, "y": 0.5}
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


def build_manifest_and_files(zip_path: Path) -> tuple[dict[str, Any], dict[str, bytes], dict[str, Any]]:
    if zip_path.stat().st_size > MAX_ARCHIVE_BYTES:
        fail(f"Kaynak ZIP çok büyük: {zip_path.stat().st_size} bayt")
    with zipfile.ZipFile(zip_path) as archive:
        names = set(archive.namelist())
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
            for key in ("file", "sourceFile", "sha256Png", "sha256Svg"):
                if key in source and package_entry.get(key) != source.get(key):
                    fail(f"Master/paket metadata uyuşmazlığı: {asset_id}.{key}")

            fmt = str(source.get("format", "")).lower()
            if fmt not in {"png", "webp", "svg"}:
                fail(f"Desteklenmeyen görsel formatı: {asset_id}.{fmt}")
            source_file = source.get("sourceFile")
            source_fmt = str(source.get("sourceFormat", "svg")).lower()
            if source_file is not None and source_fmt != "svg":
                fail(f"Kaynak SVG formatı bekleniyordu: {asset_id}")

            source_rel = safe_relative_path(source.get("file"), suffix=f".{fmt}")
            archive_png_path = archive_member(package_root, source_rel)
            try:
                image_bytes = archive.read(archive_png_path)
            except KeyError:
                fail(f"Asset görsel dosyası ZIP içinde yok: {archive_png_path}")
            if not image_bytes or len(image_bytes) > MAX_FILE_BYTES:
                fail(f"Asset görsel boyutu 1..6 MiB aralığında olmalı: {asset_id}")
            expected_png = source.get("sha256Png")
            if expected_png and sha256(image_bytes) != expected_png:
                fail(f"PNG SHA-256 uyuşmazlığı: {asset_id}")

            storage_file = f"assets/{asset_id}/{version}.{fmt}"
            if storage_file in staged_files:
                fail(f"Storage yolu çakışması: {storage_file}")
            staged_files[storage_file] = image_bytes

            storage_source = None
            if source_file is not None:
                source_rel = safe_relative_path(source_file, suffix=".svg")
                archive_svg_path = archive_member(package_root, source_rel)
                try:
                    svg_bytes = archive.read(archive_svg_path)
                except KeyError:
                    fail(f"Kaynak SVG ZIP içinde yok: {archive_svg_path}")
                if not svg_bytes or len(svg_bytes) > MAX_FILE_BYTES:
                    fail(f"Kaynak SVG boyutu 1..6 MiB aralığında olmalı: {asset_id}")
                expected_svg = source.get("sha256Svg")
                if expected_svg and sha256(svg_bytes) != expected_svg:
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
                    if not variant_bytes or len(variant_bytes) > MAX_FILE_BYTES:
                        fail(f"Varyant dosya boyutu geçersiz: {member}")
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
            placement = source.get("placementType", "floor")
            if placement not in PLACEMENT_TYPES:
                fail(f"Tanınmayan placementType: {asset_id}/{placement}")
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
            if source.get("visualFootprintW") is not None:
                asset["visualFootprintW"] = float(source["visualFootprintW"])
            if source.get("visualFootprintH") is not None:
                asset["visualFootprintH"] = float(source["visualFootprintH"])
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


def http_request(url: str, method: str, key: str, body: bytes | None = None,
                 content_type: str = "application/json") -> bytes:
    request = urllib.request.Request(
        url,
        data=body,
        method=method,
        headers={
            "apikey": key,
            "Authorization": f"Bearer {key}",
            "Content-Type": content_type,
            "Accept": "application/json",
        },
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
