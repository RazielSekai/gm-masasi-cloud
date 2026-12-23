#!/usr/bin/env python3
"""Source-evidence and typed-effect authoring engine for D&D 5e (2014).

Never writes copyrighted rulebook text to the repository. User-supplied primary PDFs
are indexed into the ignored SPELLS/workpacks/cache tree. Official errata PDFs are
downloaded from Wizards, hashed, and searched; no direct-name hit is not a finding
that no rule correction applies.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import urllib.request
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / "SPELLS" / "workpacks" / "cache"
REGISTRY = ROOT / "SPELLS" / "research" / "official-source-registry-2014.json"
RECIPES = ROOT / "SPELLS" / "research" / "effect-recipes-1.json"
INVENTORY = ROOT / "SPELLS" / "inventory" / "catalogue-inventory-2014-kanguen-1.44.0.json"
SCHEMA = ROOT / "SPELLS" / "schema" / "spell.schema.1.2.0.json"
BOOKS = {"PHB": "Player's Handbook (2014)", "XGE": "Xanathar's Guide to Everything (2017)", "SCAG": "Sword Coast Adventurer's Guide (2015)"}
EFFECT_FIELDS = {"attack", "damage", "save", "bonus", "movement", "area", "duration",
                 "choices", "constraints", "scaling", "special_text", "details"}

class ResearchError(Exception):
    pass

def read_json(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise ResearchError(f"File not found: {path}") from exc
    except json.JSONDecodeError as exc:
        raise ResearchError(f"Invalid JSON {path}: {exc}") from exc

def write_json(path, data, force=False, private=False):
    out = Path(path)
    if not out.is_absolute():
        out = ROOT / out
    out = out.resolve()
    if private and not out.is_relative_to(CACHE.resolve()):
        raise ResearchError(f"Private source output must remain under {CACHE}; refusing to write {out}")
    if out.exists() and not force:
        raise ResearchError(f"Output exists: {out}; use --force only when intentional.")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return out

def git_blob_sha(raw):
    return hashlib.sha1(b"blob " + str(len(raw)).encode("ascii") + b"\0" + raw).hexdigest()

def sha256(raw):
    return hashlib.sha256(raw).hexdigest()

class VisibleTextParser(HTMLParser):
    SKIP = {"script", "style", "noscript", "svg"}
    def __init__(self):
        super().__init__()
        self.skip_depth = 0
        self.parts = []
    def handle_starttag(self, tag, attrs):
        if tag in self.SKIP:
            self.skip_depth += 1
        if not self.skip_depth and tag in {"p", "h1", "h2", "h3", "h4", "li", "br", "tr"}:
            self.parts.append("\\n")
    def handle_endtag(self, tag):
        if tag in self.SKIP and self.skip_depth:
            self.skip_depth -= 1
        if not self.skip_depth and tag in {"p", "h1", "h2", "h3", "h4", "li", "br", "tr"}:
            self.parts.append("\\n")
    def handle_data(self, data):
        if not self.skip_depth and data.strip():
            self.parts.append(data.strip())

def parse_html_text(raw):
    parser = VisibleTextParser()
    parser.feed(raw.decode("utf-8", errors="replace"))
    return re.sub(r"\\s+", " ", " ".join(parser.parts)).strip()

def pdf_reader(path):
    try:
        from pypdf import PdfReader
    except ImportError as exc:
        raise ResearchError("PDF research needs pypdf. Install: python -m pip install -r SPELLS/tools/requirements-source-research.txt") from exc
    try:
        reader = PdfReader(str(path))
    except Exception as exc:
        raise ResearchError(f"Cannot read PDF {path}: {exc}") from exc
    if reader.is_encrypted:
        try:
            if not reader.decrypt(""):
                raise ResearchError(f"PDF is encrypted and cannot be opened without a password: {path}")
        except Exception as exc:
            raise ResearchError(f"PDF is encrypted: {path}") from exc
    return reader

def extract_pdf_pages(path):
    reader = pdf_reader(path)
    pages = []
    for index, page in enumerate(reader.pages, start=1):
        text = page.extract_text(extraction_mode="layout") or page.extract_text() or ""
        pages.append({"pdf_page": index, "text": text})
    if not any(p["text"].strip() for p in pages):
        raise ResearchError(f"No extractable text layer in {path}. This tool does not silently OCR; provide a text PDF or inspect scans manually.")
    return reader, pages

def normalise(value):
    value = str(value or "").casefold().replace("’", "'").replace("–", "-").replace("—", "-")
    value = re.sub(r"[^a-z0-9]+", " ", value)
    return " ".join(value.split())

def title_variants(spell):
    names = [spell.get("name_original", ""), spell.get("id", "").replace("_", " ")]
    result = []
    seen = set()
    for name in names:
        norm = normalise(name)
        if norm and norm not in seen:
            seen.add(norm)
            result.append((name, norm))
    return result

def exact_mentions(text, variants):
    norm_text = normalise(text)
    hits = []
    for original, norm in variants:
        if not norm:
            continue
        # A normalized boundary match avoids substring false positives such as "Aid" in "said".
        if re.search(r"(?<![a-z0-9])" + re.escape(norm) + r"(?![a-z0-9])", norm_text):
            hits.append(original)
    return hits

def errata_heading_hit(page_text, spell_name):
    compact = re.sub(r"\s+", " ", page_text)
    name = re.escape(spell_name)
    # Errata entries normally have a spell/feature heading followed by a printed page.
    return bool(re.search(name + r"\s*\(p(?:age)?\.?\s*\d+\)", compact, re.IGNORECASE))

def context_label(page_text, spell_name):
    # Deliberately do not export copied errata prose into the research packet.
    return "spell-name heading candidate: " + spell_name

def document_version(text, hint):
    match = re.search(r"\bVersion\s+([0-9]+(?:\.[0-9]+)+)", text, re.IGNORECASE)
    if match:
        return "Version " + match.group(1)
    return hint

def safe_cache_path(subdir, filename):
    target = (CACHE / subdir / filename).resolve()
    if not target.is_relative_to(CACHE.resolve()):
        raise ResearchError("Unsafe cache path.")
    return target

def fetch_authorities(args):
    registry = read_json(REGISTRY)
    out_dir = safe_cache_path("official-references", "placeholder").parent
    out_dir.mkdir(parents=True, exist_ok=True)
    documents = registry["documents"] + registry.get("online_documents", [])
    for doc in documents:
        url = doc["url"]
        fmt = doc.get("format", "pdf")
        parsed = urlparse(url)
        allowed_hosts = {"media.wizards.com"} if fmt == "pdf" else {"www.dndbeyond.com", "dndbeyond.com"}
        if parsed.scheme != "https" or parsed.hostname not in allowed_hosts:
            raise ResearchError(f"Official reference URL is not on its pinned host allow-list: {url}")
        target = out_dir / (doc["id"] + (".pdf" if fmt == "pdf" else ".html"))
        if target.exists() and not args.force:
            raw = target.read_bytes()
            expected = doc.get("expected_sha256")
            if expected and sha256(raw) != expected:
                raise ResearchError(f"Cached {doc['id']} SHA256 mismatch; use --force only after reviewing source update.")
            print(f"CACHED {doc['id']} format={fmt} git_blob_sha={git_blob_sha(raw)} sha256={sha256(raw)}")
            continue
        headers = {"User-Agent": "Mozilla/5.0 (compatible; GM-Masasi-Spell-Research/1.0)"}
        request = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                final_host = urlparse(response.geturl()).hostname
                if final_host not in allowed_hosts:
                    raise ResearchError(f"Official reference redirected to an unapproved host: {response.geturl()}")
                raw = response.read()
        except ResearchError:
            raise
        except Exception as exc:
            raise ResearchError(f"Cannot download {doc['id']} from official host: {exc}") from exc
        if fmt == "pdf" and not raw.startswith(b"%PDF"):
            raise ResearchError(f"Downloaded reference is not a PDF: {doc['id']}")
        if fmt == "html" and b"<html" not in raw[:8192].lower():
            raise ResearchError(f"Downloaded reference is not an HTML page: {doc['id']}")
        actual_sha = sha256(raw)
        expected = doc.get("expected_sha256")
        if expected and actual_sha != expected:
            raise ResearchError(f"Official {doc['id']} SHA256 changed; expected {expected}, got {actual_sha}. Review update before changing registry.")
        target.write_bytes(raw)
        print(f"FETCHED {doc['id']} format={fmt} git_blob_sha={git_blob_sha(raw)} sha256={actual_sha}")
    print(f"Official PDFs and current consolidated web pages cached privately under {out_dir}; nothing is committed.")
    return 0

def load_authority_texts():
    registry = read_json(REGISTRY)
    docs = {}
    documents = registry["documents"] + registry.get("online_documents", [])
    for doc in documents:
        fmt = doc.get("format", "pdf")
        path = safe_cache_path("official-references", doc["id"] + (".pdf" if fmt == "pdf" else ".html"))
        if not path.is_file():
            raise ResearchError(f"Missing official reference {path}; run fetch-authorities first.")
        raw = path.read_bytes()
        expected = doc.get("expected_sha256")
        if expected and sha256(raw) != expected:
            raise ResearchError(f"Official {doc['id']} cache SHA256 mismatch.")
        if fmt == "pdf":
            reader, pages = extract_pdf_pages(path)
            combined = "\\n".join(p["text"] for p in pages)
            page_count = len(reader.pages)
        else:
            combined = parse_html_text(raw)
            pages = [{"pdf_page": None, "text": combined}]
            page_count = None
        docs[doc["id"]] = {
            "meta": doc, "path": path, "raw": raw, "pages": pages,
            "text": combined,
            "version": document_version(combined, doc.get("version_hint", "version not stated")),
            "page_count": page_count,
        }
    return registry, docs


def audit_authority_batch(args):
    batch = read_json(args.input)
    if batch.get("schema_version") != "1.2.0" or batch.get("ruleset") not in ("D&D 5e 2014", "D&D 5e (2014)"):
        raise ResearchError("Only D&D 5e (2014) / schema 1.2.0 batches are supported.")
    registry, docs = load_authority_texts()
    inventory_rows = read_json(INVENTORY)["spells"]
    inv_by_id = {s["id"]: s for s in inventory_rows}
    report = {
        "report_version": 2,
        "ruleset": "D&D 5e 2014",
        "batch_id": batch.get("batch_id"),
        "generated_by": "SPELLS/tools/spell_research_engine.py",
        "authority_policy": "Exact-name hits are research candidates, not applied rule changes. No direct-name hit never proves that no general erratum, reprint correction or related ruling affects the spell.",
        "documents": [],
        "spells": [],
    }
    for doc_id, loaded in docs.items():
        report["documents"].append({
            "id": doc_id, "kind": loaded["meta"]["kind"], "book_code": loaded["meta"].get("book_code"),
            "authority": loaded["meta"]["authority"], "version": loaded["version"],
            "url": loaded["meta"]["url"], "format": loaded["meta"].get("format", "pdf"),
            "page_count": loaded["page_count"],
            "git_blob_sha": git_blob_sha(loaded["raw"]), "sha256": sha256(loaded["raw"]),
            "license": loaded["meta"].get("license"),
        })
    for spell in batch.get("spells", []):
        item = inv_by_id.get(spell.get("id"))
        if not item:
            raise ResearchError(f"Spell absent from inventory: {spell.get('id')}")
        book_code = item.get("primary_source")
        selected_id = {"PHB": "phb_errata", "XGE": "xge_errata", "SCAG": "scag_errata"}.get(book_code)
        if not selected_id:
            raise ResearchError(f"No official errata document mapping for book: {book_code}")
        errata = docs[selected_id]
        variants = title_variants(spell)
        matches = []
        for page in errata["pages"]:
            names = exact_mentions(page["text"], variants)
            if names:
                direct = any(errata_heading_hit(page["text"], name) for name in names)
                matches.append({
                    "pdf_page": page["pdf_page"],
                    "match_type": "entry_heading_candidate" if direct else "name_mention_candidate",
                    "matched_variants": names,
                    "locator": context_label(page["text"], names[0]),
                })
        online_errata_id = {"PHB": "phb_errata_current_page", "XGE": "xge_errata_current_page"}.get(book_code)
        online_errata = docs.get(online_errata_id) if online_errata_id else None
        online_matches = []
        if online_errata:
            for page in online_errata["pages"]:
                names = exact_mentions(page["text"], variants)
                if names:
                    online_matches.append({
                        "source_id": online_errata_id,
                        "match_type": "consolidated_web_page_name_match",
                        "matched_variants": names,
                        "locator": context_label(page["text"], names[0]),
                    })
        sage_pdf = docs["sage_advice_v27"]
        sage_current = docs.get("sage_advice_current_page")
        sage_matches = []
        if sage_current:
            for page in sage_current["pages"]:
                names = exact_mentions(page["text"], variants)
                if names:
                    sage_matches.append({
                        "source_id": "sage_advice_current_page",
                        "matched_variants": names,
                        "locator": context_label(page["text"], names[0]),
                    })
        sage_pdf_matches = []
        for page in sage_pdf["pages"]:
            names = exact_mentions(page["text"], variants)
            if names:
                sage_pdf_matches.append({
                    "pdf_page": page["pdf_page"], "matched_variants": names,
                    "locator": context_label(page["text"], names[0]),
                })
        srd = docs["srd_51_cc"]
        srd_matches = []
        for page in srd["pages"]:
            names = exact_mentions(page["text"], variants)
            if names:
                srd_matches.append({"pdf_page": page["pdf_page"], "matched_variants": names})
                if len(srd_matches) >= 4:
                    break
        heading_hits = [m for m in matches if m["match_type"] == "entry_heading_candidate"]
        any_online_hits = bool(online_matches)
        match_status = (
            "entry_heading_candidate" if heading_hits
            else "name_mention_candidate" if matches
            else "online_consolidated_page_name_match" if any_online_hits
            else "no_direct_name_match"
        )
        report["spells"].append({
            "id": spell["id"], "name_original": spell.get("name_original"),
            "primary_book_code": book_code, "inventory_primary_page_locator": item.get("primary_page"),
            "official_errata": {
                "document_id": selected_id, "version": errata["version"], "url": errata["meta"]["url"],
                "git_blob_sha": git_blob_sha(errata["raw"]),
                "named_match_status": match_status,
                "matches": matches,
                "consolidated_dndbeyond_page": ({
                    "document_id": online_errata_id, "version": online_errata["version"],
                    "url": online_errata["meta"]["url"], "git_blob_sha": git_blob_sha(online_errata["raw"]),
                    "matches": online_matches,
                } if online_errata else None),
                "required_human_check": True,
                "warning": "No direct name match does not establish that no general erratum, reprint correction or rules interaction affects this spell.",
            },
            "sage_advice": {
                "document_id": "sage_advice_current_page" if sage_current else "sage_advice_v27",
                "version": sage_current["version"] if sage_current else sage_pdf["version"],
                "url": sage_current["meta"]["url"] if sage_current else sage_pdf["meta"]["url"],
                "git_blob_sha": git_blob_sha(sage_current["raw"] if sage_current else sage_pdf["raw"]),
                "current_page_matches": sage_matches,
                "legacy_pdf_reference": {
                    "document_id": "sage_advice_v27", "version": sage_pdf["version"],
                    "url": sage_pdf["meta"]["url"], "git_blob_sha": git_blob_sha(sage_pdf["raw"]),
                    "matches": sage_pdf_matches,
                },
                "required_human_check": bool(sage_matches or sage_pdf_matches),
            },
            "srd_51": {
                "document_id": "srd_51_cc", "version": srd["version"], "url": srd["meta"]["url"],
                "git_blob_sha": git_blob_sha(srd["raw"]), "license": "CC-BY-4.0",
                "match_status": "name_present_candidate" if srd_matches else "not_found",
                "matches": srd_matches,
                "warning": "An SRD match is an open 2014 rules reference, not proof of the printed PHB/XGE/SCAG page or complete source coverage.",
            },
            "primary_book_pdf_status": "not_indexed; use index-primary on your legally obtained PDF",
            "mechanic_tags_from_inventory": {
                "direct_class_lists": item.get("source_class_list_ids") or [],
                "subclass_access_hints_not_canonical": item.get("subclass_access") or [],
            },
        })
    output = write_json(args.output, report, args.force, private=False)
    print(f"Official source dossier: {output}")
    print(f"Spells checked: {len(report['spells'])}")
    print("Current consolidated errata/Sage Advice pages and versioned PDFs searched.")
    print("Each no-hit is explicitly a search result, never an errata clearance.")
    return 0

def apply_authority_audit(args):
    batch = read_json(args.input)
    audit = read_json(args.audit)
    if batch.get("batch_id") != audit.get("batch_id"):
        raise ResearchError("Batch ID mismatch between batch and source audit.")
    docs = {d["id"]: d for d in audit["documents"]}
    findings = {s["id"]: s for s in audit["spells"]}
    rows = {"PHB": "phb_errata", "XGE": "xge_errata", "SCAG": "scag_errata"}
    updated = 0
    for spell in batch.get("spells", []):
        finding = findings.get(spell["id"])
        if not finding:
            raise ResearchError(f"Audit report missing spell: {spell['id']}")
        book_code = finding["primary_book_code"]
        doc_id = rows.get(book_code)
        pdf_doc = docs.get(doc_id)
        if not pdf_doc:
            raise ResearchError(f"Audit report missing official errata document {doc_id}")
        errata_sources = [{
            "source_id": spell["id"] + "_official_errata_pdf",
            "book": BOOKS[book_code] + " — official errata PDF",
            "page": None,
            "url": pdf_doc["url"],
            "source_version": pdf_doc["version"] + "; official Wizards PDF; Git blob SHA " + pdf_doc["git_blob_sha"],
            "verified": True,
            "role": "errata",
            "blob_sha": pdf_doc["git_blob_sha"],
        }]
        online = finding["official_errata"].get("consolidated_dndbeyond_page") or {}
        if online.get("document_id"):
            web_doc = docs.get(online["document_id"])
            if not web_doc:
                raise ResearchError(f"Audit report missing consolidated errata page {online['document_id']}")
            errata_sources.append({
                "source_id": spell["id"] + "_official_errata_web",
                "book": BOOKS[book_code] + " — consolidated official errata page",
                "page": None,
                "url": web_doc["url"],
                "source_version": web_doc["version"] + "; official D&D Beyond page; Git blob SHA " + web_doc["git_blob_sha"],
                "verified": True,
                "role": "errata",
                "blob_sha": web_doc["git_blob_sha"],
            })
        ruling_sources = []
        sage = finding.get("sage_advice", {})
        current_sage_matches = sage.get("current_page_matches", [])
        if current_sage_matches:
            sage_doc = docs.get("sage_advice_current_page")
            if sage_doc:
                ruling_sources.append({
                    "source_id": spell["id"] + "_sage_advice_current",
                    "book": "Sage Advice Compendium — current official page",
                    "page": None,
                    "url": sage_doc["url"],
                    "source_version": sage_doc["version"] + "; official D&D Beyond page; Git blob SHA " + sage_doc["git_blob_sha"],
                    "verified": True,
                    "role": "rules_clarification",
                    "blob_sha": sage_doc["git_blob_sha"],
                })
        legacy_sage = sage.get("legacy_pdf_reference", {})
        if legacy_sage.get("matches"):
            sage_doc = docs.get("sage_advice_v27")
            if sage_doc:
                ruling_sources.append({
                    "source_id": spell["id"] + "_sage_advice_v27",
                    "book": "Sage Advice Compendium v2.7",
                    "page": None,
                    "url": sage_doc["url"],
                    "source_version": sage_doc["version"] + "; official Wizards PDF; Git blob SHA " + sage_doc["git_blob_sha"],
                    "verified": True,
                    "role": "rules_clarification",
                    "blob_sha": sage_doc["git_blob_sha"],
                })
        generated_ids = {
            spell["id"] + "_official_errata_pdf", spell["id"] + "_official_errata_web",
            spell["id"] + "_sage_advice_current", spell["id"] + "_sage_advice_v27",
        }
        retained = [s for s in spell.get("sources", []) if s.get("source_id") not in generated_ids]
        sources = errata_sources + ruling_sources
        spell["sources"] = retained + sources
        hits = finding["official_errata"]["matches"]
        status = finding["official_errata"]["named_match_status"]
        pages = sorted({x["pdf_page"] for x in hits if x.get("pdf_page") is not None})
        online_hits = online.get("matches", [])
        sage_hits = current_sage_matches + legacy_sage.get("matches", [])
        note_text = (
            f"Official {pdf_doc['version']} errata PDF was fetched and SHA-pinned. "
            f"Exact spell-name search result: {status}; PDF page(s): {pages or 'no direct-name match'}; "
            f"current D&D Beyond consolidated-page mentions: {len(online_hits)}; "
            f"Sage Advice current/legacy mentions: {len(sage_hits)}. "
            "These are evidence-search results, not a machine-applied errata interpretation. "
            "A no-hit is not proof that general rules, later printings, or non-name-specific corrections do not affect the spell. "
            "Human review of the relevant pages and related general rules is still required."
        )
        notes = [n for n in spell.get("notes", []) if not (
            isinstance(n, dict) and n.get("kind") == "research_note"
            and n.get("field") == "sources"
            and set(n.get("source_ids", [])) & generated_ids
        )]
        notes.append({
            "kind": "research_note", "text": note_text, "field": "sources",
            "source_ids": [s["source_id"] for s in sources],
        })
        if sage_hits:
            notes.append({
                "kind": "research_note",
                "text": "Official Sage Advice Compendium name match found. Inspect the referenced official ruling in context; this is a rules clarification candidate, not an automatic rewrite of the spell's primary text.",
                "field": "sources",
                "source_ids": [s["source_id"] for s in ruling_sources],
            })
        spell["notes"] = notes
        if spell.get("status") == "verified":
            spell["status"] = "needs_review"
        updated += 1
    output = write_json(args.output, batch, args.force, private=False)
    print(f"Applied {updated} spells with {sum(len([s for s in x.get('sources', []) if s.get('role') == 'errata']) for x in batch.get('spells', []))} hash-pinned official errata source rows: {output}")
    print("No spell is marked verified; named matches remain candidates pending semantic and primary-source review.")
    return 0

def printed_page_from_footer(text):
    lines = [line.strip() for line in (text or "").splitlines() if line.strip()]
    candidates = []
    for line in lines[-10:]:
        if re.fullmatch(r"\d{1,3}", line):
            value = int(line)
            if value > 0:
                candidates.append(value)
    return candidates[-1] if candidates else None

def index_primary_pdf(args):
    book = args.book
    if book not in BOOKS:
        raise ResearchError(f"Unsupported primary book code: {book}")
    pdf_path = Path(args.pdf).expanduser().resolve()
    if not pdf_path.is_file():
        raise ResearchError(f"Primary source PDF not found: {pdf_path}")
    raw = pdf_path.read_bytes()
    reader, pages = extract_pdf_pages(pdf_path)
    result_pages = []
    for page in pages:
        footer = printed_page_from_footer(page["text"])
        if args.printed_page_offset is not None:
            footer = page["pdf_page"] + args.printed_page_offset
        result_pages.append({
            "pdf_page": page["pdf_page"],
            "printed_page_candidate": footer,
            "text": page["text"],
        })
    index = {
        "format": "gm_masasi_private_primary_pdf_index_v1",
        "ruleset": "D&D 5e 2014",
        "book_code": book,
        "book_title": BOOKS[book],
        "printing_description": args.printing,
        "file_name": pdf_path.name,
        "file_sha256": sha256(raw),
        "git_blob_sha": git_blob_sha(raw),
        "page_count": len(reader.pages),
        "text_pages": sum(bool(p["text"].strip()) for p in pages),
        "footer_page_mapping": "explicit_offset" if args.printed_page_offset is not None else "heuristic_candidate_only",
        "printed_page_offset": args.printed_page_offset,
        "pages": result_pages,
        "private_note": "Contains extracted copyrighted book text. Keep local under ignored SPELLS/workpacks/cache; never commit or upload this index.",
    }
    out = safe_cache_path("primary-pdf-index", book + ".json")
    if out.exists() and not args.force:
        raise ResearchError(f"Primary index exists: {out}; use --force to intentionally replace.")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(index, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Private primary PDF index: {out}")
    print(f"Book={book} pages={index['page_count']} extracted={index['text_pages']} SHA256={index['file_sha256']}")
    if args.printed_page_offset is None:
        mapped = sum(p["printed_page_candidate"] is not None for p in result_pages)
        print(f"Footer printed-page candidates: {mapped}/{len(result_pages)}; treat as candidates, not confirmed pagination.")
    return 0

def audit_primary_pdf(args):
    batch = read_json(args.input)
    index_dir = CACHE / "primary-pdf-index"
    output = {"format": "gm_masasi_primary_page_audit_v1", "batch_id": batch.get("batch_id"),
              "policy": "A page/title match is a candidate only. Author must inspect the actual printed page and attests the source; no source is automatically verified.",
              "source_file": [], "spells": []}
    indexes = {}
    for book_code in ("PHB", "XGE", "SCAG"):
        path = index_dir / (book_code + ".json")
        if path.exists():
            indexes[book_code] = read_json(path)
    for spell in batch.get("spells", []):
        inv = {s["id"]: s for s in read_json(INVENTORY)["spells"]}.get(spell["id"])
        if not inv:
            raise ResearchError(f"Spell not in catalogue inventory: {spell['id']}")
        book = inv["primary_source"]
        index = indexes.get(book)
        if not index:
            output["spells"].append({"id": spell["id"], "book_code": book,
                "expected_printed_page": inv.get("primary_page"), "status": "primary_pdf_not_indexed"})
            continue
        if not any(x["book_code"] == book for x in output["source_file"]):
            output["source_file"].append({k: index[k] for k in (
                "book_code", "book_title", "printing_description", "file_name",
                "file_sha256", "git_blob_sha", "page_count", "footer_page_mapping"
            )})
        variants = title_variants(spell)
        expected = inv.get("primary_page")
        exact_hits = []
        title_hits = []
        for page in index["pages"]:
            names = exact_mentions(page["text"], variants)
            if names:
                item = {"pdf_page": page["pdf_page"], "printed_page_candidate": page.get("printed_page_candidate"),
                        "matched_name": names[0]}
                title_hits.append(item)
                if page.get("printed_page_candidate") == expected:
                    exact_hits.append(item)
        status = "printed_page_and_title_candidate" if exact_hits else ("title_found_page_mapping_unconfirmed" if title_hits else "title_not_found_in_pdf_text")
        output["spells"].append({"id": spell["id"], "book_code": book, "expected_printed_page": expected,
            "status": status, "exact_page_candidates": exact_hits[:5], "title_candidates": title_hits[:8],
            "manual_action": "Inspect the indexed PDF page and confirm it is the spell's primary rule entry before setting primary_rule.verified=true."})
    out = write_json(args.output, output, args.force, private=False)
    print(f"Primary page audit: {out}")
    counts = {}
    for row in output["spells"]:
        counts[row["status"]] = counts.get(row["status"], 0) + 1
    print("Statuses: " + json.dumps(counts, ensure_ascii=False))
    return 0


def attest_primary_source(args):
    batch = read_json(args.input)
    inventory_by_id = {row["id"]: row for row in read_json(INVENTORY)["spells"]}
    spell = next((x for x in batch.get("spells", []) if x.get("id") == args.spell_id), None)
    if not spell:
        raise ResearchError(f"Spell not found in batch: {args.spell_id}")
    item = inventory_by_id.get(args.spell_id)
    if not item:
        raise ResearchError(f"Spell absent from canonical inventory: {args.spell_id}")
    book_code = item.get("primary_source")
    if args.book != book_code:
        raise ResearchError(f"Book mismatch: inventory says {book_code}; you supplied {args.book}.")
    expected_printed_page = item.get("primary_page")
    if not args.confirm_page_inspected:
        raise ResearchError("Pass --confirm-page-inspected only after manually inspecting the exact primary spell page in your PDF.")
    index_path = CACHE / "primary-pdf-index" / (book_code + ".json")
    if not index_path.is_file():
        raise ResearchError(f"Private primary PDF index not found: {index_path}; run research index-primary first.")
    index = read_json(index_path)
    if index.get("book_code") != book_code:
        raise ResearchError("Indexed PDF book code mismatch.")
    if args.pdf_page < 1 or args.pdf_page > index.get("page_count", 0):
        raise ResearchError(f"PDF page {args.pdf_page} is outside indexed document.")
    page = next((p for p in index["pages"] if p["pdf_page"] == args.pdf_page), None)
    if page is None:
        raise ResearchError(f"PDF page {args.pdf_page} is absent from private page index.")
    variants = title_variants(spell)
    title_hits = exact_mentions(page["text"], variants)
    if not title_hits:
        raise ResearchError("The selected PDF page does not contain an exact spell-name match.")
    actual_page_candidate = page.get("printed_page_candidate")
    if actual_page_candidate != args.printed_page:
        raise ResearchError(
            f"Printed-page argument {args.printed_page} does not match the local index candidate "
            f"{actual_page_candidate}. Re-index with a reviewed printed-page offset if necessary."
        )
    page_override = args.printed_page != expected_printed_page
    if page_override and not args.allow_page_override:
        raise ResearchError(
            f"Inventory page locator is {expected_printed_page}, but inspected printing gives {args.printed_page}. "
            "Use --allow-page-override only after confirming the printing and recording a REVIEW."
        )
    sources = [s for s in spell.get("sources", []) if s.get("role") == "primary_rule"]
    if len(sources) > 1:
        raise ResearchError("Spell has multiple primary_rule rows; resolve source conflict manually before attesting.")
    source_id = spell["id"] + "_primary_rule"
    source_version = (
        index.get("printing_description", "printing not described")
        + "; user manually inspected printed page "
        + str(args.printed_page)
        + (f"; inventory locator was {expected_printed_page}" if page_override else "")
        + "; private PDF SHA256 "
        + index["file_sha256"]
        + "; local indexed PDF page "
        + str(args.pdf_page)
    )
    source = {
        "source_id": sources[0]["source_id"] if sources else source_id,
        "book": BOOKS[book_code],
        "page": args.printed_page,
        "url": None,
        "source_version": source_version,
        "verified": True,
        "role": "primary_rule",
        "blob_sha": index["git_blob_sha"],
    }
    spell["sources"] = [s for s in spell.get("sources", []) if s.get("role") != "primary_rule"] + [source]
    spell.setdefault("notes", []).append({
        "kind": "research_note",
        "text": (
            "Primary spell entry manually inspected by the author in the local indexed PDF. "
            f"Book={BOOKS[book_code]}; inspected printed page={args.printed_page}; "
            f"inventory page locator={expected_printed_page}; PDF page={args.pdf_page}; "
            f"PDF SHA256={index['file_sha256']}; local title match={title_hits[0]}. "
            + ("Page differs from inventory locator; explicit page override accepted and requires separate REVIEW. " if page_override else "")
            + "This attestation confirms the primary entry locator only; it does not complete errata interpretation or typed-effect review."
        ),
        "field": "sources",
        "source_ids": [source["source_id"]],
    })
    if spell.get("status") == "verified":
        spell["status"] = "needs_review"
    out = write_json(args.output, batch, args.force, private=False)
    print(f"Primary rule source attested for {args.spell_id}: {BOOKS[book_code]} p.{args.printed_page}" + (" (inventory locator differs; REVIEW required)" if page_override else ""))
    print(f"Local PDF Git blob SHA: {index['git_blob_sha']} | private SHA256: {index['file_sha256']}")
    print("Spell status remains needs_review; errata interpretation and typed effects are separate approvals.")
    print(f"Output: {out}")
    return 0


def kanguen_raw_index(source_dir):
    inv = read_json(INVENTORY)
    root = ROOT / source_dir
    if not root.exists():
        raise ResearchError(f"Kanguen cache missing: {root}; run fetch-kanguen first.")
    rows = {}
    for source in inv["source_files"]:
        path = root / source["file"]
        if not path.is_file():
            raise ResearchError(f"Kanguen raw source missing: {path}")
        raw = path.read_bytes()
        expected = source["blob_sha"]
        actual = git_blob_sha(raw)
        if actual != expected:
            raise ResearchError(f"Kanguen source hash mismatch: {path}")
        import json as _json
        data = _json.loads(raw.decode("utf-8"))
        for record in data["spell"]:
            name = re.split(r"\s+\(", record.get("name", ""), maxsplit=1)[0].strip()
            rows[(source["source"], name)] = record
    return inv, rows

def flatten_source_entries(value):
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        return " ".join(flatten_source_entries(x) for x in value)
    if isinstance(value, dict):
        return " ".join(flatten_source_entries(value.get(k, [])) for k in ("entries", "items", "rows", "text"))
    return ""


def recipe_suggestions(item, raw):
    candidates = []
    damage = bool(raw.get("damageInflict"))
    save = bool(raw.get("savingThrow"))
    raw_text = flatten_source_entries(raw.get("entries", [])).casefold()
    attack_markers = (
        "büyü saldırısı", "saldırı atışı", "saldırı zar",
        "spell attack", "attack roll", "melee spell attack", "ranged spell attack",
    )
    explicit_attack_language = any(marker in raw_text for marker in attack_markers)
    if damage and save:
        candidates.extend(["save_damage_half", "save_damage_none"])
    elif damage and explicit_attack_language:
        candidates.append("spell_attack_damage")
    elif damage:
        # Absence of a saving-throw tag does not imply an attack roll.
        # Magic Missile is the counterexample: it deals damage without an attack roll.
        candidates.append("direct_damage")
    if raw.get("damageResist"):
        candidates.append("resistance")
    if raw.get("damageImmune"):
        candidates.append("immunity")
    return {
        "source_tags": {
            "damage_types": raw.get("damageInflict") or [],
            "saving_throws": raw.get("savingThrow") or [],
            "damage_resistances": raw.get("damageResist") or [],
            "damage_immunities": raw.get("damageImmune") or [],
            "damage_vulnerabilities": raw.get("damageVulnerable") or [],
            "opposed_checks": raw.get("opposedCheck") or [],
        },
        "lexical_signals": {
            "attack_roll_language_found_in_translation": explicit_attack_language,
            "attack_language_markers": [m for m in attack_markers if m in raw_text],
        },
        "candidate_recipes": list(dict.fromkeys(candidates)),
        "classification": "research_hints_only",
        "warning": "Kanguen metadata and Turkish wording are search hints, not proof of procedure. A missing save tag does not mean the spell uses an attack roll; determine hit, save, automatic damage and target resolution from the primary 2014 text.",
    }

def json_shape(value):
    if isinstance(value, dict):
        return {key: json_shape(item) for key, item in value.items()}
    if isinstance(value, list):
        return {"array_item_shape": json_shape(value[0])} if value else {"array_item_shape": "empty"}
    if isinstance(value, bool):
        return "boolean"
    if isinstance(value, (int, float)):
        return "number"
    if isinstance(value, str):
        return "string"
    if value is None:
        return "null"
    return type(value).__name__

def pattern_examples(kind, limit=3):
    examples = []
    for path in sorted((ROOT / "SPELLS" / "batches").glob("batch-*.json")):
        try:
            data = read_json(path)
        except ResearchError:
            continue
        for spell in data.get("spells", []):
            primary = next((s for s in spell.get("sources", []) if s.get("role") == "primary_rule"), None)
            for effect in spell.get("effects", []):
                if effect.get("kind") == kind:
                    typed_fields = {
                        key: json_shape(effect[key])
                        for key in sorted(effect)
                        if key not in {"effect_id", "kind", "trigger_text"}
                    }
                    examples.append({
                        "batch_file": path.name,
                        "spell_id": spell["id"],
                        "spell_status": spell.get("status"),
                        "primary_source": ({
                            "book": primary.get("book"), "page": primary.get("page"),
                            "source_id": primary.get("source_id"), "verified": primary.get("verified"),
                        } if primary else None),
                        "effect_id": effect["effect_id"],
                        "kind": kind,
                        "typed_field_shapes": typed_fields,
                        "copied_rule_values": False,
                        "warning": "Use as structural precedent only. Do not reuse dice, target, trigger, duration or other spell-specific values without checking this spell's own 2014 primary source.",
                    })
                    if len(examples) >= limit:
                        return examples
    return examples

def make_research_dossier(args):
    batch = read_json(args.input)
    inv, raw_index = kanguen_raw_index(args.kanguen_dir)
    docs_registry = read_json(REGISTRY)
    doc_data = {}
    # Use existing official audit when supplied; never pretend it exists otherwise.
    if args.authority_audit:
        audit = read_json(args.authority_audit)
        doc_data = {s["id"]: s for s in audit["spells"]}
    spell_reports = []
    recipes = read_json(RECIPES)["recipes"]
    recipes_by_id = {r["id"]: r for r in recipes}
    for spell in batch.get("spells", []):
        row = next((x for x in inv["spells"] if x["id"] == spell["id"]), None)
        if row is None:
            raise ResearchError(f"Unknown spell in inventory: {spell['id']}")
        raw = raw_index.get((row["primary_source"], row["name_original"]))
        if raw is None:
            raise ResearchError(f"No Kanguen raw spell record: {spell['id']}")
        hint = recipe_suggestions(row, raw)
        examples = {}
        for recipe_id in hint["candidate_recipes"]:
            kind = recipes_by_id[recipe_id]["kind"]
            examples[recipe_id] = pattern_examples(kind)
        spell_reports.append({
            "id": spell["id"], "name_original": spell.get("name_original"),
            "primary_source": row["primary_source"], "expected_printed_page": row.get("primary_page"),
            "direct_classes": row.get("source_class_list_ids") or [],
            "translation_reference": {"source": "Kanguen 5eTürkçe 1.44.0", "name_tr": row.get("name_tr"),
                                      "blob_sha": next(s["blob_sha"] for s in inv["source_files"] if s["source"] == row["primary_source"])},
            "mechanic_hints": hint,
            "matching_effect_examples": examples,
            "official_authority_audit": doc_data.get(spell["id"]),
            "manual_required": ["primary 2014 source page inspection", "errata interpretation",
                                "typed effect selection and parameter verification", "automation tier decision"],
        })
    out = {
        "format": "gm_masasi_spell_research_dossier_v1",
        "ruleset": "D&D 5e 2014", "schema_version": "1.2.0",
        "batch_id": batch.get("batch_id"), "count": len(spell_reports),
        "policy": "No inferred mechanic becomes canonical. Dossier contains source locators, licensed/reference hashes and research hints, not copied rulebook text.",
        "spells": spell_reports,
    }
    target = write_json(args.output, out, args.force)
    print(f"Research dossier: {target} | {len(spell_reports)} spells")
    return 0

def load_effect_validator():
    try:
        from jsonschema import Draft202012Validator
    except ImportError as exc:
        raise ResearchError("Effect schema validation needs jsonschema; install SPELLS/tools/requirements-validation.txt") from exc
    schema = read_json(SCHEMA)
    Draft202012Validator.check_schema(schema)
    return Draft202012Validator({"$schema": schema["$schema"], "$defs": schema["$defs"],
                                 "$ref": "#/$defs/effect"})

def compose_effect_object(spell, params, recipes_by_id, validator, allow_unverified_source):
    recipe_id = params.get("recipe")
    recipe = recipes_by_id.get(recipe_id)
    if not recipe:
        raise ResearchError(f"Unknown recipe: {recipe_id}. Run effect-recipes to list options.")
    source_ids = params.get("source_ids")
    if not isinstance(source_ids, list) or not source_ids:
        raise ResearchError("Effect params must include a non-empty source_ids list referencing the exact primary_rule source.")
    if any(not isinstance(source_id, str) or not source_id for source_id in source_ids):
        raise ResearchError("Every source_ids entry must be a non-empty source_id string.")
    if len(source_ids) != len(set(source_ids)):
        raise ResearchError("Duplicate source_ids are not permitted.")
    source_index = {s["source_id"]: s for s in spell.get("sources", [])}
    for source_id in source_ids:
        if source_id not in source_index:
            raise ResearchError(f"Source ID is not present in spell.sources: {source_id}")
    primary = [source_index[sid] for sid in source_ids if source_index[sid]["role"] == "primary_rule"]
    if not primary:
        raise ResearchError("Effect composition needs at least one cited primary_rule source_id.")
    if not allow_unverified_source and not any(source["verified"] is True for source in primary):
        raise ResearchError("Primary source is not verified. Use --allow-unverified-source for a draft only; canonical review remains blocked.")
    fields = params.get("fields")
    if not isinstance(fields, dict):
        raise ResearchError("Effect params.fields must be an object of explicit typed values.")
    missing = [field for field in recipe["required"] if field not in fields]
    extra = set(fields) - set(recipe["required"]) - set(recipe["optional"])
    if missing:
        raise ResearchError(f"Recipe {recipe_id} missing required typed fields: {missing}")
    if extra:
        raise ResearchError(f"Fields not allowed by recipe {recipe_id}: {sorted(extra)}")
    if not isinstance(params.get("target"), dict):
        raise ResearchError("Effect params must include a complete target object.")
    target_input = params["target"]
    target = {
        "entity_type": target_input.get("entity_type"),
        "role": target_input.get("role"),
        "count": target_input.get("count"),
        "range": target_input.get("range"),
        "area": target_input.get("area"),
        "display_text": target_input.get("display_text"),
    }
    trigger_input = params.get("trigger")
    if not isinstance(trigger_input, dict):
        raise ResearchError("Effect params must explicitly provide trigger.event_type, actor_role and activation.")
    missing_trigger = {"event_type", "actor_role", "activation"} - set(trigger_input)
    if missing_trigger:
        raise ResearchError(f"Trigger must explicitly include: {sorted(missing_trigger)}")
    if "conditions" in trigger_input and not isinstance(trigger_input["conditions"], dict):
        raise ResearchError("trigger.conditions must be an object.")
    conditions = {
        "attack_outcome": None, "saving_throw_outcome": None, "movement": None,
        "area": None, "resource": None, "check_kind": None, "use_count": None,
    }
    conditions.update(trigger_input.get("conditions") or {})
    trigger = {
        "event_type": trigger_input["event_type"],
        "actor_role": trigger_input["actor_role"],
        "activation": trigger_input["activation"],
        "conditions": conditions,
        "armed_by_effect_id": trigger_input.get("armed_by_effect_id"),
        "expires_on": trigger_input.get("expires_on"),
        "consume_on_trigger": trigger_input.get("consume_on_trigger", False),
        "display_text": trigger_input.get("display_text", "Source kuralında belirtilen oyun olayı gerçekleştiğinde etki tetiklenir."),
    }
    allowed_trigger = {"event_type", "actor_role", "activation", "conditions", "armed_by_effect_id",
                       "expires_on", "consume_on_trigger", "display_text"}
    if set(trigger_input) - allowed_trigger:
        raise ResearchError(f"Unsupported trigger fields: {sorted(set(trigger_input)-allowed_trigger)}")
    effect_id = params.get("effect_id")
    if not isinstance(effect_id, str) or not re.fullmatch(r"[a-z0-9]+(?:_[a-z0-9]+)*", effect_id):
        raise ResearchError(f"Invalid effect_id: {effect_id}")
    effect = {"effect_id": effect_id, "kind": recipe["kind"],
              "trigger": trigger, "target": target, "trigger_text": None}
    effect.update(fields)
    allowed_effect = {"effect_id", "kind", "trigger", "target", "trigger_text"} | EFFECT_FIELDS
    if set(effect) - allowed_effect:
        raise ResearchError(f"Effect contains unsupported fields: {sorted(set(effect)-allowed_effect)}")
    existing_ids = {e.get("effect_id") for e in spell.get("effects", [])}
    if effect["effect_id"] in existing_ids:
        raise ResearchError(f"Duplicate effect_id in spell: {effect['effect_id']}")
    armed_by = trigger.get("armed_by_effect_id")
    if armed_by and armed_by not in existing_ids:
        raise ResearchError(
            f"armed_by_effect_id {armed_by} must reference an existing earlier effect in the same spell. "
            "Compose the arming effect first."
        )
    errors = list(validator.iter_errors(effect))
    if errors:
        detail = "\\n".join("/" + "/".join(map(str, e.path)) + ": " + e.message for e in errors[:20])
        raise ResearchError(f"Typed effect {effect_id} does not pass schema 1.2.0:\\n" + detail)
    return effect, recipe, source_ids

def attach_composed_effect(spell, effect, recipe, source_ids):
    spell.setdefault("effects", []).append(effect)
    spell.setdefault("notes", []).append({
        "kind": "research_note",
        "text": f"Typed effect {effect['effect_id']} composed with recipe {recipe['id']} from explicitly supplied parameters. Source references: {', '.join(source_ids)}. Composer generated only fixed trigger/target boilerplate; all mechanical values were author-supplied. Human source and semantic review remains mandatory.",
        "field": "effects",
        "source_ids": source_ids,
    })
    if spell.get("status") == "verified":
        spell["status"] = "needs_review"

def compose_effect(args):
    batch = read_json(args.input)
    params = read_json(args.params)
    if batch.get("schema_version") != "1.2.0" or batch.get("ruleset") not in ("D&D 5e 2014", "D&D 5e (2014)"):
        raise ResearchError("Effect recipes only support D&D 5e (2014), schema 1.2.0.")
    spell = next((s for s in batch.get("spells", []) if s["id"] == args.spell_id), None)
    if not spell:
        raise ResearchError(f"Spell not found in batch: {args.spell_id}")
    recipes_by_id = {r["id"]: r for r in read_json(RECIPES)["recipes"]}
    effect, recipe, source_ids = compose_effect_object(
        spell, {**params, "recipe": args.recipe}, recipes_by_id,
        load_effect_validator(), args.allow_unverified_source
    )
    attach_composed_effect(spell, effect, recipe, source_ids)
    output = write_json(args.output, batch, args.force)
    print(f"Typed effect composed: {effect['effect_id']} ({recipe['kind']})")
    print("Schema 1.2.0 effect validation: PASS")
    print(f"Output: {output} | field_status_map.effects deliberately unchanged pending human review")
    return 0

def compose_effects(args):
    batch = read_json(args.input)
    params = read_json(args.params)
    if batch.get("schema_version") != "1.2.0" or batch.get("ruleset") not in ("D&D 5e 2014", "D&D 5e (2014)"):
        raise ResearchError("Effect recipes only support D&D 5e (2014), schema 1.2.0.")
    # Backward-compatible single-spell form:
    # {"spell_id":"...", "effects":[...]}
    # Preferred batch form:
    # {"spells":[{"spell_id":"...", "effects":[...]}, ...]}
    groups = params.get("spells")
    if groups is None:
        groups = [{"spell_id": params.get("spell_id"), "effects": params.get("effects")}]
    if not isinstance(groups, list) or not groups:
        raise ResearchError("compose-effects params need a non-empty spells[] list.")
    recipes_by_id = {r["id"]: r for r in read_json(RECIPES)["recipes"]}
    validator = load_effect_validator()
    import copy
    candidate_batch = copy.deepcopy(batch)
    candidate_spells = {s["id"]: s for s in candidate_batch.get("spells", [])}
    seen_spell_groups = set()
    composed = []
    for group in groups:
        if not isinstance(group, dict):
            raise ResearchError("Each spells[] item must be an object.")
        spell_id = group.get("spell_id")
        if not spell_id or spell_id not in candidate_spells:
            raise ResearchError(f"Spell not found in batch: {spell_id}")
        if spell_id in seen_spell_groups:
            raise ResearchError(f"Duplicate spell_id in params: {spell_id}")
        seen_spell_groups.add(spell_id)
        effect_specs = group.get("effects")
        if not isinstance(effect_specs, list) or not effect_specs:
            raise ResearchError(f"{spell_id}: each spell group needs a non-empty effects[] list.")
        candidate_spell = candidate_spells[spell_id]
        for spec in effect_specs:
            if not isinstance(spec, dict):
                raise ResearchError("Every effects[] entry must be an object.")
            effect, recipe, source_ids = compose_effect_object(
                candidate_spell, spec, recipes_by_id, validator, args.allow_unverified_source
            )
            attach_composed_effect(candidate_spell, effect, recipe, source_ids)
            composed.append({
                "spell_id": spell_id, "effect_id": effect["effect_id"],
                "recipe": recipe["id"], "kind": recipe["kind"],
            })
    # No output file is written until all effects for all spells pass.
    output = write_json(args.output, candidate_batch, args.force)
    print(f"Composed {len(composed)} typed effects atomically across {len(seen_spell_groups)} spell(s):")
    for row in composed:
        print(f"  {row['spell_id']} | {row['effect_id']} | {row['recipe']} | {row['kind']}")
    print("Every effect passed schema 1.2.0; no partial output is written on failure.")
    print(f"Output: {output} | field_status_map.effects deliberately unchanged pending human review")
    return 0

def list_recipes(args):
    rows = read_json(RECIPES)["recipes"]
    for row in rows:
        print(f"{row['id']:<27} kind={row['kind']:<19} required={','.join(row['required'])} | examples={','.join(row['examples'])}")
    print("Recipe templates do not infer dice, saves, targets, triggers, durations or conditions.")
    return 0

def add_research_commands(parser):
    sub = parser.add_subparsers(dest="research_cmd")
    q = sub.add_parser("fetch-authorities", help="Download official 2014 errata, Sage Advice and SRD 5.1 references")
    q.add_argument("--force", action="store_true"); q.set_defaults(fn=fetch_authorities)
    q = sub.add_parser("audit-authorities", help="Search official source PDFs for the selected spell batch")
    q.add_argument("--input", required=True); q.add_argument("--output", required=True); q.add_argument("--force", action="store_true"); q.set_defaults(fn=audit_authority_batch)
    q = sub.add_parser("apply-authority-audit", help="Add hash-pinned official errata source rows without asserting a no-errata conclusion")
    q.add_argument("--input", required=True); q.add_argument("--audit", required=True); q.add_argument("--output", required=True); q.add_argument("--force", action="store_true"); q.set_defaults(fn=apply_authority_audit)
    q = sub.add_parser("index-primary", help="Privately index a user-owned 2014 primary-source PDF")
    q.add_argument("--book", choices=["PHB", "XGE", "SCAG"], required=True); q.add_argument("--pdf", required=True)
    q.add_argument("--printing", required=True); q.add_argument("--printed-page-offset", type=int); q.add_argument("--force", action="store_true"); q.set_defaults(fn=index_primary_pdf)
    q = sub.add_parser("audit-primary", help="Match selected batch spells to printed pages in privately indexed book PDFs")
    q.add_argument("--input", required=True); q.add_argument("--output", required=True); q.add_argument("--force", action="store_true"); q.set_defaults(fn=audit_primary_pdf)
    q = sub.add_parser("attest-primary", help="Attest a manually inspected primary spell page against the private PDF index")
    q.add_argument("--input", required=True); q.add_argument("--spell-id", required=True); q.add_argument("--book", choices=["PHB", "XGE", "SCAG"], required=True)
    q.add_argument("--printed-page", type=int, required=True); q.add_argument("--pdf-page", type=int, required=True)
    q.add_argument("--confirm-page-inspected", action="store_true"); q.add_argument("--allow-page-override", action="store_true")
    q.add_argument("--output", required=True); q.add_argument("--force", action="store_true"); q.set_defaults(fn=attest_primary_source)
    q = sub.add_parser("research-dossier", help="Combine official errata matches, Kanguen mechanics hints and existing effect examples")
    q.add_argument("--input", required=True); q.add_argument("--output", required=True); q.add_argument("--kanguen-dir", default="SPELLS/workpacks/cache/kanguen")
    q.add_argument("--authority-audit"); q.add_argument("--force", action="store_true"); q.set_defaults(fn=make_research_dossier)
    q = sub.add_parser("effect-recipes", help="List schema-aware typed-effect recipes")
    q.set_defaults(fn=list_recipes)
    q = sub.add_parser("compose-effect", help="Build one schema-valid typed effect from explicit author-supplied parameters")
    q.add_argument("--input", required=True); q.add_argument("--spell-id", required=True); q.add_argument("--recipe", required=True)
    q.add_argument("--params", required=True); q.add_argument("--output", required=True)
    q.add_argument("--allow-unverified-source", action="store_true"); q.add_argument("--force", action="store_true"); q.set_defaults(fn=compose_effect)
    q = sub.add_parser("compose-effects", help="Compose typed effects for one or more spells atomically from one parameter file")
    q.add_argument("--input", required=True); q.add_argument("--params", required=True); q.add_argument("--output", required=True)
    q.add_argument("--allow-unverified-source", action="store_true"); q.add_argument("--force", action="store_true"); q.set_defaults(fn=compose_effects)
    return sub

def run(args):
    try:
        return args.fn(args)
    except ResearchError as exc:
        print(f"RESEARCH ERROR: {exc}", file=sys.stderr)
        return 2
