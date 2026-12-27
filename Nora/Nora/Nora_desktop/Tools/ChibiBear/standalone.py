"""Bundle the same Three.js module and GLBs into a portable offline HTML file."""
import argparse
import base64
import json
import re
from pathlib import Path

here=Path(__file__).resolve().parent
cli=argparse.ArgumentParser()
cli.add_argument("--assets",type=Path,default=here if (here/"Bear.glb").exists() else here.parent.parent/"Resources/Pet3D/teddy")
cli.add_argument("--output",type=Path,default=here/"Teddy.html")
cli.add_argument("--verify",action="store_true",help="Include the browser audit and run it when loaded")
args=cli.parse_args()
names=["vendor/three.core.js","vendor/three.module.js","vendor/BufferGeometryUtils.js",
       "vendor/GLTFLoader.js","demo.js","clips.json","Bear.glb","Props.glb"]
payload={name:base64.b64encode((args.assets/name).read_bytes()).decode("ascii") for name in names}
license_text=(args.assets/"vendor/LICENSE").read_text()
page=(here/"index.html").read_text()
page=re.sub('<script type="importmap">.*?</script>',"",page)
script="""
const files=PAYLOAD;
const bundle=window.TeddyBundle=Object.create(null);
const makeURL=(data,type)=>URL.createObjectURL(new Blob([data],{type}));
for(const [name,encoded] of Object.entries(files)){
  const bytes=Uint8Array.from(atob(encoded),ch=>ch.charCodeAt(0));
  if(name.endsWith('.js')){
    let source=new TextDecoder().decode(bytes);
    for(const [id,path] of [['three','vendor/three.module.js'],['./three.core.js','vendor/three.core.js'],
                           ['./BufferGeometryUtils.js','vendor/BufferGeometryUtils.js'],['./vendor/GLTFLoader.js','vendor/GLTFLoader.js']]){
      if(bundle[path])source=source.replaceAll("'"+id+"'","'"+bundle[path]+"'");
    }
    bundle[name]=makeURL(source,'text/javascript');
  }else{
    bundle[name]=makeURL(bytes,name.endsWith('.json')?'application/json':'model/gltf-binary');
  }
  delete files[name];
}
await import(bundle['demo.js']);
""".replace("PAYLOAD",json.dumps(payload,separators=(",",":")))
if args.verify:
    script+="""
const panel=document.createElement('pre');
Object.assign(panel.style,{position:'fixed',zIndex:100,bottom:'0',left:'0',right:'0',margin:'0',
  padding:'12px',fontSize:'14px',background:'#21202c',color:'white',maxHeight:'45vh',
  whiteSpace:'pre-wrap',wordBreak:'break-word',overflow:'auto'});
document.body.appendChild(panel);
panel.textContent='Проверяю WebGL и поведение модели…';
try {
  const result=await (async()=>{
    return TEST
  })();
  panel.textContent=result;
  panel.style.background='#07503b';
}catch(error){
  panel.style.background='#842929';
  panel.textContent=String(error)+'\\n'+error.stack;
}
""".replace("TEST",(here/"verify_web.js").read_text().split("\n",1)[1])
wrapper="""<script type="module">
try {
SCRIPT
} catch (error) {
  document.getElementById('alert').textContent=String(error);
}
</script>""".replace("SCRIPT",script.replace("</script","<\\/script"))
page=page.replace('<script type="module" src="./demo.js"></script>',wrapper)
page=page.replace("</head>","<!-- Three.js\n"+license_text+"-->\n</head>")
args.output.parent.mkdir(exist_ok=True,parents=True)
args.output.write_text(page)
print(args.output,args.output.stat().st_size,"bytes")
