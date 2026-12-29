// Runs inside the game closure. Save data lives under Application Support and
// is independent of the path iOS assigns to the app bundle after an update.
const nativePort=window.webkit.messageHandlers.phantom;
const postNative=(cmd,data={})=>nativePort.postMessage({cmd,...data});
const localStorage={
 data:window.__phantomSeed||{},
 getItem(k){return Object.hasOwn(this.data,k)?this.data[k]:null},
 setItem(k,v){
  if(this.data[k]===v)return;
  postNative('store',{key:k,value:v});
  this.data[k]=v
 }
};
function connectPhone(){
 const status=t=>{$('settingsStatus').textContent=t;storageStatus(t)};
 window.phantomStatus=status;
 window.phantomSleep=()=>{preservePage();if(ctx?.state==='running')ctx.suspend().catch(()=>{})};
 window.phantomWake=()=>{returnToPage();if(ctx&&ctx.state!=='closed')ctx.resume().catch(()=>{})};
 window.phantomImport=files=>{
  try{
   const next={};
   if(!files||!Object.hasOwn(files,SAVEKEY))throw Error();
   for(const [key,value] of Object.entries(files)){
    if(typeof value!=='string')throw Error();
    const item=parseGameData(value);
    if(!profileObject(item))throw Error();
    if(key===SAVEKEY){
      if(!normalizeProfile(item,true))throw Error()
    }else if(key==='requiem-ascension-settings'){
      if(!Number.isFinite(item.sv)||item.sv<0||item.sv>1)throw Error()
    }else if(key.startsWith(SLOT_PREFIX)&&/^[1-5]$/.test(key.slice(SLOT_PREFIX.length))){
      if(!normalizeProfile(item.save,true))throw Error()
    }else throw Error();
    next[key]=JSON.stringify(item)
   }
   const v=parseGameData(next[SAVEKEY]);
   chooseAction('Заменить прогресс, настройки и слоты? В файле '+v.coins+' монет'+(v.run?' и волна '+v.run.wave:'')+'.','Перенести',ok=>{
    if(ok)postNative('replace',{files:next})
   })
  }catch{status('Не удалось проверить файл PHANTOM. Прогресс не изменён.')}
 };
 $('iphoneImport').onclick=()=>postNative('pick');
 $('iphoneExport').onclick=()=>{if(persist())postNative('export')};
 postNative('ready',{count:Object.keys(kinds).length})
}
