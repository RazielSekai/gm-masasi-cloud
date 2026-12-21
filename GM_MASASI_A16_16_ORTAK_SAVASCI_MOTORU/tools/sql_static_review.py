#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
GM Masası A16.16 — SQL STATİK İNCELEME ARACI (bağımsız, standart kütüphane)

ÖNEMLİ SINIR: Bu araç bir PostgreSQL AYRIŞTIRICISI/PLANLAYICISI DEĞİLDİR. SQL'in gerçekten
çalıştığını veya sözdiziminin Postgres tarafından kabul edildiğini KANITLAMAZ. Yaptığı şey:
dolar-tırnaklı gövdeleri/yorumları/dizgileri doğru ayrıştırıp yapısal ve güvenlik kurallarını
denetlemektir (parantez/BEGIN-END/IF-LOOP dengesi, SECURITY DEFINER + search_path, REVOKE/GRANT,
RLS, yıkıcı komut yokluğu, yetki-önce sırası, doğrulanmamış tablolara başvuru yokluğu...).
Gerçek doğrulama: supabase/proposed/verify_room_combatants_v1.sql'in tek kullanımlık scratch
Postgres üzerinde çalıştırılması (bu ortamda yapılamadı).

Kullanım: python3 tools/sql_static_review.py <migration.sql> [<rollback.sql>]
Çıkış kodu: 0 = tüm denetimler geçti, 1 = en az bir denetim başarısız.
"""
import re
import sys

ALLOWED_NEW_TABLES = {"dnd_room_combatants", "dnd_room_combatant_events", "dnd_room_combatant_event_keys"}
PUBLIC_RPCS = {"dnd_get_room_combatants_v1", "dnd_upsert_room_combatant_v1", "dnd_remove_room_combatant_v1", "dnd_apply_room_combatant_event_v1"}
ALLOWED_GRANTEES = {"anon", "authenticated"}
A1615_PARAM_NAMES = {"p_room_code", "p_invite_key", "p_member_id", "p_gm_key"}


class Tok:
    """Yorum/dizgi/dolar-tırnak farkındalıklı ayrıştırıcı."""

    def __init__(self, sql):
        self.sql = sql
        self.statements = []   # (kod_maskeli, ham)
        self.bodies = []       # dolar-tırnak gövdeleri (tag, metin, başlangıç ofseti)
        self.problems = []
        self._run()

    def _run(self):
        s, n, i = self.sql, len(self.sql), 0
        cur_code, cur_raw = [], []
        while i < n:
            c = s[i]
            if s.startswith("--", i):
                j = s.find("\n", i); j = n if j < 0 else j
                cur_raw.append(s[i:j]); i = j; continue
            if s.startswith("/*", i):
                j = s.find("*/", i + 2)
                if j < 0: self.problems.append("Kapanmamış /* */ yorumu"); j = n - 2
                i = j + 2; continue
            if c == "'":
                j = i + 1
                while j < n:
                    if s[j] == "'" and j + 1 < n and s[j + 1] == "'": j += 2; continue
                    if s[j] == "'": break
                    j += 1
                if j >= n: self.problems.append("Kapanmamış dizgi"); j = n - 1
                cur_code.append("''"); cur_raw.append(s[i:j + 1]); i = j + 1; continue
            m = re.match(r"\$([A-Za-z_][A-Za-z0-9_]*)?\$", s[i:])
            if m:
                tag = m.group(0); j = s.find(tag, i + len(tag))
                if j < 0: self.problems.append("Kapanmamış dolar-tırnak " + tag); j = n - len(tag)
                body = s[i + len(tag):j]
                self.bodies.append((tag, body, len(self.statements)))
                cur_code.append(tag + "<GOVDE>" + tag); cur_raw.append(s[i:j + len(tag)]); i = j + len(tag); continue
            if c == ";":
                code = "".join(cur_code).strip()
                if code: self.statements.append((re.sub(r"\s+", " ", code), "".join(cur_raw)))
                cur_code, cur_raw = [], []; i += 1; continue
            cur_code.append(c); cur_raw.append(c); i += 1
        code = "".join(cur_code).strip()
        if code: self.statements.append((re.sub(r"\s+", " ", code), "".join(cur_raw)))


def strip_comments_only(sql):
    out, i, n = [], 0, len(sql)
    while i < n:
        if sql.startswith("--", i):
            j = sql.find("\n", i); i = n if j < 0 else j; continue
        if sql.startswith("/*", i):
            j = sql.find("*/", i + 2); i = n if j < 0 else j + 2; continue
        out.append(sql[i]); i += 1
    return "".join(out)


def body_of(sql_nocomment, header_regex):
    """Fonksiyonun dolar-tırnaklı gövdesini döndürür."""
    m = re.search(header_regex, sql_nocomment, re.I | re.S)
    if not m: return None
    tail = sql_nocomment[m.end():]
    t = re.search(r"\$([A-Za-z_][A-Za-z0-9_]*)?\$", tail)
    if not t: return None
    tag = t.group(0); start = t.end(); end = tail.find(tag, start)
    return tail[start:end] if end >= 0 else None


def split_functions(sql_nocomment):
    """create [or replace] function ... $tag$ gövde $tag$ bloklarını (başlık, gövde, ad, şema) olarak çıkarır."""
    funcs = []
    for m in re.finditer(r"create\s+(?:or\s+replace\s+)?function\s+([a-z_][a-z0-9_]*)\.([a-z_][a-z0-9_]*)\s*\(", sql_nocomment, re.I):
        schema, name = m.group(1).lower(), m.group(2).lower()
        t = re.search(r"\$([A-Za-z_][A-Za-z0-9_]*)?\$", sql_nocomment[m.end():])
        if not t: continue
        hdr_end = m.end() + t.start()
        header = sql_nocomment[m.start():hdr_end]
        tag = t.group(0); bstart = m.end() + t.end(); bend = sql_nocomment.find(tag, bstart)
        after = bend + len(tag)
        semi = sql_nocomment.find(";", after)
        # "kuyruk": gövdeden sonra, AYNI komutun bitişine (;) kadar olan kısım (language/security/set search_path burada olabilir).
        tail = sql_nocomment[after:semi if semi >= 0 else len(sql_nocomment)]
        funcs.append({"schema": schema, "name": name, "header": header, "body": sql_nocomment[bstart:bend], "full": sql_nocomment[m.start():after], "tail": tail})
    return funcs


def balanced(text):
    depth = 0
    for ch in re.sub(r"'(?:[^']|'')*'", "''", text):
        if ch == "(": depth += 1
        elif ch == ")":
            depth -= 1
            if depth < 0: return False
    return depth == 0


class Report:
    def __init__(self): self.rows = []
    def add(self, ok, name, detail=""): self.rows.append((ok, name, detail))
    @property
    def failed(self): return [r for r in self.rows if not r[0]]


def review_migration(path):
    raw = open(path, encoding="utf-8").read()
    rep = Report()
    tok = Tok(raw)
    rep.add(not tok.problems, "C0 Dizgi/yorum/dolar-tırnak ayrıştırma sorunsuz", "; ".join(tok.problems))
    nc = strip_comments_only(raw)
    low = nc.lower()

    # C1 GUARD
    first = tok.statements[0][1] if tok.statements else ""
    guarded = "PROPOSED / NOT DEPLOYABLE" in first and re.search(r"\bdo\b", tok.statements[0][0], re.I) is not None and "raise exception" in first.lower()
    rep.add(True, "C1 GUARD durumu", "GUARDED=%s (PROPOSED / NOT DEPLOYABLE koruması ilk komutta %s)" % (guarded, "VAR" if guarded else "YOK — migration dağıtılabilir durumda!"))
    GUARDED = guarded

    # C2 parantez dengesi (gövdeler dahil)
    unbalanced = [i for i, (code, _) in enumerate(tok.statements) if not balanced(code)]
    body_unbalanced = [i for i, (_, b, _) in enumerate(tok.bodies) if not balanced(strip_comments_only(b))]
    rep.add(not unbalanced and not body_unbalanced, "C2 Parantez dengesi (komutlar ve fonksiyon gövdeleri)", "komut:%s gövde:%s" % (unbalanced, body_unbalanced))

    # C3 transaction
    stm = [c.lower() for c, _ in tok.statements]
    rep.add("begin" in stm and "commit" in stm and stm.index("begin") < stm.index("commit"), "C3 begin; … commit; transaction sarmalı")

    funcs = split_functions(nc)
    rep.add(len(funcs) >= 10, "C4 Beklenen fonksiyon sayısı bulundu", "bulunan: %d" % len(funcs))

    # C5 yalnızca yeni (_v1) fonksiyonlar; mevcut nesneleri ezme riski yok
    bad_names = [f["schema"] + "." + f["name"] for f in funcs if not f["name"].endswith("_v1")]
    rep.add(not bad_names, "C5 Tüm fonksiyon adları yeni *_v1 (mevcut nesneyi ezmez)", ", ".join(bad_names))

    # C6 plpgsql gövde blok dengesi + SECURITY DEFINER search_path
    c6, c7, c9, c10 = [], [], [], []
    for f in funcs:
        h, b = f["header"].lower(), f["body"].lower()
        hdr_tail = (f["header"] + " " + f["tail"]).lower()
        lm = re.search(r"language\s+(\w+)", hdr_tail)
        language = lm.group(1).lower() if lm else None
        tail = f["tail"].lower()
        if language is None: c6.append(f["name"] + ": language yok")
        if language == "plpgsql":
            ifs = len(re.findall(r"(?<!end )(?<!els)\bif\b(?!\s+(?:not\s+)?exists)", re.sub(r"\belsif\b", "ELSX", b)))
            end_ifs = len(re.findall(r"\bend\s+if\b", b))
            loops = len(re.findall(r"(?<!end )\bloop\b", b)); end_loops = len(re.findall(r"\bend\s+loop\b", b))
            if ifs != end_ifs: c6.append("%s: if=%d end if=%d" % (f["name"], ifs, end_ifs))
            if loops != end_loops: c6.append("%s: loop=%d end loop=%d" % (f["name"], loops, end_loops))
            if not re.search(r"\bbegin\b", b) or not re.search(r"\bend\s*;?\s*$", b.strip()): c6.append(f["name"] + ": begin/end eksik")
            if not balanced(b): c6.append(f["name"] + ": parantez dengesiz")
        sec_def = "security definer" in h or "security definer" in tail
        sp = re.search(r"set\s+search_path\s*=\s*pg_catalog\s*,\s*public", h + tail)
        if sec_def and not sp: c7.append(f["name"] + ": SECURITY DEFINER ama search_path pg_catalog,public sabitlenmemiş")
        if f["schema"] == "public" and f["name"] in PUBLIC_RPCS and not sec_def: c7.append(f["name"] + ": RPC SECURITY DEFINER değil")
        if not sp: c7.append(f["name"] + ": search_path sabit değil")
        if re.search(r"\bexecute\b", b): c9.append(f["name"])
    rep.add(not c6, "C6 plpgsql gövde dengesi (if/loop/begin-end/parantez)", "; ".join(c6))
    rep.add(not c7, "C7 SECURITY DEFINER fonksiyonlarda search_path = pg_catalog, public sabit", "; ".join(c7))
    rep.add(not c9, "C9 Dinamik SQL (EXECUTE) yok", ", ".join(c9))

    # C8 REVOKE/GRANT
    c8 = []
    for f in funcs:
        sig = re.search(r"\(([^)]*)\)", f["header"]).group(1)
        types = [re.sub(r"\s+default\s+.*$", "", p.strip(), flags=re.I).split(None, 1)[1].strip() for p in re.split(r",(?![^(]*\))", sig) if p.strip()]
        fq = f["schema"] + "." + f["name"]
        pat = re.escape(fq) + r"\s*\(\s*" + r"\s*,\s*".join(re.escape(t) for t in types) + r"\s*\)"
        rev = re.search(r"revoke\s+all\s+on\s+function\s+" + pat + r"\s+from\s+([a-z_,\s]+);", low, re.I)
        gr = re.findall(r"grant\s+execute\s+on\s+function\s+" + pat + r"\s+to\s+([a-z_,\s]+);", low, re.I)
        if not rev: c8.append(fq + ": REVOKE ALL FROM … yok"); continue
        revoked = {x.strip() for x in rev.group(1).split(",")}
        if "public" not in revoked: c8.append(fq + ": PUBLIC'ten REVOKE edilmemiş")
        if f["schema"] == "public" and f["name"] in PUBLIC_RPCS:
            if not gr: c8.append(fq + ": GRANT EXECUTE yok")
            for g in gr:
                roles = {x.strip() for x in g.split(",")}
                if not roles <= ALLOWED_GRANTEES: c8.append(fq + ": izinsiz grantee " + ",".join(sorted(roles - ALLOWED_GRANTEES)))
        else:
            if gr: c8.append(fq + ": dahili fonksiyona GRANT verilmiş")
            if not {"anon", "authenticated"} <= revoked: c8.append(fq + ": anon/authenticated REVOKE edilmemiş")
    rep.add(not c8, "C8 REVOKE ALL FROM PUBLIC; yalnızca anon/authenticated'a EXECUTE; dahili fonksiyonlara GRANT yok", "; ".join(c8))

    # C10 yetki-önce: RPC gövdesinde ilk tablo erişiminden ÖNCE oda çözümleyici çağrılır
    c10 = []
    for f in funcs:
        if f["schema"] == "public" and f["name"] in PUBLIC_RPCS:
            b = f["body"].lower()
            auth = [m.start() for m in re.finditer(r"dnd_internal\.room_id_for_(?:member|gm)_v1\s*\(", b)]
            tbl = [m.start() for m in re.finditer(r"\b(?:from|update|into|join)\s+public\.dnd_room_combatant", b)]
            unauth = re.search(r"dnd_combatant:unauthorized", b)
            if not auth: c10.append(f["name"] + ": çözümleyici çağrısı yok")
            elif tbl and min(tbl) < min(auth): c10.append(f["name"] + ": tabloya yetkiden önce erişim")
            if not unauth: c10.append(f["name"] + ": unauthorized hatası yok")
            params = set(re.findall(r"\b(p_[a-z_]+)\b", f["header"].lower()))
            if not ({"p_room_code"} <= params): c10.append(f["name"] + ": p_room_code yok")
            if f["name"] in {"dnd_get_room_combatants_v1"} and not {"p_invite_key", "p_member_id"} <= params: c10.append(f["name"] + ": davet anahtarı/üye kimliği parametreleri yok")
            if f["name"] in {"dnd_upsert_room_combatant_v1", "dnd_remove_room_combatant_v1"} and ("p_gm_key" not in params or "p_invite_key" in params): c10.append(f["name"] + ": yalnızca GM anahtarı bekleniyor")
            if f["name"] == "dnd_apply_room_combatant_event_v1" and not {"p_invite_key", "p_member_id", "p_gm_key"} <= params: c10.append(f["name"] + ": üç kimlik parametresi de olmalı")
            unknown = {p for p in params if p not in A1615_PARAM_NAMES and p not in {"p_event", "p_next_combatant", "p_expected_revision", "p_result", "p_combatant", "p_actor_id", "p_removed_at_game_time_seconds"}}
            if unknown: c10.append(f["name"] + ": beklenmeyen parametre adları " + ",".join(sorted(unknown)))
    rep.add(not c10, "C10 Yetkilendirme önce (A16.15 p_room_code/p_invite_key/p_member_id/p_gm_key deseni), tabloya erişimden önce", "; ".join(c10))

    # C11 tablolar: RLS + REVOKE + politika yok + grant yok
    tables = set(re.findall(r"create\s+table\s+(?:if\s+not\s+exists\s+)?public\.([a-z_]+)", low))
    c11 = []
    if tables != ALLOWED_NEW_TABLES: c11.append("beklenen tablolar %s, bulunan %s" % (sorted(ALLOWED_NEW_TABLES), sorted(tables)))
    for t in tables:
        if not re.search(r"alter\s+table\s+public\." + t + r"\s+enable\s+row\s+level\s+security", low): c11.append(t + ": RLS açık değil")
        if not re.search(r"revoke\s+all\s+on\s+table\s+public\." + t + r"\s+from\s+public\s*,\s*anon\s*,\s*authenticated", low): c11.append(t + ": REVOKE ALL yok")
    if re.search(r"create\s+policy", low): c11.append("create policy bulundu (anon/PUBLIC erişim riski)")
    if re.search(r"grant\s+[a-z,\s]+\s+on\s+table", low): c11.append("tablo GRANT'ı bulundu")
    if re.search(r"force\s+row\s+level\s+security", low): c11.append("FORCE RLS: SECURITY DEFINER sahibi etkilenir; bilinçli karar gerekir")
    rep.add(not c11, "C11 Üç tabloda RLS açık, politika YOK, doğrudan GRANT YOK, REVOKE ALL", "; ".join(c11))

    # C12 kısıtlar
    need = [r"primary\s+key\s*\(\s*room_id\s*,\s*actor_id\s*\)", r"primary\s+key\s*\(\s*room_id\s*,\s*event_id\s*\)", r"primary\s+key\s*\(\s*room_id\s*,\s*dedupe_key\s*\)",
            r"check\s*\(\s*actor_id\s*~\s*'\^npc:", r"foreign\s+key\s*\(\s*room_id\s*,\s*actor_id\s*\)", r"foreign\s+key\s*\(\s*room_id\s*,\s*event_id\s*\)", r"check\s*\(\s*revision\s*>=\s*0\s*\)"]
    miss = [p for p in need if not re.search(p, low)]
    rep.add(not miss, "C12 Anahtar kısıtlar: (room_id,actor_id) / (room_id,event_id) / (room_id,dedupe_key) PK, actorId deseni, revizyon≥0, FK'ler", "eksik: %s" % miss)

    # C13 yıkıcı komut yok (ileri migration eklemelidir)
    destructive = re.findall(r"\b(drop\s+(?:table|function|schema|column|policy)|truncate|delete\s+from|alter\s+table\s+\S+\s+(?:drop|rename)|alter\s+\w+\s+\S+\s+rename)\b", low)
    # yalnızca GUARD dışındaki yürütülebilir kod incelenir (gövdelerde delete olmamalı)
    rep.add(not destructive, "C13 İleri migration yıkıcı komut içermez (DROP/TRUNCATE/DELETE/RENAME yok)", ", ".join(destructive))

    # C14 doğrulanmamış dış nesnelere (dnd_rooms, dnd_players, gm_memory…) YÜRÜTÜLEBİLİR başvuru yok
    refs = set(re.findall(r"\bpublic\.([a-z_][a-z0-9_]*)", low))
    allowed_refs = ALLOWED_NEW_TABLES | PUBLIC_RPCS
    ext = sorted(r for r in refs if r not in allowed_refs)
    forbidden_words = [w for w in ("dnd_rooms", "dnd_players", "gm_memory", "dnd_apply_gm_update", "dnd_save_character") if w in low]
    rep.add(not ext and not forbidden_words, "C14 Doğrulanmamış mevcut nesnelere (dnd_rooms/dnd_players/gm_memory…) yürütülebilir başvuru YOK", "dış başvurular: %s; yasak sözcükler: %s" % (ext, forbidden_words))

    # C15 yer tutucular güvenli başarısızlık (fail-closed)
    c15 = []
    for f in funcs:
        if f["name"] in {"room_id_for_member_v1", "room_id_for_gm_v1"}:
            b = f["body"].lower()
            if "raise exception" not in b: c15.append(f["name"] + ": raise exception yok")
            if re.search(r"\breturn\b", b): c15.append(f["name"] + ": yer tutucu return içeriyor (fail-open!)")
    rep.add(not c15 and any(f["name"] == "room_id_for_member_v1" for f in funcs), "C15 Oda/üye/GM çözümleme yer tutucuları fail-closed (her çağrıda hata)", "; ".join(c15))

    # C16 NULL-güvenli karşılaştırma: kritik yerlerde 'is distinct from'
    crit = all(x in low for x in ["revision is distinct from p_expected_revision", "is distinct from 'object'"])
    rep.add(crit, "C16 Revizyon ve tür karşılaştırmaları NULL-güvenli (is distinct from)")

    # C17 çift doğrulama: member olay türleri ve source eşleşmesi mevcut
    rep.add(all(x in low for x in ["event_not_allowed", "source_mismatch", "static_fields_changed", "delta_inconsistent", "stale_revision", "already_applied"]), "C17 İş kuralı kodları mevcut (event_not_allowed, source_mismatch, static_fields_changed, delta_inconsistent, stale_revision, already_applied)")
    return rep, GUARDED


def review_rollback(path):
    raw = open(path, encoding="utf-8").read(); low = strip_comments_only(raw).lower(); rep = Report()
    drops = re.findall(r"drop\s+(table|function|schema)\s+if\s+exists\s+([a-z0-9_\.]+)", low)
    names = {d[1] for d in drops}
    rep.add(bool(drops), "R1 Geri alma yalnızca DROP … IF EXISTS içerir")
    bad = [n for n in names if not (n.startswith("public.dnd_room_combatant") or n.startswith("public.dnd_") and n.endswith("_v1") or n.startswith("dnd_internal"))]
    rep.add(not bad, "R2 Yalnızca bu migration'ın yeni nesnelerini kaldırır", ", ".join(bad))
    rep.add("cascade" not in low, "R3 CASCADE kullanılmaz (başka nesneyi sessizce silmez)")
    return rep


def main(argv):
    if len(argv) < 2:
        print(__doc__); return 2
    rep, guarded = review_migration(argv[1])
    allrows = list(rep.rows)
    if len(argv) > 2: allrows += review_rollback(argv[2]).rows
    print("SQL STATİK İNCELEME  (bu bir Postgres ayrıştırması/planlaması DEĞİLDİR)")
    print("Dosya:", argv[1])
    for ok, name, detail in allrows:
        print(("[GEÇTİ] " if ok else "[KALDI] ") + name + ((" — " + detail) if detail else ""))
    failed = [r for r in allrows if not r[0]]
    print("\nSONUÇ: %d denetim, %d başarısız. GUARDED=%s" % (len(allrows), len(failed), guarded))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
