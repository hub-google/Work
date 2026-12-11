import assert from 'node:assert/strict';
import {mkdir,writeFile} from 'node:fs/promises';
import {chromium} from 'playwright';
import {runAdminFeatureAcceptance} from './workforce-admin-pages-acceptance.mjs';
import {ORG_QA_USERS,ORG_QA_COMPANY,ORG_QA_COMPANY_B} from './org-qa-accounts.mjs';
const base='https://hub-google.github.io/Work/';
const out=new URL('../migration-artifacts/',import.meta.url);
await mkdir(out,{recursive:true});
const results=[];
const browser=await chromium.launch({headless:true});
async function check(name,fn){try{await fn();results.push({name,status:'PASS'});}catch(e){results.push({name,status:'FAIL',error:String(e.message).slice(0,400)});throw e;}}
async function snap(page,name){await page.screenshot({path:new URL(name+'.png',out).pathname,fullPage:true,animations:'disabled'});}
async function waitForFixedRoleSync(page,form){
 const http={auth:{},rest:{}},transport={auth:0,rest:0};
 const group=url=>{try{const p=new URL(url).pathname;return p==='/auth/v1/token'?'auth':p.startsWith('/rest/v1/')?'rest':null;}catch{return null;}};
 const onResponse=r=>{const k=group(r.url());if(k){const s=r.status();http[k][s]=(http[k][s]||0)+1;}};
 const onFailed=r=>{const k=group(r.url());if(k)transport[k]++;};
 try{
  page.on('response',onResponse);page.on('requestfailed',onFailed);
  await form.locator('#authSubmit').click();
  await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步'&&document.querySelector('#modePill')?.classList.contains('real-pill'),null,{timeout:45000});
 }catch(cause){
  const ui=await page.evaluate(()=>({synced:document.querySelector('#connectionLabel')?.textContent==='資料已同步',realMode:!!document.querySelector('#modePill')?.classList.contains('real-pill'),authForm:!!document.querySelector('#overlay form[data-form="auth"]')})).catch(()=>null);
  throw new Error('固定角色登入未完成同步 '+JSON.stringify({http,transport,ui}),{cause});
 }finally{page.off('response',onResponse);page.off('requestfailed',onFailed);}
}

// Screenshot every accessible navigation page, not merely a representative tab.
// Desktop uses the active sidebar; mobile uses the compact top label when the menu is closed.
async function clickNav(page,id){const item=page.locator('#nav button[data-tab="'+id+'"]');const group=item.locator('xpath=ancestor::details[1]');if(await group.count()&&await group.getAttribute('open')===null)await group.locator('summary').click();await item.click();}
async function auditWorkspace(page,prefix){
 const ids=await page.locator('#nav button[data-tab]:not([hidden])').evaluateAll(nodes=>nodes.map(n=>n.dataset.tab));
 assert.ok(ids.length>0,prefix+' has no accessible pages');
 for(const id of ids){
  const item=page.locator('#nav button[data-tab="'+id+'"]');
  const mobile=page.viewportSize().width<=760;
  if(mobile)await page.locator('#menuToggle').click();
  await clickNav(page,id);
  await page.waitForFunction(id=>document.querySelector('#nav button.active')?.dataset.tab===id&&document.querySelector('#appContent')?.children.length>0,id);
  if(['org','employees'].includes(id))assert.equal(await page.locator('#appContent .wf-manage-address, #appContent [data-org="addresses"]').count(),0);
  if(id==='locations'){
   assert.equal(await page.locator('#appContent .wf-manage-location-table').count(),1);
   await page.locator('#appContent [data-org="addressEdit"]:not([data-id])').click();
   const form=page.locator('#overlay form[data-form="wf_org_address"]');
   await form.waitFor({state:'visible'});
   for(const field of ['name','address','longitude','latitude','gps_required','radius_m'])assert.equal(await form.locator('[name="'+field+'"]').count(),1);
   await snap(page,'ui-'+prefix+'-locations-editor');
   await page.locator('#overlay [data-action="closeModal"]').first().click();
   await page.locator('#overlay').waitFor({state:'hidden'});
  }
  await page.evaluate(()=>window.scrollTo(0,0));
  if(mobile)await page.waitForFunction(()=>!document.querySelector('.sidebar').classList.contains('open')&&document.querySelector('.sidebar').getBoundingClientRect().right<=1);
  await page.mouse.move(page.viewportSize().width-4,page.viewportSize().height-4);
  await page.waitForTimeout(300);
  if(id==='anomalies'&&prefix.startsWith('employee-')){
   await page.locator('[data-anomaly-ready="true"]').waitFor({timeout:45000});
   const buttons=page.locator('.wf-anomaly-actions button');
   for(const button of await buttons.all()){
    const box=await button.boundingBox();assert.ok(box&&box.x>=0&&box.x+box.width<=page.viewportSize().width+1,'異常按鈕不可超出水平視窗');
   }
  }
  assert.equal(await page.locator('#demoBanner, #pageEyebrow, .page-head').count(),0,prefix+'/'+id+' duplicate header/banner');
  const layout=await page.evaluate(()=>{
   const main=document.querySelector('.workspace main'),heading=document.querySelector('#pageTitle'),actions=document.querySelector('#pageActions'),body=document.querySelector('#appContent');
   const rect=n=>n.getBoundingClientRect(),style=n=>getComputedStyle(n);
   return {headingHeight:rect(heading).height,description:style(document.querySelector('#pageDescription')).display,crumb:style(document.querySelector('.crumb')).display,actionsEmpty:actions.children.length===0&&actions.textContent.trim()==='',actionsHeight:rect(actions).height,contentOffset:rect(body).top-rect(main).top,copy:main.innerText};
  });
  assert.ok(layout.headingHeight<=1,prefix+'/'+id+' repeated title takes space');
  assert.equal(layout.description,'none');
  assert.equal(layout.crumb,mobile?'flex':'none');
  assert.equal(await page.locator('#appContent .wf-repeated-section h2:not(.wf-sr-only)').count(),0);
  if(layout.actionsEmpty){assert.equal(layout.actionsHeight,0);assert.ok(layout.contentOffset<=26,prefix+'/'+id+' unnecessary top space '+layout.contentOffset);}
  assert.doesNotMatch(layout.copy,/本機試用資料|本機試用紀錄與企業試用共用|共用示範資料/);
  await snap(page,'ui-'+prefix+'-'+id);
  results.push({name:'介面截圖 '+prefix+'/'+id,status:'PASS',layout:{headingHeight:layout.headingHeight,actionsHeight:layout.actionsHeight,contentOffset:layout.contentOffset}});
 }
}

try{
 const p=await browser.newPage({viewport:{width:1440,height:900}});
 await check('首頁與試用入口',async()=>{const r=await p.goto(base);assert.equal(r.status(),200);await p.locator('#wmPublic').waitFor({state:'visible'});await snap(p,'01-home');assert.equal(await p.locator('#appContent').count(),0);await p.locator('#wmPublic a[href="./admin/?view=trial"]').first().click();await p.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步',null,{timeout:45000});await p.locator('#appContent .cards').waitFor({state:'visible'});await snap(p,'02-trial-schedule');});
 await check('全站品牌與 favicon 去背：四入口桌機手機檢驗',async()=>{
  for(const [name,url] of [['home',''],['admin','admin/?view=trial'],['employee','employee/?view=trial'],['mini','mini/']])for(const [mode,viewport] of [['desktop',{width:1440,height:900}],['mobile',{width:390,height:844}]]){
   const page=await browser.newPage({viewport});try{
    await page.goto(base+url);await page.locator('.wm-logo').first().waitFor();
    const actual=await page.evaluate(async()=>{
     const icon=document.querySelector('link[rel="icon"]');const imgs=[...document.querySelectorAll('.wm-logo')];const urls=[icon.href,...imgs.map(i=>i.src)];
     const data=[];for(const url of urls){
      const im=new Image();im.src=url;await im.decode();const c=document.createElement('canvas');c.width=c.height=130;const ctx=c.getContext('2d');ctx.drawImage(im,0,0,130,130);const px=ctx.getImageData(0,0,130,130).data;let transparent=0,opaque=0,white=0;for(let i=0;i<px.length;i+=4){if(px[i+3]===0)transparent++;if(px[i+3]===255)opaque++;if(px[i+3]===255&&px[i]>=245&&px[i+1]>=245&&px[i+2]>=245)white++;}
      data.push({url,transparent,opaque,white,corners:[0,129,130*129,130*130-1].map(i=>px[4*i+3])});
     }
     return {data,backgrounds:imgs.map(i=>getComputedStyle(i).backgroundColor)};
    });
    for(const image of actual.data){assert.ok(image.url.includes('transparent-20261208'));assert.ok(image.transparent>3500&&image.opaque>10000&&image.white>100);assert.deepEqual(image.corners,[0,0,0,0]);}
    assert.ok(actual.backgrounds.every(c=>c==='rgba(0, 0, 0, 0)'));await snap(page,'brand-'+name+'-'+mode);
    await page.evaluate(()=>{for(const img of document.querySelectorAll('.wm-logo'))img.parentElement.style.backgroundColor='#9cbcf1';});await snap(page,'brand-'+name+'-'+mode+'-colored');
   }finally{await page.close();}
  }
 });
 await check('全頁介面：企業與員工試用，桌面及手機逐頁截圖',async()=>{
  for(const surface of ['admin','employee'])for(const [label,viewport] of [['desktop',{width:1440,height:900}],['mobile',{width:390,height:844}]]){
   const ctx=await browser.newContext({viewport});const page=await ctx.newPage();try{
    await page.goto(base+surface+'/?view=trial');
    await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
    await auditWorkspace(page,surface+'-trial-'+label);
   }finally{await ctx.close();}
  }
 });
 await check('公開試用：全部企業選單與實際下載／設定操作',async()=>{
  const trial=await browser.newContext({viewport:{width:1440,height:900},acceptDownloads:true,geolocation:{latitude:25.033,longitude:121.5654},permissions:['geolocation']});
  const p=await trial.newPage();const errors=[],backend=[];
  await p.route('**/rest/v1/**',route=>{backend.push(route.request().url());return route.abort();});
  p.on('pageerror',e=>errors.push(e.message));
  try{
   await p.goto(base+'admin/?view=trial');
   await p.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步',null,{timeout:45000});
   const tab=async id=>{await clickNav(p,id);await p.locator('#appContent .panel, #appContent .org-surface, #appContent .cards').first().waitFor({state:'visible'});assert.equal(await p.getByText('請登入具備設定權限的企業帳號後使用此功能。',{exact:true}).count(),0);};
   for(const id of ['overview','schedule','requests','employees','org','settings','anomalies','line','periods','reports'])await tab(id);
   const download=async(selector,ext)=>{const button=p.locator(selector);await button.waitFor({state:'visible'});const [file]=await Promise.all([p.waitForEvent('download'),button.click()]);assert.ok(file.suggestedFilename().endsWith(ext));assert.equal(await file.failure(),null);};
   await download('[data-action="exportCsv"]','.csv');
   await p.locator('[data-extra="runAttendanceDetail"]').click();
   await download('[data-extra="exportAttendanceDetail"]','.csv');
   await download('[data-extra="exportAttendanceXlsx"]','.xlsx');
   await tab('settings');await p.locator('[data-action="gpsEdit"]').first().click();
   await p.locator('#wfGpsLocate').click();await p.waitForFunction(()=>document.querySelector('#latitude')?.value==='25.033'&&document.querySelector('#longitude')?.value==='121.5654');
   await p.locator('form[data-form="branch_gps"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
   assert.equal(await p.locator('#nav [data-tab="qr"]').count(),0);
   await tab('anomalies');await p.locator('[data-extra="anomalyRule"]').click();await p.locator('form[data-form="attendance_rule"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});await p.locator('[data-extra="anomalyRule"]').click();await p.locator('#grace_minutes').fill('7');await p.locator('form[data-form="attendance_rule"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});assert.ok((await p.locator('#appContent').innerText()).includes('7 分鐘'));
   await tab('line');await p.locator('[data-line="flush"]').click();await p.waitForFunction(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4'))?.trialLine?.pending===1);assert.ok((await p.locator('#appContent').innerText()).includes('等待發送'));
   await tab('schedule');await p.locator('[data-wf-availability="cutoff"]').click();await p.locator('[name="p_cutoff_hours"]').fill('12');await p.locator('form[data-form="wf_availability_cutoff"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});assert.ok((await p.locator('#appContent').innerText()).includes('12 小時'));
   await tab('org');await p.locator('[data-org="department"]').first().click();await p.locator('form[data-form="wf_org_department"] [name="name"]').fill('示範部門');await p.locator('form[data-form="wf_org_department"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});assert.ok((await p.locator('#appContent').innerText()).includes('示範部門'));
    assert.equal(await p.locator('[data-org="invite"]').count(),0,'Organization page must not invite employees');
    await tab('employees');await p.locator('[data-org="invite"]').first().click();await p.locator('[name="p_email"]').fill('demo@example.com');await p.locator('[name="p_name"]').fill('示範員工');await p.locator('form[data-form="wf_org_invite"] [type="submit"]').click();await p.getByText('示範邀請已建立',{exact:true}).waitFor();
   await p.locator('#overlay [data-action="closeModal"]').last().click();
    const rootId=await p.evaluate(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')).departments.find(x=>x.name==='示範部門').id);
    const treeMode=async(id,unitId)=>{await tab(id);const mode=p.locator('[data-org="manageMode"][data-id="tree"]');if(await mode.getAttribute('aria-pressed')!=='true')await mode.click();await p.locator('.wf-org-tabs [data-id="'+rootId+'"]').click();if(unitId!==rootId)await p.locator('.wf-org-tree-name[data-id="'+unitId+'"]').click();};
    await treeMode('org',rootId);
    await p.locator('.wf-org-detail [data-org="department"]').first().click();
   await p.locator('form[data-form="wf_org_department"] [name="name"]').fill('平行體系的下級');
    assert.equal(await p.locator('form[data-form="wf_org_department"] [name="cross_location"]').isChecked(),true);
   await p.locator('form[data-form="wf_org_department"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
    const childId=await p.evaluate(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')).departments.find(x=>x.name==='平行體系的下級').id);
    await treeMode('employees',childId);
    const child=p.locator('.wf-org-detail');
    assert.equal(await child.locator('[data-org="editUnit"]').count(),0);
   await child.locator('[data-org="grantUnit"]').first().click();
   const grant=p.locator('form[data-form="wf_org_grant_unit"]');
   const chosen=await grant.locator('[name="p_member"]').inputValue();
   await grant.locator('[name="p_review"]').uncheck();
   await grant.locator('[type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
   await p.waitForFunction(id=>{const d=JSON.parse(localStorage.getItem('wm_work_trial_v4')||'{}');const u=d.departments?.find(x=>x.name==='平行體系的下級'),m=d.members?.find(x=>x.id===id);return !!u&&u.cross_location===true&&!!u.parent_department_id&&m?.role==='manager'&&m.org_review_enabled===false&&m.org_managed_unit_ids?.includes(u.id);},chosen);
   await snap(p,'org-chart-parallel-structures');
   // Create a second manager without changing the seeded employee used in the separate employee trial.
   await child.locator('[data-org="grantUnit"]').first().click();
   const second=p.locator('form[data-form="wf_org_grant_unit"]');
   const candidate=await second.locator('[name="p_member"] option').evaluateAll((xs,first)=>xs.find(x=>x.value&&x.value!==first)?.value,chosen);
   assert.ok(candidate);await second.locator('[name="p_member"]').selectOption(candidate);await second.locator('[type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
   const before=await p.evaluate(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')));
   const unit=before.departments.find(x=>x.name==='平行體系的下級');
   const member=before.members.find(x=>x.role==='employee'&&x.branch_id!==unit.branch_id)||before.members.find(x=>x.role==='employee');
   const payload={format:'work-org-v1',tenant_id:before.tenant.id,units:[],members:[{id:member.id,org_secondary_unit_ids:[unit.id]}]};
    await treeMode('org',childId);
    const openOrgSettings=async()=>{const settings=p.locator('.wf-org-settings');if(await settings.getAttribute('open')===null)await settings.locator('summary').first().click();};
    await openOrgSettings();await download('[data-org="exportOrg"]','.json');
   await p.locator('[data-org="importOrg"]').click();
   await p.locator('form[data-form="wf_org_import"] textarea').fill(JSON.stringify(payload));
   p.once('dialog',d=>d.accept());await p.locator('form[data-form="wf_org_import"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
   await p.waitForFunction(({member,unit})=>JSON.parse(localStorage.getItem('wm_work_trial_v4')).members.find(m=>m.id===member)?.org_secondary_unit_ids?.includes(unit),{member:member.id,unit:unit.id});
   await openOrgSettings();await p.locator('[data-org="delegation"]').click();
   const delegate=p.locator('form[data-form="wf_org_delegation"]');
   await delegate.locator('[name="principal"]').selectOption(chosen);await delegate.locator('[name="delegate"]').selectOption(candidate);
   for(const cb of await delegate.locator('[name="kinds"]').all())await cb.uncheck();
   await delegate.locator('[name="kinds"][value="leave"]').check();
   await delegate.locator('[type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
   await p.waitForFunction(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')).orgDelegations?.some(g=>g.kinds.length===1&&g.kinds[0]==='leave'&&!g.revoked_at));
   await snap(p,'org-advanced-delegation-matrix');
   p.once('dialog',d=>d.accept());await openOrgSettings();await p.locator('[data-org="revokeDelegate"]').first().click();
   await p.waitForFunction(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')).orgDelegations?.some(g=>g.revoked_at));
   await openOrgSettings();await p.locator('[data-org="history"]').click();await p.locator('form[data-form="wf_org_history"] [type="submit"]').click();
   await p.locator('#wfOrgHistoryResult').getByText('平行體系的下級',{exact:true}).waitFor();await snap(p,'org-history');
   await p.locator('#overlay [data-action="closeModal"]').first().click();
   await child.locator('[data-org="editUnit"]').click();
   const edit=p.locator('form[data-form="wf_org_department"]');
   const day=await edit.locator('[name="wf_effective"]').inputValue();
   const tomorrow=new Date(Date.parse(day+'T12:00:00Z')+86400000).toISOString().slice(0,10);
   await edit.locator('[name="name"]').fill('未來生效單位');await edit.locator('[name="wf_effective"]').fill(tomorrow);
   await edit.locator('[type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
   await p.waitForFunction(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')).orgPlans?.some(x=>x.status==='pending'));
   assert.equal(await p.getByRole('heading',{name:'未來生效單位',exact:true}).count(),0);
   await snap(p,'org-effective-plan');p.once('dialog',d=>d.accept());await openOrgSettings();await p.locator('[data-org="cancelPlan"]').first().click();
   await p.waitForFunction(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')).orgPlans?.some(x=>x.status==='cancelled'));

   await tab('schedule');await p.locator('[data-action="newTemplate"]').click();await p.locator('form[data-form="template"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});assert.ok((await p.locator('#appContent').innerText()).includes('示範班型'));
   await p.reload();await p.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   await tab('schedule');assert.ok((await p.locator('#appContent').innerText()).includes('示範班型'));assert.ok((await p.locator('#appContent').innerText()).includes('12 小時'));
   await tab('anomalies');assert.ok((await p.locator('#appContent').innerText()).includes('7 分鐘'));
   await tab('requests');await p.locator('[data-extra="newLeaveGrant"]').click();await p.locator('form[data-form="leave_grant"] [type="submit"]').click();await p.locator('#overlay').waitFor({state:'hidden'});
   await tab('periods');await p.locator('[data-action="monthPreview"]').click();await download('[data-action="monthExport"]','.csv');
   assert.deepEqual(errors,[]);assert.deepEqual(backend,[],'Trial must not use the server database');
   await tab('org');assert.ok((await p.locator('#appContent').innerText()).includes('示範部門'));await tab('employees');assert.ok((await p.locator('#appContent').innerText()).includes('demo@example.com'));
   const fresh=await browser.newContext();try{const other=await fresh.newPage();await other.goto(base+'admin/?view=trial');await other.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');await clickNav(other,'anomalies');assert.ok((await other.locator('#appContent').innerText()).includes('5 分鐘'));}finally{await fresh.close();}
   await snap(p,'trial-complete');
  }finally{await trial.close();}
 });
 await check('企業與員工雙向試用切換、操作及本機保存',async()=>{
  const ctx=await browser.newContext({viewport:{width:1280,height:800},acceptDownloads:true});const page=await ctx.newPage();const backend=[];
  await page.route('**/rest/v1/**',route=>{backend.push(route.request().url());return route.abort();});
  try{
   await page.goto(base+'admin/?view=trial');await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/employee/?view=trial');await page.getByText('立即打卡',{exact:true}).waitFor();
   assert.equal(await page.locator('#overlay').isVisible(),false);assert.equal(await page.locator('#nav [data-tab="employees"]').isVisible(),false);assert.equal(await page.locator('#nav [data-tab="qr"]').count(),0);
   await page.getByText('立即打卡',{exact:true}).click();
   const punchButtons=()=>page.locator('[data-action="clock"][data-kind]');
   await punchButtons().first().waitFor({state:'visible'});
   assert.equal(await punchButtons().count(),2,'Rest punch buttons must be off by default');
   const setBreakPunch=async enabled=>{
    await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/admin/?view=trial');
    await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
    await clickNav(page,'settings');
    const checkbox=page.locator('#wfBreakPunchEnabled');
    await checkbox.setChecked(enabled);await page.locator('[data-wf-save-break-punch]').click();
    await page.waitForFunction(enabled=>JSON.parse(localStorage.getItem('wm_work_trial_v4')||'{}').attendanceRules?.break_punch_enabled===enabled,enabled);
    await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/employee/?view=trial');
    await page.getByText('立即打卡',{exact:true}).click();
    await punchButtons().first().waitFor({state:'visible'});
    assert.equal(await punchButtons().count(),enabled?4:2);
   };
   await setBreakPunch(true);
   await page.reload();await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   await clickNav(page,'punch');await punchButtons().first().waitFor({state:'visible'});assert.equal(await punchButtons().count(),4,'Rest punch setting must survive reload');
   await setBreakPunch(false);
   await clickNav(page,'schedule');
   await page.locator('[data-wf-employee-schedule="mine"]').waitFor();
   await page.locator('[data-wf-employee-schedule="org"]').click();
   const orgPanel=page.locator('#appContent .panel').first();
   await orgPanel.getByText('可見範圍：總店營運部',{exact:false}).waitFor();
   assert.ok((await orgPanel.innerText()).includes('張小安'));
   assert.ok(!(await orgPanel.innerText()).includes('李小宇'));
   await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/admin/?view=trial');
   await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   await clickNav(page,'org');
   const levelInputs=page.locator('#wfOrgLevelEditor [data-wf-org-level-name]');
   assert.equal(await levelInputs.count(),3);
   await levelInputs.nth(0).fill('大區');
   await levelInputs.nth(1).fill('工作小隊');
   await page.locator('[data-wf-org-level-add]').click();
   await levelInputs.nth(3).fill('自訂第四層');
   assert.equal(await levelInputs.count(),4);
   assert.equal(await page.locator('#wfOrgScheduleScope option[value="4"]').textContent(),'自訂第四層');
   await page.locator('[data-wf-org-level-move="3"][data-step="-1"]').click();
   assert.equal(await levelInputs.nth(2).inputValue(),'自訂第四層');
   await page.locator('[data-wf-org-level-move="2"][data-step="1"]').click();
   await page.locator('[data-wf-org-level-remove="3"]').click();
   assert.equal(await levelInputs.count(),3);
   assert.equal(await page.locator('#wfOrgScheduleScope option[value="1"]').textContent(),'大區');
   assert.equal(await page.locator('#wfOrgScheduleScope').isVisible(),false,'Legacy scope is intentionally collapsed');
   await page.getByText('舊版班表範圍（新規則啟用後不適用）',{exact:true}).click();
   await page.locator('#wfOrgScheduleScope').selectOption('1');
   await page.locator('[data-wf-org-scope-save]').click();
   await page.waitForFunction(()=>{const r=JSON.parse(localStorage.getItem('wm_work_trial_v4')||'{}').attendanceRules;return r?.org_schedule_level===1&&JSON.stringify(r.org_level_names)===JSON.stringify(['大區','工作小隊','組']);});
   await page.reload();await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   await clickNav(page,'org');
   await page.locator('#wfOrgLevel0').waitFor();
   assert.equal(await page.locator('#wfOrgLevel0').inputValue(),'大區');
   assert.equal(await page.locator('#wfOrgScheduleScope').inputValue(),'1');
   await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/employee/?view=trial');
   await clickNav(page,'schedule');
   await page.locator('[data-wf-employee-schedule="org"]').click();
   await orgPanel.getByText('可見範圍：總店營運處',{exact:false}).waitFor();
   assert.ok((await orgPanel.innerText()).includes('許雅婷'));
   assert.ok(!(await orgPanel.innerText()).includes('李小宇'));
   await page.locator('[data-wf-employee-schedule="mine"]').click();
   assert.ok(!(await page.locator('#appContent').innerText()).includes('李小宇'));
   await clickNav(page,'punch');
   await page.locator('[data-action="clock"][data-kind="IN"]').click();await page.waitForFunction(()=>document.querySelector('#appContent')?.innerText.includes('上班未結束'));
   await clickNav(page,'anomalies');
   assert.equal(await page.locator('[data-extra="anomalyExplain"]').count(),4);
   assert.equal(await page.locator('[data-extra="anomalyOwnCorrection"]').count(),2);
   const an=page.locator('[data-extra="anomalyExplain"]').first();const anomalyId=await an.getAttribute('data-id');await an.click();
   await page.locator('form[data-form="attendance_explain"] textarea').fill('測試異常說明');await page.locator('form[data-form="attendance_explain"] [type="submit"]').click();
   await page.getByText('測試異常說明',{exact:true}).waitFor();await snap(page,'anomaly-employee-explanation');
   await page.locator('[data-extra="anomalyOwnCorrection"]').first().click();
   assert.ok((await page.locator('form[data-form="request"] [name="correction_type"]').inputValue()).includes('漏'));
   await page.locator('#overlay [data-action="closeModal"]').first().click();
   await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/admin/?view=trial');await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   await clickNav(page,'anomalies');await page.locator('[data-extra="anomalyManageView"]').click();
   await page.getByText('測試異常說明',{exact:true}).waitFor();await page.locator('[data-extra="anomalyResolve"][data-id="'+anomalyId+'"]').click();
   await page.locator('form[data-form="attendance_resolve"] textarea').fill('主管確認完成');await page.locator('form[data-form="attendance_resolve"] [type="submit"]').click();await page.getByText('主管確認完成',{exact:true}).waitFor();await snap(page,'anomaly-manager-resolution');
   await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/employee/?view=trial');await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');await clickNav(page,'anomalies');await page.getByText('主管確認完成',{exact:true}).waitFor();assert.equal(await page.locator('[data-extra="anomalyExplain"][data-id="'+anomalyId+'"]').count(),0);await snap(page,'anomaly-employee-resolved');
   await clickNav(page,'requests');await page.locator('[data-action="newLeaveRequest"]').click();await page.locator('[name="reason"]').fill('員工試用驗收');await page.locator('form[data-form="request"] [type="submit"]').click();await page.locator('#overlay').waitFor({state:'hidden'});await page.getByText('員工試用驗收',{exact:true}).waitFor();
   // Middle manager may review assigned subordinate requests, not their own or another tree.
   await clickNav(page,'approvals');const queue=page.locator('#appContent');
   assert.ok((await queue.innerText()).includes('陳小美'));assert.ok(!(await queue.innerText()).includes('李小宇'));assert.ok(!(await queue.innerText()).includes('員工試用驗收'));
   await snap(page,'trial-middle-review');page.once('dialog',d=>d.accept());
   await queue.getByRole('row').filter({hasText:'陳小美'}).getByRole('button',{name:'核准',exact:true}).click();await queue.getByRole('row').filter({hasText:'陳小美'}).getByText('已核准',{exact:true}).waitFor();
   await clickNav(page,'overview');await page.locator('#wfTrialRole').selectOption('W006');
   await clickNav(page,'approvals');const upperRow=queue.getByRole('row').filter({hasText:'員工試用驗收'});await upperRow.waitFor();await snap(page,'trial-superior-review');page.once('dialog',d=>d.accept());await upperRow.getByRole('button',{name:'核准',exact:true}).click();await upperRow.getByText('已核准',{exact:true}).waitFor();
   await clickNav(page,'overview');await page.locator('#wfTrialRole').selectOption('W002');await clickNav(page,'requests');await queue.getByRole('row').filter({hasText:'員工試用驗收'}).getByText('已核准',{exact:true}).waitFor();await snap(page,'trial-middle-approved');
   await clickNav(page,'inbox');await page.getByText('本週班表已發布',{exact:true}).waitFor();await page.locator('[data-action="readNotice"]').first().click();await page.getByText('已讀',{exact:true}).waitFor();
   await page.reload();await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');await clickNav(page,'requests');await page.getByText('員工試用驗收',{exact:true}).waitFor();
   await page.locator('#wfTrialSwitch').click();await page.waitForURL('**/admin/?view=trial');await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');assert.deepEqual(backend,[]);
  }finally{await ctx.close();}
 });
 await check('員工試用換班三方操作與跨分頁隔離',async()=>{
  const ctx=await browser.newContext({viewport:{width:1280,height:900}}),page=await ctx.newPage(),backend=[],errors=[];
  await page.route('**/rest/v1/**',route=>{backend.push(route.request().url());return route.abort();});
  page.on('pageerror',e=>errors.push(e.message));
  const ready=()=>page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
  const actor=async code=>{await clickNav(page,'overview');await page.locator('#wfTrialRole').selectOption(code);await ready();};
  const data=()=>page.evaluate(()=>JSON.parse(localStorage.getItem('wm_work_trial_v4')));
  const tag='換班瀏覽器驗收';
  try{
   await page.goto(base+'employee/?view=trial');await ready();
   await actor('W006');await clickNav(page,'inbox');await page.getByText('本週班表已發布',{exact:true}).waitFor();
   await clickNav(page,'anomalies');await page.locator('[data-anomaly-ready="true"]').waitFor();
   assert.equal(await page.locator('[data-extra="anomalyResolve"]').count(),0);assert.ok(await page.locator('[data-extra="anomalyExplain"]').count()>0);await snap(page,'trial-superior-anomaly');
   await actor('W003');await clickNav(page,'schedule');await page.locator('[data-extra="newSwap"]').click();
   const form=page.locator('form[data-form="swap_create"]'),from=form.locator('[name="source_shift_id"]'),to=form.locator('[name="target_shift_id"]');
   await form.getByText('已同步最新班表；請確認雙方班次後送出。',{exact:true}).waitFor();
   const initial=await data(),sourceMember=initial.members.find(m=>m.employee_code==='W003'),targetMember=initial.members.find(m=>m.employee_code==='W011');
   const ownOptions=await from.locator('option').evaluateAll(els=>els.map(el=>el.value));
   assert.ok(ownOptions.length>0);assert.ok(ownOptions.every(id=>initial.shifts.find(s=>s.id===id)?.member_id===sourceMember.id));
   const source=initial.shifts.find(s=>s.id===ownOptions[0]),target=initial.shifts.find(s=>s.member_id===targetMember.id&&s.status==='published'&&s.starts_at===source.starts_at&&s.ends_at===source.ends_at);
   assert.ok(target,'需要同時段且可交換的另一位同事班次');
   await from.selectOption(source.id);await to.selectOption(target.id);await form.locator('[name="reason"]').fill(tag);await snap(page,'trial-swap-create');
   await form.locator('[type="submit"]').click();await page.locator('#overlay').waitFor({state:'hidden'});await ready();
   const request=(await data()).requests.find(r=>r.reason===tag);assert.ok(request);
   await actor('W002');await clickNav(page,'approvals');
   const row=page.locator('#appContent tr').filter({hasText:tag});await row.getByText('等待對方同意',{exact:true}).waitFor();assert.equal(await row.locator('[data-action="approve"]').count(),0);
   await actor('W011');await clickNav(page,'requests');const consent=page.locator('[data-extra="swapConsent"][data-id="'+request.id+'"]');await consent.waitFor();await snap(page,'trial-swap-consent');
   page.once('dialog',d=>d.accept());await consent.click();await ready();
   await actor('W002');await clickNav(page,'approvals');const approve=row.locator('[data-action="approve"]');await approve.waitFor();await snap(page,'trial-swap-review');
   page.once('dialog',d=>d.accept());await approve.click();await row.getByText('已核准',{exact:true}).waitFor();await ready();
   const result=await data();assert.equal(result.requests.find(r=>r.id===request.id).status,'approved');assert.equal(result.shifts.find(s=>s.id===source.id).member_id,targetMember.id);assert.equal(result.shifts.find(s=>s.id===target.id).member_id,sourceMember.id);await snap(page,'trial-swap-approved');
   assert.deepEqual(backend,[],'所有公開試用換班操作不得存取後端');assert.deepEqual(errors,[]);
  }finally{await ctx.close();}
 });
 await check('註冊入口',async()=>{await p.goto(base+'admin/?view=register');await p.locator('#registerTab').waitFor({state:'visible'});assert.equal(await p.locator('#registerTab').getAttribute('aria-pressed'),'true');await snap(p,'03-register');});
 await p.close();
 for(const [id,company] of [['owner',ORG_QA_COMPANY],['manager',ORG_QA_COMPANY],['staffA',ORG_QA_COMPANY],['external',ORG_QA_COMPANY_B]]){
  await check('固定角色登入 '+id,async()=>{const u=ORG_QA_USERS.find(x=>x.id===id);const ctx=await browser.newContext({viewport:id==='staffA'?{width:390,height:844}:{width:1440,height:900}});const p=await ctx.newPage();try{await p.goto(base+'admin/?view=login');const form=p.locator('#overlay form[data-form="auth"]');await form.locator('[name="email"]').fill(u.email);await form.locator('[name="password"]').fill(u.password);await waitForFixedRoleSync(p,form);const names=await p.locator('#tenantPicker option').allTextContents();assert.ok(names.includes(company),'Expected isolated QA company');assert.ok(!names.includes(company===ORG_QA_COMPANY?ORG_QA_COMPANY_B:ORG_QA_COMPANY),'Cross-tenant data exposed');if(id==='staffA'||id==='external'){const role=await p.locator('#wfIdentity').textContent();if(role.includes('一般員工')){assert.equal(await p.locator('#pageTitle').textContent(),'員工請使用工作入口');assert.equal(await p.locator('#nav button:visible').count(),0);}}await snap(p,'04-'+id);if(id==='owner')await auditWorkspace(p,'admin-owner-desktop');await p.locator('#authBtn').click();}finally{await ctx.close();}});
 }
 for(const [id,viewport,tab] of [['staffA',{width:1440,height:900},'punch'],['staffA',{width:390,height:844},'requests'],['manager',{width:1440,height:900},'approvals']]){
  await check('普通連結員工登入 '+id+' '+tab,async()=>{
   const u=ORG_QA_USERS.find(x=>x.id===id),ctx=await browser.newContext({viewport}),page=await ctx.newPage();
   let lineCalls=0;page.on('request',r=>{if(/static\.line-scdn\.net\/liff|miniapp\.line\.me/.test(r.url()))lineCalls++;});
   try{
    const r=await page.goto(base+'employee/?tab='+tab);assert.equal(r.status(),200);
    const form=page.locator('#overlay form[data-form="auth"]');await form.locator('[name="email"]').fill(u.email);await form.locator('[name="password"]').fill(u.password);await form.locator('#authSubmit').click();
    await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步'&&document.querySelector('#modePill')?.classList.contains('real-pill'),null,{timeout:45000});
    const wanted={punch:'出勤打卡',requests:'差勤申請',approvals:'審核中心'}[tab];
    assert.equal(await page.locator('#pageTitle').textContent(),wanted);
    assert.equal(await page.locator('#nav button[data-tab="settings"]').getAttribute('hidden'),'');
    if(id==='staffA')assert.equal(await page.locator('#nav button[data-tab="approvals"]').getAttribute('hidden'),'');
    assert.equal(lineCalls,0,'ordinary employee portal must not require the LINE SDK or MINI App');
    await snap(page,'07-direct-'+id+'-'+tab);await auditWorkspace(page,'employee-'+id+'-'+(viewport.width<=760?'mobile':'desktop'));
   }finally{await ctx.close();}
  });
 }
 await check('正式 QA 異常：本人提交與主管結案、員工查看結果',async()=>{
  const fixture='59ea4b4d-8dfe-44a8-938a-c754f3bb1d29',missing='6ae6ff81-dfb3-4412-ae5e-e303b883fc21';
  const login=async(id,surface,viewport)=>{
   const u=ORG_QA_USERS.find(x=>x.id===id),ctx=await browser.newContext({viewport}),page=await ctx.newPage();
   await page.goto(base+surface);const form=page.locator('#overlay form[data-form="auth"]');await form.locator('[name="email"]').fill(u.email);await form.locator('[name="password"]').fill(u.password);await form.locator('#authSubmit').click();
   await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步'&&document.querySelector('#modePill')?.classList.contains('real-pill'),null,{timeout:45000});return {ctx,page};
  };
  const query=async page=>{
   await page.locator('#anomalyFrom').fill('2026-12-07');await page.locator('#anomalyThrough').fill('2026-12-07');await page.locator('[data-extra="lookupAttendance"]').click();
   await page.locator('[data-anomaly-ready="true"]').waitFor({timeout:45000});
  };
  const staff=await login('staffA','employee/?tab=anomalies',{width:390,height:844});let owner;
  try{
   await query(staff.page);
   const card=staff.page.locator('[data-anomaly-id="'+fixture+'"]'),missingCard=staff.page.locator('[data-anomaly-id="'+missing+'"]');
   await card.waitFor();await missingCard.waitFor();
   const [refreshResponse]=await Promise.all([staff.page.waitForResponse(r=>r.url().includes('/rpc/wm_refresh_attendance')&&r.request().method()==='POST',{timeout:45000}),query(staff.page)]);assert.ok(refreshResponse.ok());
   await missingCard.locator('[data-extra="anomalyOwnCorrection"]').click();
   await staff.page.locator('form[data-form="request"] [name="correction_type"]').waitFor();
   assert.equal(await staff.page.locator('form[data-form="request"] [name="correction_type"]').inputValue(),'漏下班卡');await snap(staff.page,'anomaly-real-correction-form');
   const correctionForm=staff.page.locator('form[data-form="request"]');
   const correctionTag='QA補卡完整驗收-'+Date.now();
   await correctionForm.locator('[name="starts_at"]').fill('2026-12-07T09:00');
   await correctionForm.locator('[name="ends_at"]').fill('2026-12-07T18:00');
   await correctionForm.locator('[name="reason"]').fill(correctionTag);
   const [submitted]=await Promise.all([staff.page.waitForResponse(r=>r.url().includes('/rpc/wm_submit_request')&&r.request().method()==='POST',{timeout:45000}),correctionForm.locator('[type="submit"]').click()]);
   assert.ok(submitted.ok(),'補卡送出失敗');const correctionResult=await submitted.json();const correctionId=correctionResult.id||correctionResult[0]?.id;assert.ok(correctionId);
   await staff.page.locator('#overlay').waitFor({state:'hidden'});
   const reviewer=await login('owner','employee/?tab=approvals',{width:1280,height:800});
   try{
    reviewer.page.on('dialog',dialog=>dialog.accept());
    const approve=reviewer.page.locator('[data-action="approve"][data-id="'+correctionId+'"]');await approve.waitFor({timeout:45000});
    const [approved]=await Promise.all([reviewer.page.waitForResponse(r=>r.url().includes('/rpc/wm_decide_request')&&r.request().method()==='POST',{timeout:45000}),approve.click()]);
    assert.ok(approved.ok(),'主管補卡核准失敗');const approval=await approved.json();assert.equal((approval.id?approval:approval[0]).status,'approved');
    await approve.waitFor({state:'hidden'});await snap(reviewer.page,'anomaly-correction-approved-manager');
   }finally{await reviewer.ctx.close();}
   await staff.page.locator('#refreshBtn').click();await staff.page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');await staff.page.locator('#menuToggle').click();await clickNav(staff.page,'requests');
   const reasonButton=staff.page.locator('[data-extra="requestHistoryReason"][data-id="'+correctionId+'"]');await reasonButton.waitFor({timeout:45000});const resultRow=reasonButton.locator('xpath=ancestor::tr');assert.ok((await resultRow.innerText()).includes('已核准'),'員工未看到補卡核准狀態');await snap(staff.page,'anomaly-correction-approved-employee');
   await reasonButton.click();await staff.page.locator('#overlay').getByText(correctionTag,{exact:false}).waitFor();await staff.page.locator('#overlay [data-action="closeModal"]').first().click();
   await staff.page.locator('#menuToggle').click();await clickNav(staff.page,'anomalies');await query(staff.page);
   // The fixed QA case is reusable for read-only regression after the first verified resolution.
   const explain=card.locator('[data-extra="anomalyExplain"]');
   if(await explain.count()){
    await explain.click();await staff.page.locator('form[data-form="attendance_explain"] textarea').fill('正式QA本人說明驗收');await staff.page.locator('form[data-form="attendance_explain"] [type="submit"]').click();
    await card.getByText('正式QA本人說明驗收',{exact:true}).waitFor();
   }
   await snap(staff.page,'anomaly-real-staff-mobile');
   owner=await login('owner','admin/?view=login',{width:1280,height:800});
   await clickNav(owner.page,'anomalies');await owner.page.locator('[data-extra="anomalyManageView"]').click();await query(owner.page);
   const managed=owner.page.locator('[data-anomaly-id="'+fixture+'"]');await managed.getByText('正式QA本人說明驗收',{exact:true}).waitFor();
   const resolve=managed.locator('[data-extra="anomalyResolve"]');
   if(await resolve.count()){
    await resolve.click();await owner.page.locator('form[data-form="attendance_resolve"] textarea').fill('正式QA主管確認結案');await owner.page.locator('form[data-form="attendance_resolve"] [type="submit"]').click();
   }
   await managed.getByText('正式QA主管確認結案',{exact:true}).waitFor();await snap(owner.page,'anomaly-real-manager');
   await query(staff.page);await card.getByText('正式QA主管確認結案',{exact:true}).waitFor();assert.equal(await card.locator('[data-extra="anomalyExplain"]').count(),0);await snap(staff.page,'anomaly-real-staff-resolved');
  }finally{await staff.ctx.close();if(owner)await owner.ctx.close();}
 });
 await check('獨立 MINI App',async()=>{const p=await browser.newPage({viewport:{width:390,height:844}});const r=await p.goto(base+'mini/');assert.equal(r.status(),200);await p.locator('#wfMiniBanner').waitFor({state:'visible',timeout:30000});await p.waitForFunction(()=>document.querySelector('#pageDescription')?.textContent==='請在 LINE 內使用。',null,{timeout:45000});assert.equal(await p.locator('#nav button:visible').count(),0);await snap(p,'05-mini');await p.close();});
 for(const env of ['developing','review','published']){
  await check('LINE 已登記入口 '+env,async()=>{
   const page=await browser.newPage({viewport:{width:390,height:844}});
   const scriptResponses=[];
   page.on('response',r=>{if(r.url().includes('/Work/mini/app.js'))scriptResponses.push(r.status());});
   try{
    const target=base+'mini/?line_env='+env+'&liff.state='+encodeURIComponent('?tab=punch');
    const response=await page.goto(target);assert.equal(response.status(),200);
    await page.waitForFunction(()=>document.querySelector('#pageDescription')?.textContent==='請在 LINE 內使用。',null,{timeout:45000});
    assert.equal(new URL(await page.evaluate(()=>document.baseURI)).pathname,'/Work/mini/');
    assert.equal(new URL(page.url()).pathname,new URL(target).pathname);
    const finalParams=new URL(page.url()).searchParams;
    // LIFF consumes liff.state during initialization. Verify either the original
    // envelope or its restored application parameter; never require the envelope to persist.
    assert.ok(finalParams.get('liff.state')==='?tab=punch'||finalParams.get('tab')==='punch','LIFF did not preserve or restore the requested tab: '+JSON.stringify([...finalParams.keys()]));
    assert.equal(await page.locator('#nav button:visible').count(),0);
    assert.ok(scriptResponses.some(status=>status===200||status===304),'Canonical Work application did not load');
    await snap(page,'06-line-endpoint-'+env);
   }finally{await page.close();}
  });
 }
 await runAdminFeatureAcceptance({browser,account:ORG_QA_USERS.find(x=>x.id==='owner'),company:ORG_QA_COMPANY,foreignCompany:ORG_QA_COMPANY_B,out,check});
}finally{await writeFile(new URL('result.json',out),JSON.stringify(results,null,2));await browser.close();}
