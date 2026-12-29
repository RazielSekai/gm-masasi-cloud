#!/usr/bin/env python3
import hashlib, importlib.util, json, struct, tempfile, unittest, zipfile
from pathlib import Path
HERE=Path(__file__).resolve().parent
SPEC=importlib.util.spec_from_file_location("import_asset_library",HERE/"import_asset_library.py")
MOD=importlib.util.module_from_spec(SPEC); SPEC.loader.exec_module(MOD)
def png():
 return b"\x89PNG\r\n\x1a\n"+b"\x00\x00\x00\x0dIHDR"+struct.pack(">II",1,1)+b"\x08\x06\x00\x00\x00"+b"\x00\x00\x00\x00"
class ImportTests(unittest.TestCase):
 def archive(self,root,bad=False,unsafe=False):
  zpath=root/"src.zip"; image=png()
  svg=(b'<svg xmlns="http://www.w3.org/2000/svg"><rect width="1" height="1"/></svg>' if not unsafe else b'<svg xmlns="http://www.w3.org/2000/svg"><script/></svg>')
  p={"schemaVersion":"1.2.0","packageId":"test-pack","assets":[{"assetId":"prop_test_chest_01","version":"1.0.0","name":"Sandık","category":"mobilya","file":"assets/chest.png","sourceFile":"assets/chest.svg","format":"png","widthPx":1,"heightPx":1,"footprintW":2,"footprintH":1,"visualFootprintW":2.2,"visualFootprintH":1.2,"anchor":"center","defaultRotation":0,"allowedRotations":[0,90,180,270],"renderLayer":"object","placementType":"floor","variants":["closed","open_empty"],"tags":["sandık"],"gameplayProperties":{"blocksMovement":True,"providesCover":"half","collisionFootprintW":1.5,"collisionFootprintH":0.8},"sha256Png":"0"*64 if bad else hashlib.sha256(image).hexdigest(),"sha256Svg":hashlib.sha256(svg).hexdigest()}]}
  master={"schemaVersion":"1.2.0","libraryId":"test","libraryVersion":"1.2.0","packageCount":1,"assetCount":1,"packages":[{"packageId":"test-pack","path":"packs/p01/manifest.json","assetCount":1}]}
  with zipfile.ZipFile(zpath,"w") as z:
   z.writestr("root/MASTER_MANIFEST.json",json.dumps(master)); z.writestr("root/packs/p01/manifest.json",json.dumps(p)); z.writestr("root/packs/p01/assets/chest.png",image); z.writestr("root/packs/p01/assets/chest.svg",svg)
  return zpath
 def test_normalizes_source_metadata(self):
  with tempfile.TemporaryDirectory() as td:
   root=Path(td); m,r=MOD.build(self.archive(root),root/"out"); a=m["assets"][0]; gp=a["gameplayProperties"]
   self.assertEqual(r["assetCount"],1); self.assertEqual(a["anchor"],{"x":.5,"y":.5})
   self.assertEqual(a["renderLayer"],"fiziksel-nesne"); self.assertEqual(a["placementType"],"floor"); self.assertTrue(a["sourceFile"].endswith("chest.svg"))
   self.assertEqual(a["visualFootprintW"],2.2); self.assertEqual(a["stateOptions"],["closed","open_empty"]); self.assertEqual(a["variants"],[])
   self.assertTrue(gp["providesCover"]); self.assertEqual(gp["coverLevel"],"half")
   self.assertEqual(gp["collisionFootprint"],{"x":-.75,"y":-.4,"w":1.5,"h":.8})
   self.assertTrue((root/"out"/a["file"]).is_file())
 def test_rejects_hash_mismatch(self):
  with tempfile.TemporaryDirectory() as td:
   with self.assertRaisesRegex(MOD.ImportFailure,"SHA-256"): MOD.build(self.archive(Path(td),bad=True),Path(td)/"out")
 def test_rejects_unsafe_svg(self):
  with tempfile.TemporaryDirectory() as td:
   with self.assertRaisesRegex(MOD.ImportFailure,"Güvensiz SVG"): MOD.build(self.archive(Path(td),unsafe=True),Path(td)/"out")
if __name__=="__main__": unittest.main(verbosity=2)
