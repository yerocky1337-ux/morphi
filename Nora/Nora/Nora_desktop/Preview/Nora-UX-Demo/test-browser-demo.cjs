const {readFileSync}=require("node:fs");
const assert=require("node:assert/strict");
const vm=require("node:vm");
const path=require("node:path");
const html=readFileSync(path.join(__dirname,"Nora Browser Demo.html"),"utf8");
const fixtures=html.match(/<script id="fixtures" type="application\/json">([\s\S]*?)<\/script>/)[1];
const logic=html.match(/<script id="demo-logic">([\s\S]*?)<\/script>/)[1];
const data=JSON.parse(fixtures);
const elements=new Map();
const document={documentElement:{dataset:{}},activeElement:null,getElementById:id=>elements.get(id),createElement:()=>new Element()};
class Element {
  children=[]; dataset={}; style={}; attributes={};
  add(o){this.append(o)} append(o){this.children.push(o)} contains(o){return this.children.includes(o)}
  setAttribute(key,value){this.attributes[key]=value} replaceChildren(){this.children=[]}
  focus(){document.activeElement=this}
}
for(const id of ["fixtures","picture","section","size","hotspots","sizeBar","back","theme"]) elements.set(id,new Element());
elements.get("fixtures").textContent=fixtures;
const handlers={};
vm.runInNewContext(logic,{document,Option:class {},addEventListener:(name,listener)=>handlers[name]=listener});
const get=id=>elements.get(id);
const buttons=()=>get("hotspots").children;
const find=action=>buttons().find(button=>button.dataset.hotspot===action);
function select(id) { get("section").value=id; get("section").onchange(); }
function validate(key, section) {
  assert.equal(get("picture").src,"data:image/png;base64,"+data.screens[key]);
  assert.equal(get("section").value,section);
  assert.equal(document.documentElement.dataset.theme,key.endsWith("-light")?"light":"dark");
  assert.deepEqual(buttons().filter(b=>b.attributes["aria-current"]==="page").map(b=>b.dataset.hotspot),["page:"+section]);
  assert.equal(buttons().length,data.hotspots[key].length);
  for (const [i,hit] of data.hotspots[key].entries()) {
    const [[x,y],[w,h]]=hit.rect;
    assert.equal(buttons()[i].dataset.hotspot,hit.action);
    assert.equal(buttons()[i].style.left,x/14.4+"%");
    assert.equal(buttons()[i].style.top,y/9+"%");
    assert.equal(buttons()[i].style.width,w/14.4+"%");
    assert.equal(buttons()[i].style.height,h/9+"%");
  }
}
assert.equal(data.pages.length,23);
validate("today","today");
assert.equal(find("back"),undefined);
const ask=buttons().find(b=>b.title==="Спросить Нору");
ask.focus();ask.onclick();
validate("chat","chat");
assert.equal(document.activeElement,find("page:chat"));
select("music"); validate("music","music");
find("back").onclick();validate("chat","chat");
select("today");validate("today-back","today");
get("theme").onclick();validate("today-back-light","today");
let prevented=false;
handlers.keydown({key:"[",metaKey:true,preventDefault(){prevented=true}});
assert.equal(prevented,true);
validate("chat-light","chat");
get("back").onclick();validate("today-light","today");
for(const [page] of data.pages) {
  select(page);
  validate(page+"-light",page);
}
select("widgets");
for(const [index,variant] of ["compact","medium","wide"].entries()) {
  const key="widgets"+(variant==="medium"?"":"-"+variant);
  find("size:"+index).onclick(); validate(key+"-light","widgets");
  get("theme").onclick(); validate(key,"widgets");
  get("theme").onclick();
}
console.log("PASS: 23 screens, one active section, native geometry, both themes, Back on Overview, keyboard focus, widget sizes");
