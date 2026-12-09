// Run from workforce-management/: node cf-pages-build.mjs && node tests/workforce-trial-swap-offer-browser.cjs
// No network, accounts or real shifts: Chromium loads the built entry from a routed local origin.
const assert=require('node:assert/strict');
const fs=require('node:fs/promises');
const path=require('node:path');
const {chromium}=require('playwright');
const base='http://localhost:37763';
const dist=path.resolve(__dirname,'../dist');
const dataKey='wm_work_trial_v4';

(async()=>{
 const browser=await chromium.launch({headless:true,executablePath:process.env.WF_CHROMIUM||undefined});
 try{
  for(const width of [390,1280]){
   const context=await browser.newContext({viewport:{width,height:900},serviceWorkers:'block'});
   const page=await context.newPage(),external=[],errors=[];
   page.setDefaultTimeout(10000);
   page.on('pageerror',e=>errors.push(e.message));
   await context.route('**/*',async route=>{
    const request=route.request(),url=new URL(request.url());
    if(url.origin!==base||request.method()!=='GET'){external.push(request.method()+' '+url.pathname);return route.abort();}
    const file=path.join(dist,url.pathname,url.pathname.endsWith('/')?'index.html':'');
    return route.fulfill({path:file}).catch(()=>route.fulfill({status:404,body:'Not Found'}));
   });
   const ready=()=>page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步');
   const nav=async key=>{
    const item=page.locator('#nav button[data-tab="'+key+'"]');
    if(width<=760&&!await page.locator('.sidebar.open').count())await page.locator('#menuToggle').click();
    const group=item.locator('xpath=ancestor::details[1]');
    if(await group.count()&&await group.getAttribute('open')===null)await group.locator('summary').click();
    await item.click();
   };
   const actor=async code=>{await nav('overview');await page.locator('#wfTrialRole').selectOption(code);await ready();};
   const read=()=>page.evaluate(key=>JSON.parse(localStorage.getItem(key)),dataKey);
   const soon=()=>page.locator('#overlay form[data-form="swap_create"]');
   const submit=async (tag,selected)=>{
    await actor('W003');await nav('schedule');await page.locator('[data-extra="newSwap"]').click();
    const form=soon(),from=form.locator('[name="source_shift_id"]'),to=form.locator('[name="target_shift_id"]');
    await form.getByText('已同步最新班表；請確認雙方班次後送出。',{exact:true}).waitFor();
    const d=await read(),sourceId=selected?.source||await from.locator('option').first().getAttribute('value');
    const own=d.shifts.find(s=>s.id===sourceId);assert.ok(own);
    const target=d.shifts.find(s=>s.id===(selected?.target||''))||d.shifts.find(s=>s.member_id===d.members.find(m=>m.employee_code==='W011').id&&s.status==='published'&&s.starts_at===own.starts_at&&s.ends_at===own.ends_at);
    assert.ok(own&&target);
    await from.selectOption(own.id);await to.selectOption(target.id);await form.locator('[name="reason"]').fill(tag);
    await form.locator('[type="submit"]').click();await page.locator('#overlay').waitFor({state:'hidden'});await ready();
    return {source:own.id,target:target.id,id:(await read()).requests.find(r=>r.reason===tag).id};
   };
   const open=async code=>{await actor(code);await nav('requests');};
   const offer=id=>page.locator('[data-wf-trial-swap-offer="'+id+'"]');
   const acceptDialog=()=>page.once('dialog',dialog=>dialog.accept());
   const edit=async (swap,restore=false)=>page.evaluate(({swap,restore,key})=>{
    const db=JSON.parse(localStorage.getItem(key));
    const changed=db.shifts.find(s=>s.id===swap.target);
    const saved=db.requests.find(r=>r.id===swap.id).swap_target_offer;
    changed.ends_at=restore?saved.ends_at:new Date(Date.parse(saved.ends_at)+60*60000).toISOString();
    db.trialRevision=crypto.randomUUID();localStorage.setItem(key,JSON.stringify(db));
   },{swap,restore,key:dataKey});
   await page.goto(base+'/employee/?view=trial');await ready();
   const first=await submit('過期提案驗收');
   await open('W005');assert.equal(await offer(first.id).count(),0,'another member sees no offer');
   await open('W011');const card=offer(first.id);
   await card.getByText('我原本的班次：',{exact:true}).waitFor();
   await card.getByText('交換後我會上的班次：',{exact:true}).waitFor();
   assert.equal(await card.getByRole('button',{name:'同意',exact:true}).count(),1);
   if(process.env.WF_SWAP_SCREENSHOT_DIR)await card.screenshot({path:path.join(process.env.WF_SWAP_SCREENSHOT_DIR,'trial-swap-offer-'+width+'.png')});
   await edit(first);
   // The stale button is still visible until refresh, but the click must not update local data.
   acceptDialog();await card.getByRole('button',{name:'同意',exact:true}).click();
   await page.locator('#toast').getByText(/班次已變更或已開始/).last().waitFor();
   assert.equal((await read()).requests.find(r=>r.id===first.id).target_accepted_at,undefined);
   await page.reload();await ready();await open('W011');
   await card.getByText(/無法確認原提案/).waitFor();
   assert.equal(await card.getByRole('button',{name:'同意',exact:true}).count(),0);
   acceptDialog();await card.getByRole('button',{name:'拒絕',exact:true}).click();
   await card.waitFor({state:'detached'});
   assert.equal((await read()).requests.find(r=>r.id===first.id).status,'rejected');
   await edit(first,true);
   const second=await submit('正常提案驗收',first);
   await open('W011');const valid=offer(second.id);
   acceptDialog();await valid.getByRole('button',{name:'同意',exact:true}).click();await valid.getByText('已同意，待主管審核',{exact:true}).waitFor();
   await actor('W002');await nav('approvals');const review=page.locator('#appContent tr').filter({hasText:'正常提案驗收'});
   await review.getByRole('button',{name:'核准',exact:true}).waitFor();
   await edit(second);
   acceptDialog();await review.getByRole('button',{name:'核准',exact:true}).click();
   await page.locator('#toast').getByText(/班表已變更或已開始/).last().waitFor();
   assert.equal((await read()).requests.find(r=>r.id===second.id).status,'pending');
   await edit(second,true);
   acceptDialog();await review.getByRole('button',{name:'核准',exact:true}).click();
   await review.getByText('已核准',{exact:true}).waitFor();
   const final=await read();
   assert.equal(final.shifts.find(s=>s.id===second.source).member_id,final.members.find(m=>m.employee_code==='W011').id);
   assert.equal(final.shifts.find(s=>s.id===second.target).member_id,final.members.find(m=>m.employee_code==='W003').id);
   assert.deepEqual(external,[]);assert.deepEqual(errors,[]);
   console.log('PASS',width,'px: private offer, stale consent, decline, stale approval, valid approval; no external requests');
   await context.close();
  }
 }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
