import assert from 'node:assert/strict';
import {readFile,writeFile} from 'node:fs/promises';

const pages='https://lab-google.github.io';
const api='https://unapiwajmgqqtdkixaab.supabase.co';
const readRpcs=new Set(['wm_list_leave_cancellations','wm_get_availability_policy',
 'wm_list_leave_amendments','wm_staff_wages','wm_leave_balances','wm_request_step_status',
 'wm_org_list_delegations','wm_org_list_plans','wm_org_review_access','wm_org_snapshot','wm_org_pending_availability','wm_get_schedule_visibility']);
const month='2070-01';
const leaveVersionDay='2069-11-15';
const pairedPunchDay='2068-03-03';
const staffingDay='2067-04-12';
const reportLeaveDay='2067-05-05',reportLeaveNext='2067-06-05';
const reportLeaveOld='模擬公益假舊稱',reportLeaveNew='模擬公益假新稱',reportTraining='模擬教育訓練假';

function dateShift(days){
 const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Taipei',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 return new Date(Date.parse(today+'T12:00:00Z')+86400000*days).toISOString().slice(0,10);
}
const nav=async(p,name)=>{const item=p.locator('#nav [data-tab="'+name+'"]'),group=item.locator('xpath=ancestor::details[1]');if(await group.count()&&await group.getAttribute('open')===null)await group.locator('summary').click();await item.click();};
const click=(p,action)=>p.locator('[data-action="'+action+'"]').click();
const waitEnabled=(p,selector)=>p.waitForFunction(s=>document.querySelector(s)?.disabled===false,selector);

async function readonlyRoute(context,company,forward){
 const blocked=[];
 const observed={quota:[],month:0,scheduleRule:null,leavePolicy:[],pairedPunches:0,staffing:null,weeklyRevoked:null};
 // Do not forward workflow data reads until the authenticated tenant list proves
 // this account is isolated to the named QA enterprise.
 const tenantResult=context.waitForEvent('response',response=>{
  const u=new URL(response.url());
  return u.origin===api&&u.pathname==='/rest/v1/wm_tenants'&&response.request().method()==='GET';
 }).then(async response=>{
  const rows=await response.json();
  assert.ok(response.ok()&&Array.isArray(rows)&&rows.length===1&&rows[0]?.name===company&&rows[0].is_demo===false,
   'The fixed account must belong only to the expected isolated QA enterprise');
  assert.match(rows[0].id,/^[a-f0-9-]{36}$/i);
  return {tenant:rows[0].id};
 }).catch(error=>({error}));
 const verifiedTenant=async()=>{
  const result=await tenantResult;
  if(result.error)throw result.error;
  return result.tenant;
 };
 const departmentResult=context.waitForEvent('response',response=>{
  const u=new URL(response.url());
  return u.origin===api&&u.pathname==='/rest/v1/wm_departments'&&
   response.request().method()==='GET'&&u.searchParams.get('select')==='*';
 }).then(async response=>{
  const tenant=await verifiedTenant(),rows=await response.json();
  assert.ok(response.ok()&&Array.isArray(rows)&&rows.every(r=>r.tenant_id===tenant&&
   /^[a-f0-9-]{36}$/i.test(r.id)&&/^[a-f0-9-]{36}$/i.test(r.branch_id)));
  return {rows:rows.map(({id,branch_id})=>({id,branch_id}))};
 }).catch(error=>({error}));
 const verifiedDepartments=async()=>{
  const result=await departmentResult;
  if(result.error)throw result.error;
  return result.rows;
 };
 async function handle(route,u,m,path){
  const req=route.request();
  if(u.origin===pages&&path.startsWith('/Work/')&&['GET','HEAD'].includes(m))return forward(route);
  if(u.origin===api){
   if(m==='OPTIONS')return forward(route);
   if(m==='POST'&&path==='/auth/v1/token'&&['password','refresh_token'].includes(u.searchParams.get('grant_type')))return forward(route);
   if(m==='GET'&&path==='/rest/v1/wm_tenants')return forward(route);
   if(path==='/rest/v1/rpc/wm_month_report'&&m==='POST'){
    const body=req.postDataJSON(),tenant=await verifiedTenant();
    assert.ok(body.p_tenant===tenant&&body.p_year===2070&&body.p_month===1,'Only the selected synthetic month may be simulated');
    const attempt=++observed.month;
    return route.fulfill({status:attempt===1?200:503,headers:{'access-control-allow-origin':pages},
     json:attempt===1?{tenant_id:tenant,year:2070,month:1,rows:[
      {employee_code:'SIM-QA',name:'模擬試算',scheduled_minutes:60,observed_minutes:60,leave_minutes:0,incomplete_count:0,
       hourly_rate:null,estimated_cost:0},
      {employee_code:'SIM-ZERO',name:'模擬實際零成本',scheduled_minutes:60,observed_minutes:60,leave_minutes:0,incomplete_count:0,
       hourly_rate:0,estimated_cost:0}
     ]}:
      {message:'隔離測試：模擬重新試算失敗'}});
   }
   if(m==='POST'&&path.startsWith('/rest/v1/rpc/')&&readRpcs.has(path.split('/').at(-1))){
    const params=req.postDataJSON();
    assert.equal(params.p_tenant,await verifiedTenant(),'Read RPC must use the expected QA enterprise');
    if(path.endsWith('/wm_leave_balances'))observed.quota.push([params.p_tenant,params.p_member,params.p_on]);
    return forward(route);
   }
   if(path==='/rest/v1/wm_schedule_rules'&&m==='GET'){
    const tenant=await verifiedTenant(),q=u.searchParams,cutoff=q.get('effective_from');
    assert.equal(q.get('tenant_id'),'eq.'+tenant);
    assert.equal(q.get('order'),'effective_from.desc');
    assert.equal(q.get('limit'),'1');
    // Allow for a Taipei midnight crossed during the in-flight workspace load.
    const day=cutoff?.slice(4);
    assert.ok(cutoff?.startsWith('lte.')&&[dateShift(-1),dateShift(0)].includes(day));
    const previousDay=new Date(Date.parse(day+'T12:00:00Z')-86400000).toISOString().slice(0,10);
    observed.scheduleRule={tenant_id:tenant,effective_from:previousDay,min_rest_minutes:0,
     max_shift_minutes:545,max_week_minutes:2881};
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:[observed.scheduleRule]});
   }
   if(path==='/rest/v1/wm_leave_policies'&&m==='GET'&&u.searchParams.has('leave_kind')){
    const tenant=await verifiedTenant(),q=u.searchParams,cutoff=q.get('effective_from');
    assert.equal(q.get('tenant_id'),'eq.'+tenant);
    assert.equal(q.get('leave_kind'),'eq.annual');
    assert.equal(q.get('order'),'effective_from.desc');
    assert.equal(q.get('limit'),'1');
    const day=cutoff?.slice(4);
    assert.ok(cutoff?.startsWith('lte.')&&[dateShift(-1),dateShift(0),leaveVersionDay].includes(day));
    observed.leavePolicy.push(day);
    const rows=day===leaveVersionDay?[{tenant_id:tenant,leave_kind:'annual',effective_from:leaveVersionDay,
     label:'模擬週年特休版本',yearly_basis:'anniversary',balance_required:false,carryover_hours:7.25,
     approval_levels:3,requires_document:true,is_active:false}]:[];
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:rows});
   }
   if(path==='/rest/v1/wm_leave_policies'&&m==='GET'&&u.searchParams.get('order')==='effective_from.desc'){
    const tenant=await verifiedTenant();
    assert.equal(u.searchParams.get('tenant_id'),'eq.'+tenant);
    const rows=[['custom_report_help','2067-06-01',reportLeaveNew],['custom_report_class','2067-06-01',reportLeaveOld],
     ['custom_report_class','2067-03-01',reportTraining],['custom_report_help','2067-01-01',reportLeaveOld]]
     .map(([leave_kind,effective_from,label],index)=>({
      id:'8fb00000-0000-4000-8000-00000000000'+(index+1),tenant_id:tenant,leave_kind,effective_from,label}));
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:rows});
   }
   if(path==='/rest/v1/wm_punches'&&m==='GET'&&u.searchParams.get('punched_at')==='gte.2068-03-01T16:00:00.000Z'){
    const tenant=await verifiedTenant(),q=u.searchParams;
    assert.equal(q.get('tenant_id'),'eq.'+tenant);
    assert.equal(q.get('order'),'punched_at.asc,id.asc');
    assert.equal(q.get('offset'),'0');
    assert.deepEqual(q.getAll('punched_at'),['gte.2068-03-01T16:00:00.000Z','lt.2068-03-04T16:00:00.000Z']);
    const member=q.get('member_id')?.match(/^in\.\(([a-f0-9-]{36})\)$/i)?.[1];
    assert.ok(member,'Simulate punches for exactly one selected fixed-QA member');
    observed.pairedPunches++;
    const rows=[['IN','09'],['BREAK_START','11'],['OUT','17']].map(([kind,hour],index)=>({
     id:'8fa00000-0000-4000-8000-00000000000'+(index+1),tenant_id:tenant,member_id:member,kind,
     punched_at:pairedPunchDay+'T'+hour+':00:00+08:00'}));
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:rows});
   }
   if(observed.staffing&&path==='/rest/v1/wm_staffing_requirements'&&m==='GET'&&u.searchParams.has('branch_id')){
    const tenant=await verifiedTenant(),q=u.searchParams,state=observed.staffing;
    assert.equal(q.get('tenant_id'),'eq.'+tenant);
    assert.equal(q.get('branch_id'),'eq.'+state.branch);
    const rows=q.has('id')?[]:[{id:'8fc00000-0000-4000-8000-000000000001',tenant_id:tenant,branch_id:state.branch,
     weekday:new Date(staffingDay+'T12:00:00Z').getUTCDay(),starts_local:'10:00:00',ends_local:'11:00:00',needed:2}];
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:rows});
   }
   if(observed.staffing&&path==='/rest/v1/wm_shifts'&&m==='GET'&&u.searchParams.has('branch_id')){
    const tenant=await verifiedTenant(),q=u.searchParams,state=observed.staffing;
    assert.equal(q.get('tenant_id'),'eq.'+tenant);
    assert.equal(q.get('branch_id'),'eq.'+state.branch);
    assert.equal(q.get('status'),'eq.published');
    assert.equal(q.get('ends_at'),'gt.'+staffingDay+'T02:00:00.000Z');
    assert.equal(q.get('starts_at'),'lt.'+staffingDay+'T03:00:00.000Z');
    state.shiftReads++;
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:[]});
   }
   if(observed.weeklyRevoked&&path==='/rest/v1/wm_members'&&m==='GET'&&u.searchParams.get('limit')==='2'){
    const tenant=await verifiedTenant(),q=u.searchParams;
    assert.equal(q.get('tenant_id'),'eq.'+tenant);
    assert.equal(q.get('select'),'id,tenant_id,user_id,role,status');
    assert.equal(q.get('status'),'eq.active');
    assert.match(q.get('user_id')||'',/^eq\.[a-f0-9-]{36}$/i);
    observed.weeklyRevoked.checks++;
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:[]});
   }
   if(path==='/rest/v1/wm_attendance_anomalies'&&['GET','HEAD'].includes(m)){
    blocked.push(m+' '+path+' (not needed for enterprise policy)');
    return route.abort();
   }
   if(path==='/rest/v1/wm_leave_entitlements'&&m==='GET'&&u.searchParams.get('limit')==='2'){
    const tenant=await verifiedTenant(),q=u.searchParams;
    assert.equal(q.get('tenant_id'),'eq.'+tenant);
    assert.match(q.get('member_id')||'',/^eq\.[a-f0-9-]{36}$/i);
    assert.match(q.get('leave_kind')||'',/^eq\.[a-z_]+$/);
    assert.match(q.get('year')||'',/^eq\.\d{4}$/);
    const row={tenant_id:tenant,member_id:q.get('member_id').slice(3),leave_kind:q.get('leave_kind').slice(3),year:+q.get('year').slice(3),hours:0};
    return route.fulfill({headers:{'access-control-allow-origin':pages},json:[row]});
   }
   if(path.startsWith('/rest/v1/wm_')&&['GET','HEAD'].includes(m)){
    const scope=u.searchParams.get('tenant_id'),tenant=await verifiedTenant();
    assert.equal(scope,'eq.'+tenant,'Read must stay in the expected QA enterprise');
    if(path==='/rest/v1/wm_period_closures'&&u.searchParams.get('year')==='eq.2070'){
     assert.ok(u.searchParams.get('month')==='eq.1','Unexpected simulated month scope');
     return route.fulfill({headers:{'access-control-allow-origin':pages},json:[]});
    }
    return forward(route);
   }
  }
  blocked.push(m+' '+path);
  return route.abort();
 }
 await context.route('**/*',async route=>{
  const u=new URL(route.request().url()),method=route.request().method();
  try{return await handle(route,u,method,u.pathname);}
  catch{
   blocked.push(method+' '+u.pathname+' (scope or response guard)');
   try{await route.abort();}catch{}
  }
 });
 return {blocked,observed,verifiedTenant,verifiedDepartments};
}

export async function runAdminFeatureAcceptance({browser,account,company,foreignCompany,out,check,forward=route=>route.continue()}){
 const context=await browser.newContext({viewport:{width:1440,height:900},serviceWorkers:'block',acceptDownloads:true});
 const guard=await readonlyRoute(context,company,forward);
 const p=await context.newPage();
 const maskColor='#e2d8f0';
 const shot=(file,{target=p.locator('#appContent'),mask=[]}={})=>
  target.screenshot({path:new URL(file+'.png',out).pathname,mask,maskColor});
 try{
  await p.goto(pages+'/Work/admin/?view=login');
  const form=p.locator('#overlay form[data-form="auth"]');
  await form.locator('[name="email"]').fill(account.email);
  await form.locator('[name="password"]').fill(account.password);
  await p.locator('#authSubmit').click();
  const trustedTenant=await guard.verifiedTenant();
  await p.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步'&&document.querySelector('#modePill')?.classList.contains('real-pill'));
  const picker=p.locator('#tenantPicker');
  assert.equal((await picker.locator('option:checked').innerText()).trim(),company,'The selected company must be the fixed isolated QA enterprise');
  assert.ok(!(await picker.locator('option').allTextContents()).includes(foreignCompany),'Unexpected second enterprise');
  const tenant=await picker.inputValue();
  assert.equal(tenant,trustedTenant,'The UI must use the verified isolated QA enterprise');

  await check('企業週報：選定日期、檔名與排班設定分離（唯讀）',async()=>{
   await nav(p,'reports');
   const input=p.locator('#reportDate'),selected=dateShift(-9),csv='[data-action="exportCsv"]';
   await input.fill(selected);
   await input.dispatchEvent("change");
   await click(p,'refreshReport');
   await waitEnabled(p,csv);
   const downloading=p.waitForEvent('download');
   await p.locator(csv).click();
   const file=await downloading;
   try{
    assert.equal(file.suggestedFilename(),'LINE-Workforce-'+selected+'.csv');
    assert.match((await readFile(await file.path(),'utf8')).split(/\r?\n/,1)[0],/員工編號.+配對工時/);
    await shot('07-admin-weekly-report',{mask:[p.locator('#appContent .table-wrap tbody')]});
   }finally{await file.delete();}
   await nav(p,'schedule');
   assert.equal(await p.locator('#weekPicker').count(),0,'Daily scheduling is not in enterprise configuration');
   await nav(p,'reports');
   assert.equal(await input.inputValue(),selected);
   assert.equal(await p.locator(csv).isDisabled(),true,'Leaving the report must clear the old export receipt');
  });

  await check('企業假期額度：按員工與日期讀取（唯讀）',async()=>{
   await nav(p,'requests');
   assert.equal(await p.locator('[data-action="newLeaveRequest"]').count(),0);
   const member=p.locator('#balanceMember'),date=p.locator('#wfBalanceDate'),selected=dateShift(-3);
   const id=await member.inputValue();
   assert.match(id,/^[a-f0-9-]{36}$/i,'Fixed QA enterprise has no eligible staff');
   const oldCount=guard.observed.quota.length;
   await date.fill(selected);
   await date.dispatchEvent("change");
   await p.locator('[data-extra="lookupLeaveBalance"]').click();
   await p.locator('#wfBalanceOutput').getByText(new RegExp('依 '+selected+' 適用的假別規則')).waitFor();
   assert.deepEqual(guard.observed.quota.slice(oldCount),[[tenant,id,selected]]);
   await shot('08-admin-leave-balance',{mask:[member]});
  });

  await check('企業 CSV：範本回讀與計時分類預覽，未執行匯入',async()=>{
   await nav(p,'employees');
   const downloading=p.waitForEvent('download');
   await p.locator('[data-extra="sampleCsv"]').click();
   const file=await downloading;
   let buffer;
   try{assert.equal(file.suggestedFilename(),'workforce-employee-template.csv');buffer=await readFile(await file.path());}
   finally{await file.delete();}
   assert.match(buffer.toString('utf8'),/CSV001.+測試小華/);
   await p.locator('[data-extra="importCsv"]').click();
   const hourlyCsv=buffer.toString('utf8').replace(/,"員工","正職"(?=\r?\n|$)/,',"員工","計時"');
   assert.notEqual(hourlyCsv,buffer.toString('utf8'),'Template must supply an editable employment column');
   await p.locator('#csvFile').setInputFiles({name:'workforce-employee-template.csv',mimeType:'text/csv',buffer:Buffer.from(hourlyCsv)});
   await p.locator('[data-extra="previewImport"]').click();
   await p.locator('#wfCsvPreviewResult').getByText(/共 2 筆，格式正確 2 筆，需修正 0 筆/).waitFor();
   const hourly=p.locator('#wfCsvPreviewResult tbody tr').filter({hasText:'CSV001'});
   assert.equal(await hourly.getByText('員工／計時',{exact:true}).count(),1);
   assert.equal(await p.locator('#wfCsvConfirm').isEnabled(),true);
   await shot('09-admin-csv-preview-only',{target:p.locator('#wfCsvPreviewResult'),mask:[p.locator('#wfCsvPreviewResult tbody tr td:nth-child(4)')]});
   await p.locator('#overlay [data-action="closeModal"]').first().click();
  });

  await check('企業月度試算：模擬資料的成本匯出與故障撤回（未連接試算服務）',async()=>{
   await nav(p,'periods');
   await p.locator('#monthPicker').fill(month);
   await p.locator('#monthPicker').dispatchEvent("change");
   await p.getByText('目前未月結；請先試算並處理異常。',{exact:true}).waitFor();
   await click(p,'monthPreview');
   await p.getByText('模擬試算',{exact:true}).waitFor();
   await waitEnabled(p,'[data-action="monthExport"]');
   assert.equal(await p.getByRole('row').filter({hasText:'SIM-QA'}).getByRole('cell').last().innerText(),'—');
   assert.equal(await p.getByRole('row').filter({hasText:'SIM-ZERO'}).getByRole('cell').last().innerText(),'NT$ 0');
   const exporting=p.waitForEvent('download');
   await click(p,'monthExport');
   const csv=await exporting;
   try{
    assert.equal(csv.suggestedFilename(),'LINE-Workforce-'+month+'.csv');
    const content=await readFile(await csv.path(),'utf8');
    assert.match(content,/^\uFEFF/);
    assert.match(content,/"模擬試算","SIM-QA","60","60","0","0",""/);
    assert.match(content,/"模擬實際零成本","SIM-ZERO","60","60","0","0","0"/);
   }finally{await csv.delete();}
   await shot('16-admin-simulated-month-cost-parity',{target:p.locator('#appContent table').first()});
   assert.equal(await p.locator('[data-action="monthClose"]').isVisible(),true);
   await click(p,'monthPreview');
   await p.getByText('試算失敗。前次試算已撤下，請重試。',{exact:true}).waitFor();
   assert.equal(await p.getByText('模擬試算',{exact:true}).count(),0);
   assert.equal(await p.locator('[data-action="monthExport"]').isDisabled(),true);
   assert.equal(await p.locator('[data-action="monthClose"]').count(),0);
   assert.equal(guard.observed.month,2);
   await shot('10-admin-simulated-month-error');
  });
  await check('跨店支援：錯序日期在送出前攔下（未儲存）',async()=>{
   await nav(p,'employees');
   await p.locator('[data-extra="showBranchSupport"]').click();
   const form=p.locator('#overlay form[data-form="assign_branch"]');
   const from=form.locator('#active_from'),until=form.locator('#active_until'),branch=form.locator('[name="branch_id"]');
   assert.ok(await branch.locator('option').count()>=2,'Fixed QA enterprise must have two stores for support acceptance');
   await branch.selectOption({index:1});
   await from.fill('2030-05-12');
   await until.fill('2030-05-11');
   await form.getByRole('button',{name:'儲存跨店授權'}).click();
   await form.getByText('結束日期不能早於開始日期。',{exact:true}).waitFor();
   assert.equal(await until.getAttribute('min'),'2030-05-12');
   assert.equal(await until.inputValue(),'2030-05-11');
   assert.deepEqual(guard.blocked,[],'Even an invalid support request must not reach the network');
   await shot('11-admin-branch-support-invalid-date',{target:form,mask:[form.locator('[name="member_id"]'),branch]});
   await p.locator('#overlay [data-action="closeModal"]').first().click();
  });
  await check('門市定位：未填座標不得啟用強制定位（未儲存）',async()=>{
   await nav(p,'settings');
   await p.locator('[data-action="gpsEdit"]').first().click();
   const form=p.locator('#overlay form[data-form="branch_gps"]');
   const latitude=form.locator('#latitude'),longitude=form.locator('#longitude');
   await form.locator('#gps_required').selectOption('true');
   await latitude.fill('');await longitude.fill('');
   await form.getByRole('button',{name:'儲存打卡規則'}).click();
   await form.getByText('啟用強制定位前，請填寫門市的緯度與經度。',{exact:true}).waitFor();
   assert.ok(await latitude.evaluate(el=>el.validity.valueMissing));
   assert.ok(await longitude.evaluate(el=>el.validity.valueMissing));
   assert.deepEqual(guard.blocked,[],'A coordinate-free rule must not reach the network');
   await shot('12-admin-gps-required-needs-coordinates',{target:form,mask:[form.locator('input[name="branch_id"] + span')]});
   await p.locator('#overlay [data-action="closeModal"]').first().click();
  });
  await check('跨日班型：休息不能長於班型（未儲存）',async()=>{
   await nav(p,'schedule');
   await p.locator('[data-action="newTemplate"]').click();
   const form=p.locator('#overlay form[data-form="template"]');
   const pause=form.locator('#break_minutes');
   await form.locator('[name="name"]').fill('QA 測試班型，不儲存');
   await form.locator('#starts_local').fill('23:45');
   await form.locator('#ends_local').fill('00:15');
   await pause.fill('45');
   await form.getByRole('button',{name:'儲存班型'}).click();
   await form.getByText('休息時間須短於班型長度（30 分鐘）。',{exact:true}).waitFor();
   assert.ok(await pause.evaluate(el=>!el.validity.valid));
   assert.deepEqual(guard.blocked,[],'An impossible template must not send a save request');
   await shot('13-admin-template-break-longer-than-shift',{target:form});
   await p.locator('#overlay [data-action="closeModal"]').first().click();
  });
  await check('出勤明細：重新整理保留假別，舊匯出失效（唯讀）',async()=>{
   await nav(p,'reports');
   const mode=p.locator('#detailMode'),leave=p.locator('#detailLeaveKind');
   const csv='[data-extra="exportAttendanceDetail"]',xlsx='[data-extra="exportAttendanceXlsx"]';
   await mode.selectOption('leave');
   await leave.selectOption('annual');
   await p.locator('[data-extra="runAttendanceDetail"]').click();
   await waitEnabled(p,csv);
   await p.locator('#refreshBtn').click();
   await p.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   assert.equal(await mode.inputValue(),'leave');
   assert.equal(await leave.inputValue(),'annual');
   assert.equal(await p.locator(csv).isDisabled(),true);
   assert.equal(await p.locator(xlsx).isDisabled(),true);
   await p.locator('#detailResultStatus').getByText('請先查詢目前篩選條件，再查看或下載明細。',{exact:true}).waitFor();
   const panel=p.locator('#appContent .panel').filter({has:p.getByRole('heading',{name:'出勤明細',exact:true})});
   await shot('14-admin-attendance-refresh-revokes-export',{target:panel});
  });
  await check('出勤明細：切回報表保留篩選，不沿用結果或重新查詢（唯讀）',async()=>{
   await nav(p,'reports');
   await p.locator('#detailMode').selectOption('leave');
   await p.locator('#detailFrom').fill('2067-05-01');
   await p.locator('#detailTo').fill('2067-05-07');
   await p.locator('#detailLeaveKind').selectOption('annual');
   await nav(p,'schedule');
   await nav(p,'reports');
   assert.equal(await p.locator('#detailMode').inputValue(),'leave');
   assert.equal(await p.locator('#detailFrom').inputValue(),'2067-05-01');
   assert.equal(await p.locator('#detailTo').inputValue(),'2067-05-07');
   assert.equal(await p.locator('#detailLeaveKind').inputValue(),'annual');
   assert.equal(await p.locator('[data-extra="exportAttendanceDetail"]').isDisabled(),true);
   assert.equal(await p.locator('[data-extra="exportAttendanceXlsx"]').isDisabled(),true);
   const panel=p.locator('#appContent .panel').filter({has:p.getByRole('heading',{name:'出勤明細',exact:true})});
   await shot('34-admin-report-filter-navigation',{target:panel,mask:[panel.locator('#detailBranch'),panel.locator('#detailDepartment'),panel.locator('#detailMember'),panel.locator('#detailJobTitle')]});
   await p.getByRole('button',{name:'重設篩選條件'}).click();
   assert.equal(await p.locator('#detailMode').inputValue(),'punch');
   assert.equal(await p.locator('#detailTo').inputValue(),dateShift(0));
   assert.equal(await p.locator('[data-extra="exportAttendanceDetail"]').isDisabled(),true);
   assert.equal(await p.locator('[data-extra="exportAttendanceXlsx"]').isDisabled(),true);
   await p.locator('#detailResultStatus').getByText(/已重設篩選/).waitFor();
   await shot('35-admin-report-filter-reset',{target:panel,mask:[panel.locator('#detailBranch'),panel.locator('#detailDepartment'),panel.locator('#detailMember'),panel.locator('#detailJobTitle')]});
  });
  await check('企業異常規則：查看設定不讀取員工異常明細（唯讀）',async()=>{
   await nav(p,'anomalies');
   const header=p.getByRole('heading',{name:'企業異常判定設定',exact:true});
   await header.waitFor();
   assert.equal(await p.getByRole('heading',{name:'出勤異常清單',exact:true}).count(),0);
   await p.locator('[data-extra="anomalyRule"]').click();
   const form=p.locator('#overlay form[data-form="attendance_rule"]');
   assert.match(await form.locator('#grace_minutes').inputValue(),/^\d+$/);
   assert.match(await form.locator('#anomaly_sla_hours').inputValue(),/^\d+$/);
   await shot('15-admin-anomaly-rules-without-case-read',{target:form});
   await p.locator('#overlay [data-action="closeModal"]').first().click();
   assert.deepEqual(guard.blocked,[],'The enterprise settings view must not request employee anomaly cases or write');
  });
  await check('企業排班規則：依台灣日期顯示仍生效舊版（模擬資料，未儲存）',async()=>{
   await nav(p,'schedule');
   const rule=guard.observed.scheduleRule;
   assert.ok(rule&&rule.tenant_id===tenant);
   const header=p.getByRole('heading',{name:'企業排班休息與工時規則',exact:true});
   const panel=p.locator('#appContent .panel').filter({has:header});
   await panel.getByText(rule.effective_from,{exact:true}).waitFor();
   assert.equal(await panel.getByText('545 分鐘',{exact:true}).count(),1);
   assert.equal(await panel.getByText('2881 分鐘',{exact:true}).count(),1);
   await shot('17-admin-simulated-active-schedule-rule',{target:panel});
   await panel.locator('[data-extra="showScheduleRules"]').click();
   const ruleForm=p.locator('#overlay form[data-form="schedule_rules"]');
   assert.equal(await ruleForm.locator('#effective_from').inputValue(),rule.effective_from);
   assert.equal(await ruleForm.locator('#max_shift_minutes').inputValue(),'545');
   await ruleForm.getByRole('button',{name:'取消'}).click();
  });
  await check('企業排班規則：保留既有整數分鐘上限，能修改其他欄位（模擬資料，未儲存）',async()=>{
   await p.locator('#appContent [data-extra="showScheduleRules"]').click();
   const form=p.locator('#overlay form[data-form="schedule_rules"]');
   const shift=form.locator('#max_shift_minutes'),week=form.locator('#max_week_minutes');
   await form.locator('#min_rest_minutes').fill('625');
   assert.equal(await shift.inputValue(),'545');
   assert.equal(await week.inputValue(),'2881');
   assert.equal(await form.evaluate(el=>el.checkValidity()),true);
   await shift.fill('545.5');
   assert.equal(await shift.evaluate(el=>el.validity.stepMismatch),true);
   await shift.fill('545');
   await week.fill('10081');
   assert.equal(await week.evaluate(el=>el.validity.rangeOverflow),true);
   await week.fill('2881');
   await shot('30-admin-simulated-exact-schedule-minutes',{target:form});
   await form.getByRole('button',{name:'取消'}).click();
   assert.deepEqual(guard.blocked,[],'Checking or cancelling a rule must not attempt a save');
  });
  await check('企業假別規則：指定日期帶入原設定（模擬資料，未儲存）',async()=>{
   await nav(p,'requests');
   await p.locator('[data-extra="newLeavePolicy"]').click();
   const ruleForm=p.locator('#overlay form[data-form="leave_policy"]');
   await ruleForm.locator('#effective_from').fill(leaveVersionDay);
   await ruleForm.locator('#effective_from').dispatchEvent('change');
   await ruleForm.getByText('已載入同一天的版本；儲存會更新此版本。',{exact:true}).waitFor();
   for(const [field,value] of Object.entries({label:'模擬週年特休版本',yearly_basis:'anniversary',balance_required:'false',
    carryover_hours:'7.25',approval_levels:'3',requires_document:'true',is_active:'false'}))
    assert.equal(await ruleForm.locator('#'+field).inputValue(),value);
   assert.ok(guard.observed.leavePolicy.includes(leaveVersionDay));
   await shot('18-admin-simulated-leave-policy-version',{target:ruleForm,mask:[ruleForm.locator('#leave_kind')]});
   await ruleForm.getByRole('button',{name:'取消'}).click();
  });
  await check('企業核假：修改年度後不沿用上一筆時數（唯讀，未核定）',async()=>{
   await nav(p,'requests');
   await p.locator('[data-extra="newLeaveGrant"]').click();
   const form=p.locator('#overlay form[data-form="leave_grant"]'),hours=form.locator('#hours'),year=form.locator('#year');
   assert.equal(await hours.inputValue(),'');
   assert.equal(await form.evaluate(el=>el.checkValidity()),false);
   await hours.fill('8.25');
   assert.equal(await hours.evaluate(el=>el.validity.valid),true);
   await year.fill(String(Number(await year.inputValue())+1));
   assert.equal(await hours.inputValue(),'');
   assert.equal(await form.evaluate(el=>el.checkValidity()),false);
   assert.match(await form.locator('#wfGrantHint').innerText(),/對象已變更/);
   await year.dispatchEvent('change');
   await form.getByText('目前核定總時數：0 小時（不是剩餘時數）。',{exact:true}).waitFor();
   await shot('33-admin-leave-grant-existing-total',{target:form,mask:[form.locator('[name="member_id"]')]});
   await shot('31-admin-leave-grant-target-change',{target:form,mask:[form.locator('[name="member_id"]')]});
   await form.getByRole('button',{name:'取消'}).click();
   assert.deepEqual(guard.blocked,[],'Editing a draft must never write the grant');
  });
  await check('門市最低人力：跨夜與 24 小時清楚區分（唯讀，未儲存）',async()=>{
   await nav(p,'schedule');
   await p.locator('[data-action="newRequirement"]').click();
   const form=p.locator('#overlay form[data-form="requirement"]'),start=form.locator('#starts_local'),end=form.locator('#ends_local');
   const detail=form.locator('#wfRequirementWindow');
   await start.fill('22:00');
   await end.fill('02:00');
   assert.match(await detail.innerText(),/22:00 至 02:00（翌日結束）/);
   await end.fill('22:00');
   assert.match(await detail.innerText(),/翌日結束，共 24 小時/);
   await end.fill('23:00');
   assert.match(await detail.innerText(),/同日結束/);
   assert.equal(await form.getByLabel('門市',{exact:true}).count(),1);
   await end.fill('02:00');
   await shot('32-admin-staffing-overnight-setting',{target:form,mask:[form.locator('#branch_id')]});
   await form.getByRole('button',{name:'取消'}).click();
   assert.deepEqual(guard.blocked,[],'Checking an overnight window must not write it');
  });
  await check('企業出勤明細：休息結束缺卡不計工時（模擬資料，唯讀）',async()=>{
   await nav(p,'reports');
   await p.locator('#detailMode').selectOption('punch');
   await p.locator('#detailFrom').fill(pairedPunchDay);
   await p.locator('#detailTo').fill(pairedPunchDay);
   const member=p.locator('#detailMember');
   await member.selectOption({index:1});
   await p.locator('[data-extra="runAttendanceDetail"]').click();
   const result=p.locator('#detailResultRows'),cells=result.locator('tbody tr td');
   await result.getByText('未完成',{exact:true}).waitFor();
   assert.deepEqual((await cells.allTextContents()).slice(-2),['—','未完成']);
   assert.equal(guard.observed.pairedPunches,1);
   const downloading=p.waitForEvent('download');
   await p.locator('[data-extra="exportAttendanceDetail"]').click();
   const file=await downloading;
   try{
    assert.equal(file.suggestedFilename(),'workforce-attendance-'+pairedPunchDay+'-'+pairedPunchDay+'.csv');
    assert.match((await readFile(await file.path(),'utf8')).split(/\r?\n/).at(-1),/,"","未完成"$/);
   }finally{await file.delete();}
   await shot('19-admin-simulated-missing-break-detail',{target:result,mask:[result.locator('tbody tr td:nth-child(-n+3)')]});
  });
  await check('企業請假報表：改名後仍依迄日選到原假別（模擬規則，唯讀）',async()=>{
   await nav(p,'reports');
   await p.locator('#detailMode').selectOption('leave');
   const from=p.locator('#detailFrom'),to=p.locator('#detailTo'),choices=p.locator('#detailLeaveKind');
   await from.fill('2067-05-01');
   await to.fill(reportLeaveDay);
   await choices.selectOption({label:reportLeaveOld});
   assert.equal(await choices.inputValue(),'custom_report_help');
   assert.equal(await choices.locator('option[value="custom_report_class"]').innerText(),reportTraining);
   await shot('20-admin-simulated-leave-report-history',{target:p.locator('#detailLeaveField')});
   await to.fill(reportLeaveNext);
   assert.equal(await choices.inputValue(),'custom_report_help');
   assert.equal(await choices.locator('option:checked').innerText(),reportLeaveNew);
   assert.equal(await choices.locator('option[value="custom_report_class"]').innerText(),reportLeaveOld);
  });
  await check('企業排班設定：依日期核對最低人力缺口（模擬班表，唯讀）',async()=>{
   await nav(p,'schedule');
   assert.equal(await p.locator('#weekPicker').count(),0);
   const header=p.getByRole('heading',{name:'已發布班表人力覆蓋',exact:true});
   const panel=p.locator('#appContent .panel').filter({has:header});
   await panel.locator('#wfStaffingView').selectOption('day');
   const date=panel.locator('#wfStaffingDate');
   await date.fill(staffingDay);
   await date.dispatchEvent('change');
   const branch=await panel.locator('#wfStaffingBranch').inputValue();
   assert.match(branch,/^[a-f0-9-]{36}$/i);
   const state=guard.observed.staffing={branch,shiftReads:0};
   try{
    await panel.locator('[data-extra="staffingCoverage"]').click();
    await panel.getByText('缺 2 人',{exact:true}).waitFor();
    assert.equal(state.shiftReads,1);
    assert.deepEqual((await panel.locator('tbody td').allTextContents()).slice(-3),['2','0','缺 2 人']);
    const only=panel.getByRole('checkbox',{name:'只看人力缺口'});
    await only.check();
    assert.equal(await panel.getByRole('status').innerText(),'顯示 1 個有缺口的時段。');
    assert.equal(state.shiftReads,1);
    // The filter redraws the panel; do not keep an element handle during capture.
    // Capture a fresh document rectangle without scrolling the replaced node.
    const captureState=()=>panel.evaluate(node=>{
      const r=node.getBoundingClientRect(),status=node.querySelector('[role="status"]');
      return {
        clip:{x:Math.floor(r.left+window.scrollX),y:Math.floor(r.top+window.scrollY),
         width:Math.ceil(r.right+window.scrollX)-Math.floor(r.left+window.scrollX),
         height:Math.ceil(r.bottom+window.scrollY)-Math.floor(r.top+window.scrollY)},
        status:status?.textContent?.trim(),
        shortage:[...node.querySelectorAll('tbody td')].slice(-3).map(cell=>cell.textContent?.trim())
      };
    });
    const imageState=await captureState();
    assert.equal(imageState.status,'顯示 1 個有缺口的時段。');
    assert.deepEqual(imageState.shortage,['2','0','缺 2 人']);
    assert.ok(imageState.clip.width>0&&imageState.clip.height>0);
    const png=await p.screenshot({fullPage:true,clip:imageState.clip,animations:'disabled',
      mask:[p.locator('#wfStaffingBranch')],maskColor});
    assert.deepEqual(await captureState(),imageState,'Staffing evidence changed during capture');
    assert.equal(state.shiftReads,1);
    await writeFile(new URL('21-admin-simulated-staffing-coverage.png',out),png);
   }finally{guard.observed.staffing=null;}
  });
  await check('企業員工組織單位：兩個管理入口使用相同據點與跨據點範圍（唯讀，未儲存）',async()=>{
   await nav(p,'org');
   const edit=p.locator('#appContent .org-tree [data-org="edit"]').first();
   const id=await edit.getAttribute('data-id');
   assert.match(id,/^[a-f0-9-]{36}$/i);
   await edit.click();
   let form=p.locator('#overlay form[data-form="wf_org_edit"]');
   const note='可選所屬據點及跨據點組織單位，跨店支援不改變所屬組織。';
   await form.getByText(note,{exact:true}).waitFor();
   const readOptions=(form,selector)=>form.locator(selector+' option').evaluateAll(rows=>
    rows.map(el=>[el.value,el.disabled,el.selected]));
   const orgOptions=await readOptions(form,'#p_department');
   assert.ok(orgOptions.some(([value,disabled])=>value===''&&!disabled));
   await form.getByRole('button',{name:'取消'}).click();
   await nav(p,'employees');
   await p.locator('[data-action="employeeEdit"][data-id="'+id+'"]').click();
   form=p.locator('#overlay form[data-form="assign_department"]');
   await form.getByText(note,{exact:true}).waitFor();
   assert.deepEqual(await readOptions(form,'#department_id'),orgOptions);
   const field=form.locator('.field').filter({has:p.locator('#department_id')});
   await shot('22-admin-department-home-branch',{target:field,mask:[form.locator('#department_id')]});
   await form.getByRole('button',{name:'取消'}).click();
  });
  await check('企業出勤明細：部門選單遵守所選分店（唯讀）',async()=>{
   await nav(p,'reports');
   const source=await guard.verifiedDepartments(),branch=p.locator('#detailBranch'),dept=p.locator('#detailDepartment');
   const branches=(await branch.locator('option').evaluateAll(nodes=>nodes.map(row=>row.value))).filter(Boolean);
   assert.ok(branches.length>=2);
   await dept.selectOption('');
   for(const id of branches.slice(0,2)){
    await branch.selectOption(id);
    const ids=await dept.locator('option:not(:disabled)').evaluateAll(nodes=>nodes.map(row=>row.value).sort());
    assert.deepEqual(ids,['',...source.filter(row=>row.branch_id===id).map(row=>row.id)].sort());
   }
   const first=source.find(row=>branches.includes(row.branch_id));
   if(first){
    await branch.selectOption(first.branch_id);
    await dept.selectOption(first.id);
    await branch.selectOption(branches.find(id=>id!==first.branch_id));
    assert.equal(await dept.inputValue(),first.id);
    assert.equal(await dept.locator('option:checked').isDisabled(),true);
    assert.equal(await p.locator('[data-extra="exportAttendanceDetail"]').isDisabled(),true);
   }
   await shot('23-admin-report-branch-department',{target:p.locator('#appContent .field').filter({has:p.locator('#detailDepartment')}),
    mask:[dept]});
  });
  await check('企業週報：匯出時查閱權限消失即停止下載（模擬權限，唯讀）',async()=>{
   await nav(p,'reports');
   const input=p.locator('#reportDate'),button=p.locator('[data-action="exportCsv"]');
   await input.fill(dateShift(-9));
   await input.dispatchEvent('change');
   await click(p,'refreshReport');
   await waitEnabled(p,'[data-action="exportCsv"]');
   const state=guard.observed.weeklyRevoked={checks:0},downloads=[];
   const observe=file=>downloads.push(file);
   p.on('download',observe);
   try{
    await button.click();
    const message=p.locator('#toast .error').filter({hasText:'無法再次確認週報查閱權限，未下載。請重新查詢。'});
    await message.waitFor();
    assert.equal(state.checks,1);
    assert.equal(await button.isDisabled(),true);
    assert.equal(await p.getByText('尚未取得此期間資料，請查詢。',{exact:true}).count(),1);
    assert.equal(downloads.length,0);
    await shot('24-admin-simulated-weekly-export-revoked',{target:message});
   }finally{p.off('download',observe);guard.observed.weeklyRevoked=null;}
  });
  assert.deepEqual(guard.blocked,[],'Unexpected request blocked by the read-only QA browser');
 }finally{await context.close();}
}
