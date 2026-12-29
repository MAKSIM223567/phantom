// Safari / Home Screen only. Prepare a local file using this game's keys.
function phoneFile(){
 const data={};
 if(!persist())throw Error();
 for(const key of [SAVEKEY,'requiem-ascension-settings',...Array.from({length:5},(_,i)=>SLOT_PREFIX+(i+1))]){
  const raw=localStorage.getItem(key);if(raw==null)continue;
  if(key.startsWith(SLOT_PREFIX)&&slotState(Number(key.slice(-1))).state!=='ready')continue;
  data[key]=raw
 }
 if(!data[SAVEKEY])throw Error();
 return JSON.stringify({format:'PHANTOM/1',data})
}
$('iphoneExport').onclick=async()=>{
 const status=$('settingsStatus');
 try{
  const file=new File([phoneFile()],'PHANTOM-save.json',{type:'application/json'});
  if(navigator.canShare?.({files:[file]})){
   await navigator.share({files:[file]});return
  }
  const link=document.createElement('a'),url=URL.createObjectURL(file);
  link.href=url;link.download=file.name;document.body.appendChild(link);link.click();link.remove();
  setTimeout(()=>URL.revokeObjectURL(url),60000)
 }catch(e){if(e.name!=='AbortError')status.textContent='Не удалось сохранить файл. Повтори попытку в том же окне.'}
};
