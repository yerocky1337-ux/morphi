"""Create a standalone offline review from the native demo's screenshots."""
from base64 import b64encode
import json
from pathlib import Path

root = Path(__file__).resolve().parent
capture = root / "screenshots"
payload = json.loads((capture / "navigation.json").read_text())
screens = {
    name: b64encode((capture / (name + ".png")).read_bytes()).decode("ascii")
    for name in payload["hotspots"]
}
payload["screens"] = screens

html = """<!doctype html>
<html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Nora · Демо в браузере</title><style>
:root{color-scheme:dark;font:14px -apple-system,BlinkMacSystemFont,sans-serif;background:#161820;color:#f5f6fa;--control:#282c38;--edge:#3d4353;--focus:#ff9ca7}
:root[data-theme=light]{color-scheme:light;background:#f0f2f8;color:#1b2030;--control:#fff;--edge:#cbd2e2;--focus:#a0274e}
body{margin:0;padding:16px} main{max-width:1440px;margin:auto}
header{display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-bottom:12px}
header strong{font-size:17px} button,select{font:inherit}
header button,select{padding:6px 10px;color:inherit;background:var(--control);border:1px solid var(--edge);border-radius:14px}
button:focus-visible,select:focus-visible{outline:2px solid var(--focus);outline-offset:2px}
#stage{position:relative;overflow:hidden;border:1px solid var(--edge);border-radius:16px;background:var(--control)}
#picture{display:block;width:100%;height:auto}
#hotspots{position:absolute;inset:0}
#hotspots button{position:absolute;border:1px solid transparent;background:transparent;border-radius:6px;cursor:pointer}
#hotspots button:hover{background:#8882}
</style></head>
<body><main><header><strong>Nora · Макет интерфейса</strong>
<button type="button" id="back">Назад</button><label for="section">Раздел</label><select id="section"></select>
<button type="button" id="theme">Сменить тему</button><span id="sizeBar" hidden>
<label for="size">Размер «Фокуса»</label><select id="size"><option value="compact">Компактный</option>
<option value="medium">Средний</option><option value="wide">Широкий</option></select></span></header>
<div id="stage"><img id="picture" width="1440" height="900" alt=""><div id="hotspots"></div></div>
</main>
<script id="fixtures" type="application/json">__DATA__</script>
<script id="demo-logic">
const initial = {page:"today", history:[], light:false, size:"medium"};
function transition(state, action, names) {
  if (action.type === "page" && names.includes(action.name) && action.name !== state.page)
    return {...state, page:action.name, history:[...state.history, state.page]};
  if (action.type === "back" && state.history.length)
    return {...state, page:state.history.at(-1), history:state.history.slice(0,-1)};
  if (action.type === "theme") return {...state, light:!state.light};
  if (action.type === "size" && ["compact","medium","wide"].includes(action.size))
    return {...state, size:action.size};
  return state;
}
function screenKey(state) {
  let key = state.page;
  if (key === "today" && state.history.length) key += "-back";
  if (key === "widgets" && state.size !== "medium") key += "-" + state.size;
  return key + (state.light ? "-light" : "");
}
if (typeof document !== "undefined") {
  const data=JSON.parse(document.getElementById("fixtures").textContent);
  const labels=new Map(data.pages);
  const names=[...labels.keys()];
  const sizes=["compact","medium","wide"];
  const get=id=>document.getElementById(id);
  const picture=get("picture"), section=get("section"), size=get("size"), hotspots=get("hotspots");
  let state=initial;
  for (const [name, label] of labels) section.add(new Option(label,name));
  function change(action){state=transition(state,action,names);render()}
  function hot(hit,isSidebar){
    const [type,value]=hit.action.split(":");
    const action={type,name:value,size:sizes[Number(value)]};
    const [[x,y],[w,h]]=hit.rect;
    const button=document.createElement("button");
    button.type="button";button.title=hit.title;button.setAttribute("aria-label",hit.title);
    button.dataset.hotspot=hit.action;
    button.dataset.title=hit.title;
    if (isSidebar && type==="page" && value===state.page) button.setAttribute("aria-current","page");
    Object.assign(button.style,{left:x/14.4+"%",top:y/9+"%",width:w/14.4+"%",height:h/9+"%"});
    button.onclick=()=>change(action);
    hotspots.append(button);
  }
  function render(){
    document.documentElement.dataset.theme=state.light ? "light" : "dark";
    const key=screenKey(state);
    const dataURL="data:image/png;base64,"+data.screens[key];
    picture.src=dataURL;picture.alt="Макет раздела «"+labels.get(state.page)+"»";
    section.value=state.page;size.value=state.size;get("sizeBar").hidden=state.page!=="widgets";
    get("back").disabled=!state.history.length;
    const focused=hotspots.contains(document.activeElement) ? document.activeElement.dataset : null;
    hotspots.replaceChildren();
    let sidebarItems=0;
    for(const hit of data.hotspots[key]){
      const isSidebar=hit.action.startsWith("page:") && sidebarItems++ < names.length;
      hot(hit,isSidebar);
    }
    if(focused){
      const buttons=Array.from(hotspots.children);
      const candidates=buttons.filter(button=>button.dataset.hotspot===focused.hotspot);
      const next=candidates.find(button=>button.dataset.title===focused.title) || candidates[0] || section;
      next.focus({preventScroll:true});
    }
  }
  section.onchange=()=>change({type:"page",name:section.value});
  size.onchange=()=>change({type:"size",size:size.value});
  get("back").onclick=()=>change({type:"back"});
  get("theme").onclick=()=>change({type:"theme"});
  addEventListener("keydown",event=>{if(state.history.length && event.key==="["&&(event.metaKey||event.ctrlKey)){event.preventDefault();change({type:"back"})}});
  render();
}
</script></body></html>"""
(root / "Nora Browser Demo.html").write_text(
    html.replace("__DATA__", json.dumps(payload, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c"))
)
