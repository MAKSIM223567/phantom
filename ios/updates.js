function phoneUpdates(){
 const check=$('patchCheck'),apply=$('patchApply'),back=$('patchBack'),auto=$('patchAuto');
 let details={};
 const busy=()=>running||settingsWasRunning||paused||!!choiceAction;
 window.phantomUpdate=state=>{
  details=state;
  $('patchVersion').textContent=state.version;
  $('patchStatus').textContent=state.text+(state.pending&&busy()?' Открой настройки из главного меню.':'');
  auto.textContent=state.auto?'Авто · вкл':'Авто · выкл';
  auto.setAttribute('aria-pressed',String(state.auto));
  check.disabled=state.checking;
  check.textContent=state.checking?'Проверка…':'Проверить';
  apply.hidden=!state.pending;apply.disabled=busy()||state.checking;
  back.hidden=!state.previous;back.disabled=busy()||state.checking;
  const label=$('patchHint');
  if(label)label.hidden=!state.pending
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
