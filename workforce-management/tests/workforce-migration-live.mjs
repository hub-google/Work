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
async function snap(page,name){await page.screenshot({path:new URL(name+'.png',out).pathname,fullPage:true});}
try{
 const p=await browser.newPage({viewport:{width:1440,height:900}});
 await check('首頁與試用入口',async()=>{const r=await p.goto(base);assert.equal(r.status(),200);await p.locator('#wmPublic').waitFor({state:'visible'});await snap(p,'01-home');assert.equal(await p.locator('#appContent').count(),0);await p.locator('#wmPublic a[href="./admin/?view=trial"]').first().click();await p.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步',null,{timeout:45000});await p.locator('#pageTitle').waitFor({state:'visible'});await snap(p,'02-trial-schedule');});
 await check('註冊入口',async()=>{await p.goto(base+'admin/?view=register');await p.locator('#registerTab').waitFor({state:'visible'});assert.equal(await p.locator('#registerTab').getAttribute('aria-pressed'),'true');await snap(p,'03-register');});
 await p.close();
 for(const [id,company] of [['owner',ORG_QA_COMPANY],['manager',ORG_QA_COMPANY],['staffA',ORG_QA_COMPANY],['external',ORG_QA_COMPANY_B]]){
  await check('固定角色登入 '+id,async()=>{const u=ORG_QA_USERS.find(x=>x.id===id);const ctx=await browser.newContext({viewport:id==='staffA'?{width:390,height:844}:{width:1440,height:900}});const p=await ctx.newPage();try{await p.goto(base+'admin/?view=login');const form=p.locator('#overlay form[data-form="auth"]');await form.locator('[name="email"]').fill(u.email);await form.locator('[name="password"]').fill(u.password);await form.locator('#authSubmit').click();await p.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步'&&document.querySelector('#modePill')?.classList.contains('real-pill'),null,{timeout:45000});const names=await p.locator('#tenantPicker option').allTextContents();assert.ok(names.includes(company),'Expected isolated QA company');assert.ok(!names.includes(company===ORG_QA_COMPANY?ORG_QA_COMPANY_B:ORG_QA_COMPANY),'Cross-tenant data exposed');if(id==='staffA'||id==='external'){const role=await p.locator('#wfIdentity').textContent();if(role.includes('一般員工')){assert.equal(await p.locator('#pageTitle').textContent(),'員工請使用工作入口');assert.equal(await p.locator('#nav button:visible').count(),0);}}await snap(p,'04-'+id);await p.locator('#authBtn').click();}finally{await ctx.close();}});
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
    await snap(page,'07-direct-'+id+'-'+tab);
   }finally{await ctx.close();}
  });
 }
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
