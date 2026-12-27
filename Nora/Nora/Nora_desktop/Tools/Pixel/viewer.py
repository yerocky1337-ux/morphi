"""Bundle Nora's own Three.js pet viewer with the Pixel asset. No network."""
from pathlib import Path
import base64,json,sys
out=Path(__file__).resolve().parent
root=Path(sys.argv[1]) if len(sys.argv)>1 else out.parent.parent/'Resources/Pet3D'
assets={}
for path in ['vendor/three.module.js','vendor/BufferGeometryUtils.js','vendor/GLTFLoader.js',
             'vendor/RoomEnvironment.js','pet-effects.js','pet-gaze.js','models/Pixel.glb','pet.js']:
    src=(out/'Pixel.glb') if path.endswith('glb') and (out/'Pixel.glb').exists() else root/path
    assets[path]=base64.b64encode(src.read_bytes()).decode()
license=(root/'teddy/vendor/LICENSE')
if not license.exists(): license=out.parent/'Chibi Bear Studio/vendor/LICENSE'
html="""<!doctype html>
<html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Пиксель · Нора</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:#f8f6f0;color:#28231f;font:16px -apple-system,BlinkMacSystemFont,Arial,sans-serif}
main{width:min(980px,94%);margin:clamp(16px,5vh,80px) auto;display:grid;grid-template-columns:1fr minmax(295px,36%);gap:22px;align-items:center}
figure{margin:0;text-align:center;position:sticky;top:15px;isolation:isolate;border-radius:26px;background:radial-gradient(ellipse at 48% 42%,#fffdfa,#f2eddf);overflow:hidden}
figure:before{content:"";position:absolute;z-index:-1;background:radial-gradient(closest-side,#71400a31,transparent);width:74%;height:13%;top:75%;left:13%}
canvas{display:block;width:100%;aspect-ratio:1.04;touch-action:manipulation}
figcaption{padding:10px 0 24px;color:#62584b;font-variant-numeric:tabular-nums}
h1{font-size:38px;letter-spacing:-1px;margin:6px 0 14px}
nav{display:grid;grid-template-columns:1fr 1fr;gap:6px}
button{color:inherit;text-align:left;background:#fffefa;border:1px solid #e6dfd5;border-radius:12px;padding:10px 12px;min-height:44px;font:inherit;cursor:pointer}
button:hover{background:#ffead2}button[aria-pressed=true]{background:#35271f;color:#fff}
button:focus-visible{outline:3px solid #b04702}#pause{margin-top:12px;text-align:center;width:100%;font-weight:600}
@media(max-width:720px){main{grid-template-columns:1fr;gap:8px;margin-top:8px}figure{top:0;z-index:1}canvas{height:min(40svh,85vw)}h1{font-size:27px}figcaption{padding:6px 0 10px}}
</style></head>
<body><main><figure><canvas id="stage" aria-label="Трёхмерная модель Пикселя"></canvas>
<figcaption id="status" role="status">Загружаю модель…</figcaption></figure>
<section><h1>Пиксель</h1><nav aria-label="Анимации"></nav><button id="pause">Пауза</button></section>
</main><script type="module">
const files=PAYLOAD, urls={};
const status=document.querySelector('#status'), pause=document.querySelector('#pause');
try{
for(const [path,data] of Object.entries(files)){
  const bytes=Uint8Array.from(atob(data),c=>c.charCodeAt(0));
  const js=path.endsWith('.js');
  let body=js?new TextDecoder().decode(bytes):bytes;
  if(js)for(const [key,url] of Object.entries(urls)){
    for(const ref of ['./'+key,'./'+key.split('/').pop(),key])body=body.replaceAll("'"+ref+"'", "'"+url+"'");
  }
  urls[path]=URL.createObjectURL(new Blob([body],{type:js?'text/javascript':'model/gltf-binary'}));
  delete files[path];
}
await import(urls['pet.js']);
const api=window.petAPI;
if(!await api.load('pet3d-pixel'))throw Error('Не удалось загрузить модель');
let paused=false;
const sync=()=>{api.setPaused(document.hidden||paused);pause.textContent=paused?'Продолжить':'Пауза'};
document.addEventListener('visibilitychange',sync);
pause.onclick=()=>{paused=!paused;sync()};
const titles={Idle:'Дыхание',Wave:'Помахать',Walk:'Ходьба',Run:'Бег',Happy_Jump:'Прыжок',Dance:'Танец',Squint:'Прищур',Wink:'Подмигнуть',Blink:'Моргание',Blink_Twice:'Дважды',Nod:'Кивок',Look_Around:'Оглянуться',Click_React:'Погладить',Love:'Сердечко',Fall_Land:'Приземление',Stretch:'Потянуться',Yawn:'Зевнуть',Sit:'Присесть',Sleep:'Сон'};
const nav=document.querySelector('nav');
for(const [clip,label] of Object.entries(titles)){
  const button=document.createElement('button');
  button.textContent=label;
  button.onclick=()=>{
    if(!api.playLoop(clip,true))throw Error(clip);
    for(const b of nav.children)b.setAttribute('aria-pressed',String(b===button));
    status.textContent=label+' · '+DURATIONS[clip]+' кадров · 60 кадр/с';
    paused=false;sync()
  };
  nav.append(button);
}
nav.firstChild.click();
document.querySelector('canvas').onclick=()=>api.play('Click_React');
}catch(e){status.textContent=String(e)}
</script></body></html>"""
html=html.replace('PAYLOAD',json.dumps(assets)).replace('DURATIONS', (out/'clips.json').read_text())
(out/'Pixel.html').write_text(html.replace('</head>','<!-- Three.js\n'+license.read_text()+'-->\n</head>'))
