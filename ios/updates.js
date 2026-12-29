function phoneUpdates(){
 const check=$('patchCheck'),apply=$('patchApply'),back=$('patchBack'),auto=$('patchAuto');
 let details={};
 const busy=()=>running||settingsWasRunning||paused||!!choiceAction;
 // The native updater verifies and stages the payload. Apply it only from the
 // idle title screen, and only while the user still has automatic updates on.
 const cover=$('cover'),panels=['settingscover','shopcover','rostercover','deathcover','steelRoom','widePanel'];
 const atHome=()=>!document.hidden&&!pageSealed&&!running&&!paused&&!runActive&&!settingsWasRunning&&
  cover.dataset.home==='1'&&!cover.classList.contains('hidden')&&!cover.classList.contains('pause-mode')&&
  panels.every(id=>$(id).classList.contains('hidden'));
 let timer=0,task=null,later='',lastTouch=performance.now(),nextCheck=0,failures=0;
 const touches=new Set();
 function userInput(e){
  lastTouch=performance.now();
  if(e.type==='pointerdown')touches.add(e.pointerId);
  else if(e.type!=='keydown')touches.delete(e.pointerId)
 }
 for(const type of ['pointerdown','pointerup','pointercancel','keydown'])document.addEventListener(type,userInput,true);
 function arm(ms){
  clearTimeout(timer);
  timer=setTimeout(tick,ms)
 }
 function eligible(v){
  return details.auto&&!details.checking&&details.pending===v&&v&&v!==later&&atHome()
 }
 function promptInstall(version){
  const no=$('confirmNo'),yes=$('confirmYes'),original=no.textContent;
  const item={version,until:performance.now()+6000,suspended:false};
  item.finish=ok=>{
   no.textContent=original;
   task=null;
   if(item.suspended||document.hidden||pageSealed||!eligible(version)){
    if(details.auto)arm(1500);
    return
   }
   later=version;
   clearTimeout(timer);
   if(ok&&(!saveDirty||persist()))postNative('apply',{version})
  };
  task=item;
  chooseAction('PHANTOM '+version+' загружена. Игра сохранит резервную копию прогресса и запустит обновление.','Обновить (6)',item.finish);
  no.textContent='Позже';
  arm(250)
 }
 function tick(){
  const now=performance.now();
  if(task){
   if(choiceAction!==task.finish){task=null;return}
   if(!eligible(task.version)){task.suspended=true;decide(false);return}
   if(touches.size)task.until=Math.max(task.until,now+1500);
   const seconds=Math.ceil((task.until-now)/1000);
   if(seconds<=0){decide(true);return}
   $('confirmYes').textContent='Обновить ('+seconds+')';
   arm(250);return
  }
  if(!details.auto||details.checking)return;
  if(details.pending){
   if(details.pending===later)return;
   if(eligible(details.pending)&&!choiceAction&&!touches.size&&now-lastTouch>=1500)promptInstall(details.pending);
   else arm(1500);
   return
  }
  // Recover from a failed launch-time request without interrupting gameplay.
  if(now>=nextCheck&&atHome()&&!choiceAction){
   nextCheck=now+900000;postNative('check')
  }
  arm(Math.max(15000,nextCheck-now))
 }
 document.addEventListener('visibilitychange',()=>{
  touches.clear();lastTouch=performance.now();
  if(document.hidden&&task&&choiceAction===task.finish){task.suspended=true;decide(false)}
  if(!document.hidden&&details.auto)arm(1600)
 });
 function syncTimer(){
  if(task){tick();return}
  clearTimeout(timer);
  if(!details.auto||details.checking)return;
  if(!details.pending){
   const network=/Нет связи|Загрузка прервана/.test(details.text||'');
   failures=network?Math.min(5,failures+1):0;
   nextCheck=performance.now()+(network?Math.min(900000,60000*2**(failures-1)):900000);
   arm(network?Math.min(900000,60000*2**(failures-1)):900000)
  }else if(details.pending!==later)arm(1600)
 }
 window.phantomUpdate=state=>{
  details=state;
  const build=document.querySelector?.('meta[name="phantom-game"]')?.content?.split('/')[1];
  $('patchVersion').textContent=state.version+(build?' · '+build:'');
  $('patchStatus').textContent=state.text+(state.pending&&busy()?' Открой настройки из главного меню.':'');
  auto.textContent=state.auto?'Авто · вкл':'Авто · выкл';
  auto.setAttribute('aria-pressed',String(state.auto));
  check.disabled=state.checking;
  check.textContent=state.checking?'Проверка…':'Проверить';
  apply.hidden=!state.pending;apply.disabled=busy()||state.checking;
  back.hidden=!state.previous;back.disabled=busy()||state.checking;
  const label=$('patchHint');
  if(label)label.hidden=!state.pending;
  if(state.auto&&state.pending&&!state.checking&&!busy()&&later!==state.pending){
   $('patchStatus').textContent='Версия '+state.pending+' загружена. Вернись в главное меню для автообновления или нажми «Применить».'
  }
  syncTimer()
 };
 check.onclick=()=>postNative('check');
 auto.onclick=()=>postNative('auto');
 const change=(cmd,version)=>{
  if(busy()||details.checking||!version)return;
  chooseAction('Запустить версию '+version+'? Игра сохранит резервную копию прогресса и вернётся в меню.',cmd==='apply'?'Применить':'Откатить',ok=>{
   if(!ok||busy())return;
   if(saveDirty&&!persist())return;
   postNative(cmd,{version})
  })
 };
 apply.onclick=()=>change('apply',details.pending);
 back.onclick=()=>change('rollback',details.previous);
}
