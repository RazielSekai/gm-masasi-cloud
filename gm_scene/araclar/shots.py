import asyncio
from playwright.async_api import async_playwright
T=['orman','magara','han','zindan'];D='/mnt/user-data/outputs/gm_scene/onizleme/'
SD={'orman':'BEOWYN-SOUTH-001','magara':'DAHAKA-001','han':'NERIS-001','zindan':'DAHAKA-001'}
CL={'orman':(1000,420),'magara':(900,330),'han':(120,520),'zindan':(300,820)}
async def main():
    async with async_playwright() as p:
        b=await p.chromium.launch();pg=await b.new_page(viewport={'width':960,'height':672})
        for t in T:
            for tag,src in [('old','/tmp/old_%s.svg'%t),('new','/tmp/new_%s.svg'%t)]:
                svg=open(src,encoding='utf-8').read();await pg.set_content(f'<body style="margin:0">{svg}</body>');await pg.screenshot(path=f'/tmp/{tag}_{t}.png')
            svg=open(D+f'{t}_{SD[t]}.svg',encoding='utf-8').read()
            await pg.set_content(f'<body style="margin:0">{svg}</body>');await pg.screenshot(path=D+f'{t}_{SD[t]}.png')
            await pg.set_viewport_size({'width':2880,'height':2016});await pg.set_content(f'<body style="margin:0">{svg}</body>')
            x,y=CL[t];await pg.screenshot(path=D+f'yakin_plan_{t}.png',clip={'x':x,'y':y,'width':960,'height':640})
            await pg.set_viewport_size({'width':960,'height':672})
        await b.close()
asyncio.run(main())
