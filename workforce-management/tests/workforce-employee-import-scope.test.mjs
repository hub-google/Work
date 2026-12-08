import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';

const source=readFileSync(new URL('../app.js',import.meta.url),'utf8');
function between(start,end){
 const first=source.indexOf(start),last=source.indexOf(end,first+start.length);
 assert.ok(first>=0&&last>first);
 return source.slice(first,last);
}
const good='employee_code,name,branch\nTEST01,Synthetic Person,Main Branch';
const roleMap={role:'owner'};
function fixture({csv=good,invalidBytes=false,size,confirmHook,branches,receipt={created:1,skipped_existing:0}}={}){
 let resolve,announce;
 const gate=new Promise(r=>{resolve=r;}),started=new Promise(r=>{announce=r;});
 const bytes=invalidBytes?new Uint8Array([0xff,0xff]):new TextEncoder().encode(csv);
 const input={files:[{size:size??bytes.length,arrayBuffer(){announce();return gate;}}]};
 let activeInput=input;
 const app={mode:'real',token:'fixture',tenantId:'A',user:{id:'fixture-user'},
  data:{tenant:{name:'Fixture Company A'},branches:branches||[{id:'branch-A',name:'Main Branch',tenant_id:'A'}]}};
 const confirms=[],writes=[],toasts=[],nodes={wfCsvConfirm:{disabled:true},wfCsvPreviewResult:{innerHTML:'',textContent:''}};
 const roleState={...roleMap};
 const escape=s=>String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
 const env=vm.createContext({
  app,TextDecoder,wfAuthGeneration:0,wfWorkspaceGeneration:0,role:()=>roleState.role,
  $:id=>id==='csvFile'?activeInput:nodes[id],
  confirm:message=>{confirms.push(message);confirmHook?.(input,roleState);return true;},
  banner:message=>toasts.push(message),esc:escape,
  table:(_heads,rows)=>rows.join(''),tr:cells=>cells.join('|'),
  action:async(name,{rows})=>{writes.push([name,app.tenantId,rows[0].branch_id]);return receipt;}
 });
 const workspace=source.indexOf('function wfWorkspaceScope(){');
 assert.ok(workspace>=0);
 vm.runInContext(source.slice(workspace,source.indexOf('\n}',workspace)+2)+
  between('function wfUserError(','function status(')+
  between('function wfCsvCellText(','const wfDetailPunchHeaders')+
  between('const WF_EMPLOYMENT_TYPES=','function downloadCsv(')+
  between('function wfCsvImportAllowed(','app.autoSuggestions=null;\nfunction wfAutoWeekWindows('),env);
 return {env,app,confirms,writes,toasts,input,started,nodes,roleState,finish:()=>resolve(bytes),close:()=>{activeInput=null;},
  newInput:()=>{activeInput={files:[{...input.files[0]}]};},
  switchTo:id=>{
   env.wfWorkspaceGeneration++;
   app.tenantId=id;app.data={tenant:{name:'Fixture Company '+id},branches:[{id:'branch-'+id,name:'Main Branch',tenant_id:id}]};
   activeInput=null;
  }
 };
}

test('a file started in A cannot be validated or submitted under a same-named branch in B',async()=>{
 const f=fixture(),pending=f.env.previewCsvImport();
 await f.started;f.switchTo('B');f.finish();
 await assert.rejects(pending,/已變更/);
 await assert.rejects(f.env.runCsvImport(),/先檢查/);
 assert.deepEqual(f.confirms,[]);
 assert.deepEqual(f.writes,[]);
});

test('closing or replacing the import dialog while its file is being read cancels validation',async()=>{
 const f=fixture(),pending=f.env.previewCsvImport();
 await f.started;f.close();f.newInput();f.finish();
 await assert.rejects(pending,/已取消/);
 assert.deepEqual(f.confirms,[]);
 assert.deepEqual(f.writes,[]);
});

test('changing the selected file before read completes cancels the previous one',async()=>{
 const f=fixture(),pending=f.env.previewCsvImport();
 await f.started;f.input.files=[{size:12,arrayBuffer:async()=>new Uint8Array()}];f.finish();
 await assert.rejects(pending,/已取消/);
 assert.deepEqual(f.confirms,[]);
 assert.deepEqual(f.writes,[]);
});

test('dry-run is local and exact checked file can be sent once with correct confirmation and receipt',async()=>{
 const f=fixture(),pending=f.env.previewCsvImport();
 await f.started;f.finish();
 const p=await pending;assert.equal(p.total,1);assert.equal(p.issues.length,0);
 assert.equal(f.nodes.wfCsvConfirm.disabled,false);
 assert.deepEqual(f.confirms,[]);assert.deepEqual(f.writes,[]);
 await f.env.runCsvImport();
 assert.equal(f.confirms.length,1);
 assert.match(f.confirms[0],/Fixture Company A/);
 assert.deepEqual(f.writes,[['employee_import','A','branch-A']]);
 assert.match(f.toasts[0],/已新增 1 人/);
 await assert.rejects(f.env.runCsvImport(),/先檢查/);
 assert.equal(f.writes.length,1);
});

test('BOM, CRLF, empty lines and quoted multiline produce every bad physical row and one in-file duplicate',async()=>{
 const combined='\uFEFFemployee_code,name,branch\r\n\r\nOK01,"Synthetic <tag>\r\n=literal",Main Branch\r\nBAD,Demo,Unknown Branch\r\n,Missing Code,Main Branch\r\nOK01,Duplicate,Main Branch';
 const f=fixture({csv:combined}),pending=f.env.previewCsvImport();
 await f.started;f.finish();const p=await pending;
 assert.equal(p.total,4);assert.equal(p.rows.length,2);assert.equal(p.duplicates,1);
 assert.equal(p.review[0].line,3);assert.equal(p.review[1].line,7);
 assert.equal(p.issues[0].line,5);assert.match(p.issues[0].reasons[0],/分店不存在/);
 assert.equal(p.issues[1].line,6);assert.match(p.issues[1].reasons[0],/缺少員工編號/);
 assert.match(f.nodes.wfCsvPreviewResult.innerHTML,/&lt;tag&gt;/);
 assert.doesNotMatch(f.nodes.wfCsvPreviewResult.innerHTML,/<tag>/);
 assert.equal(f.nodes.wfCsvConfirm.disabled,true);
 await assert.rejects(f.env.runCsvImport(),/修正檔案錯誤/);
 assert.deepEqual(f.writes,[]);assert.deepEqual(f.confirms,[]);
});

test('invalid UTF-8, record caps, and interrupted quoted records cannot reach import',async()=>{
 const bad=fixture({invalidBytes:true}),pending=bad.env.previewCsvImport();
 await bad.started;bad.finish();
 await assert.rejects(pending,/UTF-8/);
 assert.deepEqual(bad.writes,[]);
 const large=fixture({size:500001});
 await assert.rejects(large.env.previewCsvImport(),/500 KB/);
 const f=fixture();
 f.app.mode='demo';
 assert.throws(()=>f.env.csvRows('employee_code,name,branch\n'+Array.from({length:21},(_,i)=>'CODE'+i+',Fake,Main Branch').join('\n')),/20 筆/);
 assert.throws(()=>f.env.csvRows('employee_code,name,branch\r\n\r\nCODE,"unclosed\r\nmultiline'),/第 3 列起/);
});

test('no Owner role, stale file, or changed permission during confirmation can write',async()=>{
 const forbidden=fixture();forbidden.roleState.role='hr';
 await assert.rejects(forbidden.env.previewCsvImport(),/擁有者/);
 assert.deepEqual(forbidden.writes,[]);
 for(const confirmHook of [(input)=>{input.files=[{}];},(_input,role)=>{role.role='manager';}]){
  const f=fixture({confirmHook}),pending=f.env.previewCsvImport();
  await f.started;f.finish();await pending;
  await assert.rejects(f.env.runCsvImport(),/已取消|已變更/);
  assert.deepEqual(f.writes,[]);
 }
});

test('malformed receipt does not report success, despite an attempted guarded mutation in the mocked transport',async()=>{
 const f=fixture({receipt:{created:0,skipped_existing:0}}),pending=f.env.previewCsvImport();
 await f.started;f.finish();await pending;
 await assert.rejects(f.env.runCsvImport(),/無法確認匯入筆數/);
 assert.deepEqual(f.toasts,[]);
 assert.equal(f.writes.length,1);
});

test('spreadsheet-safe sample branch references round trip without broadening or guessing a match',()=>{
 const makeCsv=name=>['employee_code,name,branch','A121,Fixture Person,"'+name+'"'].join('\n');
 const special={id:'branch-A',name:'  +門市  ',tenant_id:'A'};
 const escaped=String.fromCharCode(39)+'  +門市';
 const f=fixture({branches:[special,{id:'branch-B',name:escaped,tenant_id:'B'}]});
 for(const name of [escaped+'  ','+門市']){
  const parsed=f.env.csvRows(makeCsv(name));
  assert.equal(parsed.rows.length,1);
  assert.equal(parsed.rows[0].branch_id,'branch-A');
  assert.equal(parsed.issues.length,0);
 }
 const literal={id:'branch-B',name:escaped,tenant_id:'A'};
 const ambiguous=fixture({branches:[special,literal]});
 const result=ambiguous.env.csvRows(makeCsv(escaped+'  '));
 assert.equal(result.rows.length,0);
 assert.match(result.issues[0].reasons[0],/分店名稱相近/);
 const explicit=ambiguous.env.csvRows(makeCsv('branch-A'));
 assert.equal(explicit.rows[0].branch_id,'branch-A');
 assert.equal(f.writes.length+ambiguous.writes.length,0);
});

test('hourly is a distinct employment type preserved by both real and local trial import',()=>{
 const f=fixture(),csv='employee_code,name,branch,employment_type\nHOURS-A,Fixture A,Main Branch,計時\nHOURS-B,Fixture B,Main Branch,hourly';
 let parsed=f.env.csvRows(csv);
 assert.equal(parsed.issues.length,0);
 assert.equal(parsed.rows.map(x=>x.employment_type).join(','),'hourly,hourly');
 assert.match(f.env.wfCsvPreviewMarkup(parsed),/員工／計時/);
 f.app.mode='demo';
 parsed=f.env.csvRows(csv);
 assert.equal(parsed.rows.length,2);
 assert.equal(parsed.issues.length,0);
 assert.equal(parsed.rows.map(x=>x.employment_type).join(','),'hourly,hourly');
});
