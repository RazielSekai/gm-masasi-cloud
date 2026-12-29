#!/usr/bin/env python3
"""Validate and stage a GM Masası source object-library ZIP for Asset Manifest V1."""
from __future__ import annotations
import argparse, hashlib, json, mimetypes, os, posixpath, re, shutil, struct
import sys, urllib.error, urllib.parse, urllib.request, xml.etree.ElementTree as ET, zipfile
from pathlib import Path, PurePosixPath

ID_RE=re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$")
PLACEMENTS={"floor","wall","wall_mount","water","deck","roof","ceiling"}
LAYERS={"floorDecor":"zemin-dekoru","floor":"zemin-dekoru","foliage":"fiziksel-nesne","object":"fiziksel-nesne","wall":"fiziksel-nesne","light":"ust-katman","zemin-dekoru":"zemin-dekoru","fiziksel-nesne":"fiziksel-nesne","yuzey-esyasi":"yuzey-esyasi","ust-katman":"ust-katman"}
COVER={"none","half","three-quarters","full"}
MAX_FILE=6*1024*1024
MAX_MANIFEST=4*1024*1024

class ImportFailure(RuntimeError): pass
def fail(msg): raise ImportFailure(msg)
def digest(data): return hashlib.sha256(data).hexdigest()
def json_obj(data,label):
    try: v=json.loads(data.decode("utf-8"))
    except Exception as e: fail(f"JSON okunamadı ({label}): {e}")
    if not isinstance(v,dict): fail(f"JSON nesne olmalı: {label}")
    return v
def safe_path(v,label):
    if not isinstance(v,str) or not v or len(v)>240 or "\\" in v or v.startswith("/") or re.match(r"^[A-Za-z][A-Za-z0-9+.-]*:",v): fail(f"Güvenli olmayan dosya yolu: {label}")
    p=PurePosixPath(v)
    if str(p)!=v or any(x in ("",".","..") for x in p.parts) or not re.fullmatch(r"[A-Za-z0-9._/-]+",v): fail(f"Dizin geçişi veya desteklenmeyen yol: {label}={v!r}")
    return v
class Reader:
    def __init__(self,source):
        self.source=source; self.z=None; self.root=""
        if source.is_file() and zipfile.is_zipfile(source):
            self.z=zipfile.ZipFile(source)
            hits=[n for n in self.z.namelist() if n.endswith("MASTER_MANIFEST.json")]
            if len(hits)!=1: fail(f"Arşivde tek MASTER_MANIFEST.json bekleniyor, bulunan {len(hits)}")
            self.root=hits[0].rsplit("/",1)[0] if "/" in hits[0] else ""
        elif not source.is_dir() or not (source/"MASTER_MANIFEST.json").is_file(): fail("Kaynak ZIP veya MASTER_MANIFEST.json içeren klasör olmalı")
    def read(self,rel):
        rel=safe_path(rel,"archive entry")
        if self.z:
            name=posixpath.join(self.root,rel) if self.root else rel
            try: info=self.z.getinfo(name)
            except KeyError: fail(f"Arşivde dosya yok: {name}")
            if info.is_dir() or info.file_size>MAX_FILE: fail(f"Dosya 6 MiB sınırını aşıyor veya klasör: {name}")
            return self.z.read(info)
        path=(self.source/rel).resolve()
        if self.source.resolve() not in path.parents or not path.is_file(): fail(f"Kaynak dosya yok/güvenli değil: {rel}")
        if path.stat().st_size>MAX_FILE: fail(f"Dosya 6 MiB sınırını aşıyor: {rel}")
        return path.read_bytes()
    def close(self):
        if self.z: self.z.close()

def validate_png(data,label):
    if len(data)<24 or data[:8]!=b"\x89PNG\r\n\x1a\n" or data[12:16]!=b"IHDR": fail(f"PNG imzası/IHDR bozuk: {label}")
    return struct.unpack(">II",data[16:24])
def validate_svg(data,label):
    try: root=ET.fromstring(data)
    except ET.ParseError as e: fail(f"SVG XML hatası {label}: {e}")
    if root.tag.rsplit("}",1)[-1].lower()!="svg": fail(f"SVG kökü svg değil: {label}")
    for e in root.iter():
        if e.tag.rsplit("}",1)[-1].lower() in {"script","foreignobject","iframe","object","embed"}: fail(f"Güvensiz SVG elemanı: {label}")
        for k,v in e.attrib.items():
            key=k.rsplit("}",1)[-1].lower(); val=str(v).strip().lower()
            if key.startswith("on") or (key in {"href","src"} and val and not val.startswith("#")) or "javascript:" in val or "@import" in val or re.search(r"url\(\s*['\"]?(?!#)",val): fail(f"SVG harici kaynak/script içeriyor: {label}")
def copy_file(reader,pkgdir,src,out,asset,version,expected):
    src=safe_path(src,f"{asset}.file"); rel=posixpath.join(pkgdir,src) if pkgdir else src
    data=reader.read(rel); actual=digest(data)
    if expected and actual.lower()!=str(expected).lower(): fail(f"SHA-256 eşleşmedi: {asset} ({rel})")
    ext=Path(src).suffix.lower().lstrip(".")
    if ext not in {"png","webp","svg"}: fail(f"Görsel biçimi desteklenmiyor: {rel}")
    dims=validate_png(data,rel) if ext=="png" else None
    if ext=="svg": validate_svg(data,rel)
    dest=f"assets/{asset}/{version}/{Path(src).name}"
    target=out/dest; target.parent.mkdir(parents=True,exist_ok=True)
    if target.exists() and target.read_bytes()!=data: fail(f"Aynı hedef yola farklı dosya düşüyor: {dest}")
    target.write_bytes(data)
    return dest,actual,dims,ext
def norm_anchor(v,label):
    a={"center":(.5,.5),"centre":(.5,.5),"top":(.5,0),"bottom":(.5,1),"left":(0,.5),"right":(1,.5),"top_left":(0,0),"top_right":(1,0),"bottom_left":(0,1),"bottom_right":(1,1)}
    if isinstance(v,str) and v in a: x,y=a[v]
    elif isinstance(v,dict): x,y=v.get("x"),v.get("y")
    else: fail(f"Anchor desteklenmiyor: {label}")
    if not isinstance(x,(int,float)) or not isinstance(y,(int,float)) or not 0<=x<=1 or not 0<=y<=1: fail(f"Anchor x/y 0..1 aralığında olmalı: {label}")
    return {"x":float(x),"y":float(y)}
def norm_gameplay(g,fw,fh,anchor,label):
    if g is None: g={}
    if not isinstance(g,dict): fail(f"gameplayProperties nesne olmalı: {label}")
    out={}
    for k in ("blocksMovement","blocksVision","interactable","walkable","supportsItems"):
        if k in g:
            if not isinstance(g[k],bool): fail(f"{k} boolean olmalı: {label}")
            out[k]=g[k]
    cover=g.get("providesCover")
    if cover is not None:
        if isinstance(cover,bool): out["providesCover"]=cover
        elif isinstance(cover,str) and cover in COVER: out["providesCover"]=cover!="none"; out["coverLevel"]=cover
        else: fail(f"providesCover değeri geçersiz: {label}")
    if "coverLevel" in g:
        if g["coverLevel"] not in COVER: fail(f"coverLevel geçersiz: {label}")
        out["coverLevel"]=g["coverLevel"]; out["providesCover"]=g["coverLevel"]!="none"
    c=g.get("collisionFootprint")
    if c is not None:
        if not isinstance(c,dict) or not all(k in c for k in ("x","y","w","h")): fail(f"collisionFootprint x/y/w/h içermeli: {label}")
        out["collisionFootprint"]={k:float(c[k]) for k in ("x","y","w","h")}
    else:
        cw,ch=g.get("collisionFootprintW"),g.get("collisionFootprintH")
        if cw is not None or ch is not None:
            if not isinstance(cw,(int,float)) or not isinstance(ch,(int,float)) or not 0<cw<=fw or not 0<ch<=fh: fail(f"collisionFootprintW/H geçersiz: {label}")
            out["collisionFootprint"]={"x":-anchor["x"]*fw+(fw-cw)/2,"y":-anchor["y"]*fh+(fh-ch)/2,"w":float(cw),"h":float(ch)}
    if "collisionFootprint" in out:
        c=out["collisionFootprint"]
        if c["w"]<=0 or c["h"]<=0 or abs(c["x"])>60 or abs(c["y"])>44 or c["w"]>60 or c["h"]>44: fail(f"collisionFootprint sınır dışı: {label}")
    return out
def build(source,out):
    r=Reader(source)
    try:
        master=json_obj(r.read("MASTER_MANIFEST.json"),"MASTER_MANIFEST.json")
        if master.get("schemaVersion") not in {"1.0.0","1.1.0","1.2.0"}: fail("Kaynak kütüphane şeması desteklenmiyor")
        pkgs=master.get("packages")
        if not isinstance(pkgs,list) or not pkgs: fail("MASTER_MANIFEST packages eksik")
        out.mkdir(parents=True,exist_ok=True); assets=[]; seen=set(); source_svgs=0; stateful=0; report_pkgs=[]
        for p in pkgs:
            if not isinstance(p,dict): fail("Paket manifest kaydı nesne olmalı")
            mpath=safe_path(p.get("path"),"package manifest"); pm=json_obj(r.read(mpath),mpath); pkgdir=posixpath.dirname(mpath)
            arr=pm.get("assets")
            if not isinstance(arr,list): fail(f"Paket assets listesi yok: {mpath}")
            if p.get("assetCount") is not None and p["assetCount"]!=len(arr): fail(f"assetCount uyuşmazlığı: {mpath}")
            if p.get("packageId") and p["packageId"]!=pm.get("packageId"): fail(f"packageId uyuşmazlığı: {mpath}")
            for a in arr:
                if not isinstance(a,dict): fail(f"Asset kaydı nesne değil: {mpath}")
                aid,ver=a.get("assetId"),a.get("version")
                if not isinstance(aid,str) or not ID_RE.fullmatch(aid) or not isinstance(ver,str) or not ID_RE.fullmatch(ver): fail(f"assetId/version geçersiz: {mpath}")
                if (aid,ver) in seen: fail(f"Yinelenen assetId@version: {aid}@{ver}")
                seen.add((aid,ver))
                src=safe_path(a.get("file"),aid); fmt=str(a.get("format",Path(src).suffix[1:])).lower()
                if fmt not in {"png","webp","svg"} or Path(src).suffix.lower()!="."+fmt: fail(f"Format/dosya uzantısı uyuşmuyor: {aid}")
                w,h=a.get("widthPx"),a.get("heightPx"); fw,fh=a.get("footprintW"),a.get("footprintH")
                if not all(isinstance(x,(int,float)) and not isinstance(x,bool) for x in (w,h,fw,fh)) or not (0<w<=8192 and 0<h<=8192 and 0<fw<=60 and 0<fh<=44): fail(f"Boyut/footprint geçersiz: {aid}")
                anchor=norm_anchor(a.get("anchor","center"),aid)
                vw=a.get("visualFootprintW",fw); vh=a.get("visualFootprintH",fh)
                if not all(isinstance(x,(int,float)) and 0<x<=m for x,m in ((vw,60),(vh,44))): fail(f"Visual footprint geçersiz: {aid}")
                layer=a.get("renderLayer","object")
                if layer not in LAYERS: fail(f"renderLayer tanınmıyor: {aid}={layer}")
                placement=a.get("placementType","floor")
                if placement not in PLACEMENTS: fail(f"placementType tanınmıyor: {aid}={placement}")
                rotations=a.get("allowedRotations",[0,90,180,270]); default=a.get("defaultRotation",0)
                if not isinstance(rotations,list) or not rotations or len(rotations)>360 or any(not isinstance(x,int) or isinstance(x,bool) or not 0<=x<=359 for x in rotations) or len(set(rotations))!=len(rotations): fail(f"allowedRotations geçersiz: {aid}")
                if not isinstance(default,(int,float)) or isinstance(default,bool) or not 0<=default<360 or default not in rotations: fail(f"defaultRotation allowedRotations dışında: {aid}")
                main_path,_,dims,_=copy_file(r,pkgdir,src,out,aid,ver,a.get("sha256Png"))
                if dims and dims!=(w,h): fail(f"PNG gerçek ölçüsü metadata ile uyuşmuyor: {aid}")
                source_svg=a.get("sourceFile"); source_file_path=None
                if source_svg:
                    source_file_path,_,_,_=copy_file(r,pkgdir,source_svg,out,aid,ver,a.get("sha256Svg")); source_svgs+=1
                tags=a.get("tags",[])
                if not isinstance(tags,list) or len(tags)>64 or any(not isinstance(t,str) or len(t)>48 for t in tags): fail(f"tags geçersiz: {aid}")
                raw_variants=a.get("variants",[])
                if not isinstance(raw_variants,list) or len(raw_variants)>64: fail(f"variants geçersiz: {aid}")
                variants=[]; state_options=[]
                if raw_variants and all(isinstance(v,str) for v in raw_variants):
                    if raw_variants!=["default"]: state_options=raw_variants
                elif raw_variants:
                    for v in raw_variants:
                        if not isinstance(v,dict) or not isinstance(v.get("id"),str) or not ID_RE.fullmatch(v["id"]): fail(f"Varyant metadata geçersiz: {aid}")
                        vp,_,_,vf=copy_file(r,pkgdir,v.get("file"),out,aid,ver,v.get("sha256"))
                        if v.get("format",vf)!=vf: fail(f"Varyant formatı uyuşmuyor: {aid}/{v['id']}")
                        variants.append({"id":v["id"],"file":vp,"format":vf})
                if len(set(state_options))!=len(state_options) or any(not ID_RE.fullmatch(x) for x in state_options): fail(f"stateOptions geçersiz: {aid}")
                if state_options: stateful+=1
                gp=norm_gameplay(a.get("gameplayProperties"),float(fw),float(fh),anchor,aid)
                item={"assetId":aid,"version":ver,"name":str(a.get("name") or aid)[:100],"category":str(a.get("category") or "diger")[:64],"file":main_path,"format":fmt,"widthPx":int(w),"heightPx":int(h),"footprintW":float(fw),"footprintH":float(fh),"visualFootprintW":float(vw),"visualFootprintH":float(vh),"anchor":anchor,"defaultRotation":default,"allowedRotations":rotations,"placementType":placement,"renderLayer":LAYERS[layer],"variants":variants,"stateOptions":state_options,"tags":tags,"gameplayProperties":gp}
                if source_file_path: item["sourceFile"]=source_file_path
                assets.append(item)
            sm=out/"source-manifests"; sm.mkdir(exist_ok=True); (sm/(Path(mpath).parent.name+".json")).write_bytes(r.read(mpath))
            report_pkgs.append({"packageId":pm.get("packageId"),"assetCount":len(arr),"manifest":mpath})
        if master.get("assetCount") is not None and master["assetCount"]!=len(assets): fail(f"MASTER_MANIFEST assetCount uyuşmuyor: {master['assetCount']} != {len(assets)}")
        if master.get("packageCount") is not None and master["packageCount"]!=len(pkgs): fail("MASTER_MANIFEST packageCount uyuşmuyor")
        manifest={"manifestVersion":1,"assets":sorted(assets,key=lambda x:(x["assetId"],x["version"]))}
        compact=json.dumps(manifest,ensure_ascii=False,separators=(",",":")).encode()
        if len(compact)>MAX_MANIFEST: fail(f"Manifest 4 MiB sınırını aşıyor: {len(compact)}")
        (out/"manifest.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2),encoding="utf-8")
        (out/"source-manifests"/"MASTER_MANIFEST.json").write_text(json.dumps(master,ensure_ascii=False,indent=2),encoding="utf-8")
        report={"status":"prepared","sourceLibraryId":master.get("libraryId"),"sourceLibraryVersion":master.get("libraryVersion"),"packageCount":len(pkgs),"assetCount":len(assets),"sourceSvgCount":source_svgs,"stateOptionAssetCount":stateful,"manifestBytes":len(compact),"storageBucket":"gm-scene-assets","packages":report_pkgs}
        (out/"import-report.json").write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding="utf-8")
        return manifest,report
    finally: r.close()
def request(url,key,method,data=None,content_type=None,extra=None):
    h={"apikey":key,"Authorization":"Bearer "+key}
    if content_type: h["Content-Type"]=content_type
    h.update(extra or {})
    req=urllib.request.Request(url,data=data,headers=h,method=method)
    try:
        with urllib.request.urlopen(req,timeout=90) as resp: return resp.read()
    except urllib.error.HTTPError as e:
        raise ImportFailure(f"HTTP {e.code} {method} {url}: {e.read().decode('utf-8','replace')[:800]}")
def publish(out,manifest):
    base=os.environ.get("SUPABASE_URL","").rstrip("/"); key=os.environ.get("SUPABASE_SERVICE_ROLE_KEY","")
    if not base.startswith("https://") or not key: fail("--publish için SUPABASE_URL ve SUPABASE_SERVICE_ROLE_KEY gerekli")
    uploaded=0; verified=0
    for p in sorted((out/"assets").rglob("*")):
        if not p.is_file(): continue
        rel=p.relative_to(out/"assets").as_posix(); obj="assets/"+rel; data=p.read_bytes()
        mime=mimetypes.guess_type(p.name)[0] or "application/octet-stream"
        url=base+"/storage/v1/object/gm-scene-assets/"+urllib.parse.quote(obj,safe="/")
        try: request(url,key,"POST",data,mime,{"cache-control":"31536000","x-upsert":"false"}); uploaded+=1
        except ImportFailure as e:
            if "HTTP 409" not in str(e) and "HTTP 400" not in str(e): raise
            current=request(base+"/storage/v1/object/public/gm-scene-assets/"+urllib.parse.quote(obj,safe="/"),key,"GET")
            if digest(current)!=digest(data): fail(f"Aynı asset sürümünde Storage dosyası değiştirilemez: {obj}")
            verified+=1
    body=json.dumps({"p_manifest":manifest},ensure_ascii=False,separators=(",",":")).encode()
    result=request(base+"/rest/v1/rpc/s02_scene_asset_manifest_publish_v1",key,"POST",body,"application/json")
    return {"uploadedFiles":uploaded,"verifiedExistingFiles":verified,"rpcResult":json.loads(result.decode())}
def main():
    ap=argparse.ArgumentParser(description="GM Masası obje kütüphanesini doğrular ve Asset Manifest V1'e dönüştürür.")
    ap.add_argument("source",type=Path); ap.add_argument("--output",type=Path,default=Path("dist/gm-scene-assets")); ap.add_argument("--publish",action="store_true")
    a=ap.parse_args()
    try:
        if a.output.exists(): shutil.rmtree(a.output)
        m,r=build(a.source,a.output); p=publish(a.output,m) if a.publish else None
        print(json.dumps({"report":r,"publish":p},ensure_ascii=False,indent=2)); return 0
    except (ImportFailure,OSError,zipfile.BadZipFile) as e:
        print("ASSET IMPORT FAILED: "+str(e),file=sys.stderr); return 2
if __name__=="__main__": raise SystemExit(main())
