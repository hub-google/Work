
/* Advanced organization workspace. Shared by the real and local trial modes. */
function wfOrgReviewKinds(){return [['leave','請假'],['overtime','加班'],['correction','補卡'],['swap','換班'],['availability','可排班時段'],['leave_cancellation','請假取消'],['leave_amendment','請假日期變更']];}
function wfOrgKindChecks(name,selected=null){return '<div class="flex" style="flex-wrap:wrap;gap:8px">'+wfOrgReviewKinds().map(([k,label])=>'<label><input type="checkbox" name="'+name+'" value="'+k+'" '+(selected===null||selected.includes(k)?'checked':'')+'> '+label+'</label>').join('')+'</div>';}
function wfOrgSecondaryFields(member=null){
 const units=app.data?.departments||[],selected=member?.org_secondary_unit_ids||[];
 return {name:'wf_org_secondary',label:'兼任組織（可複選）',wide:true,html:'<div style="max-height:160px;overflow:auto">'+units.map(d=>'<label style="display:block"><input type="checkbox" name="wf_org_secondary" value="'+esc(d.id)+'" '+(selected.includes(d.id)?'checked':'')+'> '+esc(wfOrgChain(d.id,units).map(u=>u.name).join(' / '))+'</label>').join('')+'</div>'};
}
function wfOrgEffectiveField(){return {name:'wf_effective',label:'生效日期',wide:true,html:'<input type="date" name="wf_effective" value="'+today()+'" min="'+today()+'" required>'};}
function wfOrgSnapshotLocal(d){
 const fields=['id','display_name','employee_code','branch_id','role','status','job_title','reports_to','department_id','org_secondary_unit_ids','org_managed_unit_ids','org_review_enabled','org_review_kinds'];
 const pick=(x,keys)=>Object.fromEntries(keys.filter(k=>x[k]!==undefined).map(k=>[k,x[k]]));
 return {format:'work-org-v1',tenant_id:d.tenant.id,units:(d.departments||[]).map(x=>pick(x,['id','name','branch_id','parent_department_id','cross_location'])),members:(d.members||[]).map(x=>pick(x,fields)),levels:pick(d.attendanceRules||{},['org_level_names','org_schedule_level','org_schedule_scope'])};
}
function wfOrgTrialCapture(d){
 if(!d?.tenant||!Array.isArray(d.departments)||!Array.isArray(d.members))return;
 const snapshot=wfOrgSnapshotLocal(d),history=d.orgHistory||(d.orgHistory=[]);
 if(JSON.stringify(history[history.length-1]?.snapshot)!==JSON.stringify(snapshot))history.push({at:new Date().toISOString(),snapshot});
}
function wfOrgTrialMerge(d,payload){
 if(payload?.format!=='work-org-v1'||payload.tenant_id!==d.tenant.id)throw Error('匯入格式或企業不符');
 const units=payload.units??[],members=payload.members??[];
 if(!Array.isArray(units)||!Array.isArray(members)||units.length>2000||members.length>10000||new Set(units.map(x=>x.id)).size!==units.length||new Set(members.map(x=>x.id)).size!==members.length)throw Error('匯入資料格式無效或 ID 重複');
 const next=structuredClone(d),lookup=new Map(next.departments.map(x=>[x.id,x]));
 for(const u of units){if(!/^[a-f0-9-]{36}$/i.test(u.id||'')||!String(u.name||'').trim()||String(u.name).trim().length>60||!next.branches.some(b=>b.id===u.branch_id))throw Error('組織單位資料無效');lookup.set(u.id,{id:u.id,tenant_id:d.tenant.id,name:u.name.trim(),branch_id:u.branch_id,parent_department_id:u.parent_department_id||null,cross_location:u.cross_location===true});}
 next.departments=[...lookup.values()];
 for(const u of next.departments){const seen=new Set([u.id]);let id=u.parent_department_id;while(id){if(seen.has(id)||!lookup.has(id))throw Error('組織上級無效或形成循環');seen.add(id);id=lookup.get(id).parent_department_id;}}
 if(Array.isArray(payload.levels?.org_level_names)){const names=wfValidateOrgLevels(payload.levels.org_level_names,payload.levels.org_schedule_level??0,next.departments);next.attendanceRules={...next.attendanceRules,org_level_names:names,org_schedule_level:payload.levels.org_schedule_level??0};}
 else if(Array.isArray(next.attendanceRules?.org_level_names)&&wfOrgMaxDepth(next.departments)>next.attendanceRules.org_level_names.length)throw Error('組織層數不足');
 const keys=['role','reports_to','job_title','department_id','org_managed_unit_ids','org_review_enabled','org_secondary_unit_ids','org_review_kinds'];
 for(const row of members){const m=next.members.find(x=>x.id===row.id);if(!m)throw Error('找不到本企業員工');if(m.role==='owner')continue;for(const key of keys)if(Object.hasOwn(row,key))m[key]=structuredClone(row[key]);if(!['employee','manager','hr'].includes(m.role))throw Error('角色無效');if(m.role!=='manager'){m.org_managed_unit_ids=null;m.org_review_enabled=true;}const sec=m.org_secondary_unit_ids||[];if(!Array.isArray(sec)||[m.department_id,...sec].filter(Boolean).some(id=>!lookup.has(id)||(!lookup.get(id).cross_location&&lookup.get(id).branch_id!==m.branch_id)))throw Error('組織歸屬無效');m.org_secondary_unit_ids=[...new Set(sec.filter(id=>id!==m.department_id))];if(m.org_managed_unit_ids!==null&&m.org_managed_unit_ids!==undefined&&(!Array.isArray(m.org_managed_unit_ids)||m.org_managed_unit_ids.some(id=>!lookup.has(id))))throw Error('管理範圍無效');if(m.org_review_kinds&&(!Array.isArray(m.org_review_kinds)||m.org_review_kinds.some(k=>!wfOrgReviewKinds().some(([v])=>v===k))))throw Error('審核類型無效');}
 for(const m of next.members){const seen=new Set([m.id]);let id=m.reports_to;while(id){const parent=next.members.find(x=>x.id===id);if(!parent||seen.has(id)||!['owner','manager','hr'].includes(parent.role)||parent.status!=='active')throw Error('主管關係無效或循環');seen.add(id);id=parent.reports_to;}if([m.department_id,...(m.org_secondary_unit_ids||[])].filter(Boolean).some(id=>!lookup.has(id)||(!lookup.get(id).cross_location&&lookup.get(id).branch_id!==m.branch_id)))throw Error('仍有不相容的組織歸屬');}
 return {data:next,result:{units:units.length,members:members.length}};
}
function wfOrgTrialApplyDue(d){
 const pending=(d.orgPlans||[]).filter(p=>p.status==='pending'&&p.effective_on<=today()).sort((a,b)=>a.effective_on.localeCompare(b.effective_on)||a.created_at.localeCompare(b.created_at));
 if(!pending.length)return;
 for(const p of pending){try{const next=wfOrgTrialMerge(d,p.payload).data;d.departments=next.departments;d.members=next.members;d.attendanceRules=next.attendanceRules;p.status='applied';}catch(e){p.status='failed';p.error=e.message;}p.processed_at=new Date().toISOString();}
 wfOrgTrialCapture(d);wfTrialMemory=structuredClone(d);try{localStorage.setItem(wfTrialKey,JSON.stringify(d));}catch{}
}
function wfOrgPayload(units=[],members=[],levels=undefined){return {format:'work-org-v1',tenant_id:app.mode==='demo'?DEMO_ID:app.tenantId,units,members,...(levels?{levels}:{})};}
async function wfOrgCommit(payload,effective=today()){
 if(!wfOrgCanEdit()||wfIsEmployeeTrial())throw Error('沒有組織設定權限');
 const workspace=wfWorkspaceScope();
 if(!wfValidWeeklyDate(effective)||effective<today())throw Error('生效日期不可早於今天');
 const future=effective>today();
 if(app.mode==='demo'){
  const d=wfTrialRead(),checked=wfOrgTrialMerge(d,payload);
  if(future){d.orgPlans=[...(d.orgPlans||[]),{id:crypto.randomUUID(),effective_on:effective,payload,units:checked.result.units,members:checked.result.members,status:'pending',created_at:new Date().toISOString()}];wfTrialPersist(d);}
  else{wfTrialSetup.orgMembers.clear();wfTrialSetup.orgDepartments=[];wfTrialPersist(checked.data);}
 }else{
  if(future)await call('/rest/v1/rpc/wm_org_plan_change','POST',{p_tenant:app.tenantId,p_effective:effective,p_payload:payload},app.token);
  else await call('/rest/v1/rpc/wm_org_import','POST',{p_tenant:app.tenantId,p_payload:payload,p_preview:false},app.token);
 }
 if(workspace!==wfWorkspaceScope())return;closeModal();await reload(true);banner(future?'已排定組織異動生效日期':'組織設定已更新');
}
function wfOrgAdvancedPanel(){
 if(!wfOrgCanEdit()||wfIsEmployeeTrial())return '';
 const d=app.data||{},grants=d.orgDelegations||[],plans=d.orgPlans||[];
 const names=Object.fromEntries(wfOrgReviewKinds());
 return panel('組織進階管理','<div class="flex" style="flex-wrap:wrap"><button type="button" class="btn" data-org="delegation">＋ 代理審核</button><button type="button" class="btn" data-org="history">歷史組織圖</button><button type="button" class="btn" data-org="exportOrg">匯出組織 JSON</button><button type="button" class="btn" data-org="importOrg">批次匯入／預覽</button></div><div id="wfOrgAdvancedLists">'+
 (grants.length?'<h3>代理審核</h3>'+table(['原主管','代理人','期間','授權類型','狀態'],grants.map(g=>tr([personLabel(g.principal_id),personLabel(g.delegate_id),esc(g.starts_on+' ～ '+g.ends_on),esc((g.kinds||[]).map(k=>names[k]||k).join('、')),g.revoked_at?'已撤銷':g.ends_on<today()?'已到期':'<button type="button" class="btn small danger" data-org="revokeDelegate" data-id="'+esc(g.id)+'">撤銷</button>']))):'')+
 (plans.length?'<h3>預定異動</h3>'+table(['生效日','異動','狀態','操作'],plans.map(p=>tr([esc(p.effective_on),esc((p.units??p.payload?.units?.length??0)+' 單位／'+(p.members??p.payload?.members?.length??0)+' 人員'),esc(({pending:'等待生效',applied:'已生效',failed:'失敗',cancelled:'已取消'})[p.status]||p.status)+(p.error?'<br><small>'+esc(p.error)+'</small>':''),p.status==='pending'?'<button type="button" class="btn small danger" data-org="cancelPlan" data-id="'+esc(p.id)+'">取消</button>':'—']))):'')+'</div>');
}
function wfOrgHistoryChart(snapshot){
 const units=snapshot.units||[],members=snapshot.members||[],seen=new Set(),lookup=new Map(units.map(u=>[u.id,u]));
 const draw=u=>{if(seen.has(u.id))return '';seen.add(u.id);const people=members.filter(m=>m.status==='active'&&(m.department_id===u.id||m.org_secondary_unit_ids?.includes(u.id)));const leads=members.filter(m=>m.status==='active'&&m.role==='manager'&&m.org_managed_unit_ids?.includes(u.id));return '<div class="org-node"><div class="org-surface" style="padding:12px"><strong>'+esc(u.name)+'</strong><p class="muted">主管：'+esc(leads.map(m=>m.display_name).join('、')||'—')+'</p>'+people.map(m=>'<div>'+esc(m.display_name)+(m.department_id!==u.id?'（兼任）':'')+'</div>').join('')+'</div><div class="org-children">'+units.filter(x=>x.parent_department_id===u.id).map(draw).join('')+'</div></div>';};
 return '<div class="org-tree">'+units.filter(u=>!lookup.has(u.parent_department_id)).map(draw).join('')+units.filter(u=>!seen.has(u.id)).map(draw).join('')+'</div>';
}
function wfOrgDownload(snapshot){const blob=new Blob([JSON.stringify(snapshot,null,2)],{type:'application/json;charset=utf-8'}),url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download='Work-組織-'+today()+'.json';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);}
async function wfOrgAdvancedClick(b){
 const name=b.dataset.org;if(!['delegation','history','exportOrg','importOrg','revokeDelegate','cancelPlan'].includes(name))return false;
 if(!wfOrgCanEdit()||wfIsEmployeeTrial())throw Error('沒有組織設定權限');
 if(name==='delegation'){
  const managers=(app.data.members||[]).filter(m=>m.status==='active'&&m.role==='manager'&&(app.mode==='demo'||m.user_id));
  if(managers.length<2)throw Error('至少需要兩位在職主管');
  openModal('新增代理審核',modalForm('wf_org_delegation',[{name:'principal',label:'原主管',html:selectField('principal',options(managers,m=>m.display_name))},{name:'delegate',label:'代理主管',html:selectField('delegate',options(managers,m=>m.display_name,managers[1].id))},{name:'start',label:'開始日期',html:input('start','date',today())},{name:'end',label:'結束日期',html:input('end','date',dayAdd(today(),7))},{name:'kinds',label:'代理申請類型',wide:true,html:wfOrgKindChecks('kinds')}],'儲存代理'));
 }else if(name==='history'){
  openModal('歷史組織圖',modalForm('wf_org_history',[{name:'at',label:'查詢時間（台灣）',wide:true,html:input('at','datetime-local',taiDay(new Date().toISOString())+'T'+taiTime(new Date().toISOString()))}],'查詢')+'<div id="wfOrgHistoryResult"></div>');
 }else if(name==='exportOrg'){
  const snap=app.mode==='demo'?wfOrgSnapshotLocal(app.data):await call('/rest/v1/rpc/wm_org_snapshot','POST',{p_tenant:app.tenantId,p_at:null},app.token);wfOrgDownload(snap);
 }else if(name==='importOrg'){
  openModal('批次匯入組織',modalForm('wf_org_import',[{name:'file',label:'組織 JSON 檔',wide:true,html:'<input type="file" name="file" accept=".json,application/json">'},{name:'payload',label:'或貼上 JSON',wide:true,html:'<textarea name="payload" rows="5" placeholder="可先匯出本企業的組織 JSON 作為範本"></textarea>'},wfOrgEffectiveField()],'驗證與預覽')+'<div id="wfOrgImportResult"></div><p class="muted">只新增／修改檔案中列出的組織單位及既有員工設定，不刪除未列出的資料。</p>');
 }else{
  if(!confirm(name==='revokeDelegate'?'確定撤銷代理權限？':'確定取消預定異動？'))return true;
  if(app.mode==='demo'){const d=wfTrialRead(),row=(name==='revokeDelegate'?d.orgDelegations:d.orgPlans)?.find(x=>x.id===b.dataset.id);if(!row)throw Error('找不到紀錄');if(name==='revokeDelegate')row.revoked_at=new Date().toISOString();else row.status='cancelled';wfTrialPersist(d);}
  else await call('/rest/v1/rpc/'+(name==='revokeDelegate'?'wm_org_revoke_delegation':'wm_org_cancel_plan'),'POST',{p_tenant:app.tenantId,p_id:b.dataset.id},app.token);
  await reload(true);
 }
 return true;
}
async function wfOrgAdvancedSubmit(form,f,grants){
 const type=form.dataset.form,effective=f.wf_effective||today();
 if(['wf_org_department','wf_org_edit'].includes(type)&&effective>today()){
  const units=type==='wf_org_department'?[{id:f.p_unit||crypto.randomUUID(),name:f.name,branch_id:f.branch_id,parent_department_id:f.parent_department_id||null,cross_location:form.elements.namedItem('cross_location').checked}]:[];
  const members=type==='wf_org_edit'?[{id:f.p_member,role:f.p_role,reports_to:f.p_reports_to||null,job_title:f.p_job_title||'',department_id:f.p_department||null,org_managed_unit_ids:grants.p_units,org_review_enabled:grants.p_review,org_secondary_unit_ids:grants.p_secondary,org_review_kinds:grants.p_kinds}]:[];
  await wfOrgCommit(wfOrgPayload(units,members),effective);return true;
 }
 if(type==='wf_org_delegation'){
  const kinds=[...new FormData(form).getAll('kinds')];if(f.principal===f.delegate||!kinds.length||!wfValidWeeklyDate(f.start)||!wfValidWeeklyDate(f.end)||f.end<f.start||f.end<today())throw Error('請確認代理主管、日期及申請類型');
  if(app.mode==='demo'){const d=wfTrialRead();d.orgDelegations=[...(d.orgDelegations||[]),{id:crypto.randomUUID(),principal_id:f.principal,delegate_id:f.delegate,starts_on:f.start,ends_on:f.end,kinds,created_at:new Date().toISOString()}];wfTrialPersist(d);}
  else await call('/rest/v1/rpc/wm_org_save_delegation','POST',{p_tenant:app.tenantId,p_principal:f.principal,p_delegate:f.delegate,p_start:f.start,p_end:f.end,p_kinds:kinds},app.token);
  closeModal();await reload(true);banner('代理設定已儲存');return true;
 }
 if(type==='wf_org_history'){
  const at=new Date(f.at+':59+08:00');if(!Number.isFinite(at.getTime()))throw Error('請選擇有效時間');if(at.getTime()>Date.now()+60000)throw Error('不能查詢未來的歷史版本');const iso=new Date(Math.min(at.getTime(),Date.now())).toISOString();
  let snapshot;if(app.mode==='demo'){const rows=app.data.orgHistory||[];snapshot=[...rows].reverse().find(x=>Date.parse(x.at)<=Date.parse(iso))?.snapshot;if(!snapshot)throw Error('此時間早於可查詢的組織歷史');}
  else snapshot=await call('/rest/v1/rpc/wm_org_snapshot','POST',{p_tenant:app.tenantId,p_at:iso},app.token);
  $('wfOrgHistoryResult').innerHTML=wfOrgHistoryChart(snapshot);form.querySelector('[type="submit"]').disabled=false;return true;
 }
 if(type==='wf_org_import'){
  const file=form.elements.namedItem('file').files?.[0];if(file&&file.size>3000000)throw Error('檔案超過 3 MB');const raw=file?await file.text():f.payload;let payload;try{payload=JSON.parse(raw);}catch{throw Error('請提供有效 JSON 檔案');}
  const result=app.mode==='demo'?wfOrgTrialMerge(wfTrialRead(),payload).result:await call('/rest/v1/rpc/wm_org_import','POST',{p_tenant:app.tenantId,p_payload:payload,p_preview:true},app.token);
  if(!confirm('預覽驗證通過：'+result.units+' 個組織單位、'+result.members+' 位員工。'+(effective>today()?'於 '+effective+' 生效。':'立即套用。')+'確定儲存？')){form.querySelector('[type="submit"]').disabled=false;return true;}
  await wfOrgCommit(payload,effective);return true;
 }
 return false;
}
