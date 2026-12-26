import asyncio
from playwright.async_api import async_playwright
D='/mnt/user-data/outputs/gm_scene/'
async def main():
    out=[]
    async with async_playwright() as p:
        b=await p.chromium.launch();ctx=await b.new_context(viewport={'width':1280,'height':800},offline=True);reqs=[]
        ctx.on('request',lambda r:reqs.append(r.url) if not r.url.startswith(('file:','blob:','data:')) else None)
        pg=await ctx.new_page();errs=[];pg.on('pageerror',lambda e:errs.append(str(e)));pg.on('console',lambda m:errs.append(m.text) if m.type=='error' else None)
        await pg.goto('file://'+D+'gm_scene_demo.html');await pg.wait_for_selector('#map svg')
        out.append(('Çevrimdışı açılış, dış istek ve konsol hatası yok',not reqs and not errs,f'istek {len(reqs)}, hata {errs[:2]}'))
        for w,h in [(1280,800),(768,1024),(390,844)]:
            await pg.set_viewport_size({'width':w,'height':h});await pg.wait_for_timeout(120)
            m=await pg.evaluate('()=>({sw:document.documentElement.scrollWidth,iw:innerWidth,mw:document.querySelector("#map svg").getBoundingClientRect().width})')
            out.append((f'{w}px ekran: yatay kaydırma yok, harita geniş',m['sw']<=m['iw'] and m['mw']>=.6*w,f"harita {round(m['mw'])}px"))
        await pg.set_viewport_size({'width':1280,'height':800})
        for t in ['orman','magara','han','zindan']:
            await pg.select_option('#type',t);await pg.wait_for_timeout(80)
            await pg.select_option('#kind','pc');await pg.fill('#ename','Raziel');await pg.click('#add')
            await pg.select_option('#kind','object');await pg.select_option('#otype','chest');await pg.fill('#ename','');await pg.click('#add')
            r0=await pg.evaluate('()=>__scene().entities.map(e=>[e.id,e.x,e.y])')
            # 100% iken .fine gizli
            d0=await pg.evaluate('()=>{const f=document.querySelector(".fine");return f?getComputedStyle(f).display:"yok"}')
            await pg.click('#zin');await pg.click('#zin')
            z=await pg.evaluate('()=>({w:document.querySelector("#map svg").getBoundingClientRect().width,cls:document.querySelector("#map svg").getAttribute("class"),fine:(()=>{const f=document.querySelector(".fine");return f?getComputedStyle(f).display:"yok"})(),lbl:document.getElementById("zreset").textContent})')
            ok=d0=='none' and z['cls']=='zoom' and z['fine']!='none' and z['w']>1500
            # yakınlaştırılmışken sürükleme
            loc=pg.locator('.ent[data-id="e-1"]');await loc.scroll_into_view_if_needed();bx=await loc.bounding_box();cx,cy=bx['x']+bx['width']/2,bx['y']+bx['height']/2
            await pg.mouse.move(cx,cy);await pg.mouse.down();await pg.mouse.move(cx+90,cy+40,steps=6);await pg.mouse.up()
            r1=await pg.evaluate('()=>__scene().entities.find(e=>e.id==="e-1")')
            moved=(r1['x'],r1['y'])!=(r0[0][1],r0[0][2])
            await pg.screenshot(path=f'/tmp/zoom_{t}.png')
            await pg.click('#zout');await pg.click('#zout');z2=await pg.evaluate('()=>({c:document.querySelector("#map svg").getAttribute("class"),l:document.getElementById("zreset").textContent})')
            out.append((f'{t}: 100%→{z["lbl"]} yakınlaştırma, ince detaylar açılıyor, sürükleme çalışıyor, geri dönüş',ok and moved and z2['c']=='' and z2['l']=='100%',f"detay {d0}→{z['fine']}, genişlik {round(z['w'])}px, sürükleme {r0[0][1]},{r0[0][2]}→{r1['x']},{r1['y']}, geri sınıf '{z2['c']}'"))
        # düzenleme + JSON, yakınlaştırmadan bağımsız
        await pg.click('#exp');js=await pg.input_value('#json')
        await pg.locator('.ent[data-id="e-2"]').dispatch_event('pointerdown');await pg.fill('#selname','Altın Sandık');await pg.click('#del');n=await pg.evaluate('()=>__scene().entities.length')
        await pg.fill('#json',js);await pg.click('#imp');back=await pg.evaluate('()=>JSON.stringify(__scene())')
        out.append(('Ad değiştirme, silme, JSON dışa/içe aktarma bozulmadı',n==1 and back==js,f'{len(js)} bayt'))
        await pg.fill('#json','{"x"');await pg.click('#imp');m=await pg.text_content('#msg')
        out.append(('Bozuk JSON reddi',m.startswith('Geçersiz sahne dosyası'),m))
        await pg.fill('#seed','DAHAKA-001');await pg.select_option('#type','han');await pg.click('#gen');a=await pg.evaluate('()=>document.getElementById("map").innerHTML');await pg.click('#gen');c=await pg.evaluate('()=>document.getElementById("map").innerHTML')
        out.append(('Aynı seed, her açılışta aynı ayrıntılı çizim',a==c,f'{len(a)//1024} KB'))
        await b.close()
    for n,ok,d in out:print('GEÇTİ' if ok else 'KALDI',n,'→',d)
asyncio.run(main())
