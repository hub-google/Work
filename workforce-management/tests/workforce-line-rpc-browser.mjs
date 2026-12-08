import assert from 'node:assert/strict';
import {mkdir,writeFile} from 'node:fs/promises';
import {chromium} from 'playwright';
import {ORG_QA_USERS,ORG_QA_COMPANY,ORG_QA_COMPANY_B} from './org-qa-accounts.mjs';
const base=process.env.WORK_TEST_BASE||'https://hub-google.github.io/Work/';
const out=new URL('../line-rpc-artifacts/',import.meta.url);
await mkdir(out,{recursive:true});
const results=[],browser=await chromium.launch({headless:true});
try{
 for(const [id,surface,viewport] of [['owner','admin',{width:1440,height:900}],['staffA','employee',{width:390,height:844}]]){
  const ctx=await browser.newContext({viewport});const page=await ctx.newPage();const edge=[],rpc=[];
  page.on('request',r=>{if(r.url().includes('/functions/v1/wm-line'))edge.push(r.url());if(r.url().includes('/rest/v1/rpc/wm_line_'))rpc.push(r.url());});
  try{
   const u=ORG_QA_USERS.find(x=>x.id===id);assert.ok(u);
   await page.goto(base+surface+'/?view=login');
   const f=page.locator('#overlay form[data-form="auth"]');await f.locator('[name="email"]').fill(u.email);await f.locator('[name="password"]').fill(u.password);await f.locator('#authSubmit').click();
   await page.waitForFunction(()=>document.querySelector('#connectionLabel')?.textContent==='資料已同步'&&document.querySelector('#modePill')?.classList.contains('real-pill'),null,{timeout:45000});
   const names=await page.locator('#tenantPicker option').allTextContents();assert.ok(names.includes(ORG_QA_COMPANY));assert.ok(!names.includes(ORG_QA_COMPANY_B));
   const resultPromise=page.waitForResponse(r=>r.url().endsWith('/rest/v1/rpc/wm_line_action')&&r.request().postDataJSON()?.p_input?.action==='status',{timeout:30000});
   if(viewport.width<760)await page.locator('#menuToggle').click();
   const lineItem=page.locator('#nav [data-tab="line"]'),lineGroup=lineItem.locator('xpath=ancestor::details[1]');if(await lineGroup.count()&&await lineGroup.getAttribute('open')===null)await lineGroup.locator('summary').click();await lineItem.click();
   const response=await resultPromise;assert.equal(response.status(),200);const state=await response.json();assert.equal(state.messagingConfigured,true);assert.equal(typeof state.linked,'boolean');
   if(id==='owner'){await page.locator('[data-line="flush"]').waitFor({state:'visible'});await page.waitForFunction(()=>document.querySelector('#appContent')?.innerText.includes('已綁定 LINE 員工'));}
   else{await page.locator('[data-line="bind"]').waitFor({state:'visible'});assert.equal(await page.locator('[data-line="bind"]').isEnabled(),true);assert.equal(await page.locator('[data-line="flush"]').count(),0);}
   await page.waitForTimeout(400);assert.deepEqual(edge,[]);assert.ok(rpc.some(u=>u.endsWith('/wm_line_action')));
   await page.screenshot({path:new URL(id+'-line-rpc.png',out).pathname,fullPage:true,animations:'disabled'});
   results.push({test:id+' real login / LINE status / role / SQL only',status:'PASS',edgeCalls:edge.length,rpcCalls:rpc.length});
  }catch(error){results.push({test:id,status:'FAIL',error:String(error.message).slice(0,300)});await page.screenshot({path:new URL(id+'-failure.png',out).pathname,fullPage:true,animations:'disabled'}).catch(()=>{});throw error;}finally{await ctx.close();}
 }
}finally{await browser.close();await writeFile(new URL('results.json',out),JSON.stringify({base,results},null,2));}
