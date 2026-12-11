import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

const src=url=>readFileSync(new URL(url,import.meta.url),'utf8');
const client=src('../app.js');
const sql=src('../supabase/migrations/20261208071808_workforce_line_sql_gateway.sql');
const website=src('../index.html');
const mini=src('../mini/index.html');
const miniCss=src('../mini/mini.css');
const setup=src('../MINI_APP_SETUP.md');
const workflow=src('../../.github/workflows/line-workforce-pages.yml');

test('Work /Work/ remains standard website, MINI has separate static entry and style',()=>{
 assert.doesNotThrow(()=>new vm.Script(client));
 assert.match(client,/const wfEmployeeMode=/);
 assert.match(client,/location\.pathname/);
 assert.doesNotMatch(client,/get\('mini'\)==='1'/);
 assert.doesNotMatch(website,/id="wfMiniBanner"/);
 assert.match(website,/<title>Work 工作怪獸/);
 assert.match(mini,/<title>工作怪獸/);
 assert.match(mini,/id="wfMiniBanner"/);
 assert.match(mini,/id="wfMiniText"/);
 assert.match(mini,/id="wfMiniOpen"/);
 assert.match(mini,/\.\/mini\.css/);
 assert.ok(miniCss.includes('Not loaded by /workforce/'));
 assert.match(workflow,/upload-pages-artifact/);
 assert.match(workflow,/deploy-pages/);
 assert.match(setup,/\/Work\/mini\//);
});
test('Cloudflare Work /mini/ is recognized as MINI and chooses Published, while GitHub Pages stays Developing',()=>{
 const start=client.indexOf('const wfMiniMode=');
 const end=client.indexOf('const wfMiniMenuTabs=',start);
 assert.ok(start>=0&&end>start);
 const select=new Function('location',client.slice(start,end)+';return {mode:wfMiniMode,env:wfMiniEnvironment};');
 for(const [url,mode,env] of [
  ['https://work.monsterport.com/',false,'published'],
  ['https://work.monsterport.com/mini/',true,'published'],
  ['https://work.monsterport.com/mini/index.html',true,'published'],
  ['https://work.monsterport.com/mini/?line_env=review',true,'review'],
  ['https://lab-google.github.io/Work/',false,'developing'],
  ['https://lab-google.github.io/Work/mini/',true,'developing'],
  ['https://lab-google.github.io/Work/mini/?line_env=published',true,'published'],
  ['https://lab-google.github.io/Work/employee/?tab=punch',true,'developing'],
  ['https://lab-google.github.io/LINE/workforce/?mini=1',false,'developing'],
  ['https://lab-google.github.io/LINE/workforce-mini/?line_env=review',false,'review'],
  ['https://lab-google.github.io/LINE/workforce-mini/?line_env=published',false,'published'],
  ['https://example.com/LINE/workforce/?mini=1',false,'developing'],
 ]){
  const location=new URL(url);
  assert.deepEqual(select(location),{mode,env},url);
 }
});

test('Optional private-device login survives a new WebView while shared-device login does not',()=>{
 const start=client.indexOf("const WF_AUTH_KEY=");
 const end=client.indexOf("// The LINE MINI App",start);
 assert.ok(start>0&&end>start);
 const script=client.slice(start,end);
 const local=new Map(),session=new Map();
 const storage=map=>({
  getItem:key=>map.has(key)?map.get(key):null,
  setItem:(key,value)=>map.set(key,String(value)),
  removeItem:key=>map.delete(key),
 });
 let now=Date.now();
 class MockDate extends Date {static now(){return now;}}
 const auth=new Function('sessionStorage','localStorage','Date',script+
  ';return {read:wfReadAuth,save:wfSaveAuth,clear:wfClearAuth};')(
    storage(session),storage(local),MockDate);
 const state={token:'old-jwt',refresh_token:'refresh-one',user:{id:'employee-uuid'}};
 auth.save(state,false);
 session.clear();
 assert.equal(auth.read(),null,'shared-device sessions must not persist');
 auth.save(state,true);
 session.clear();
 assert.deepEqual(auth.read(),state,'private-device session should recover');
 const rotated={...state,token:'new-jwt',refresh_token:'refresh-two'};
 auth.save(rotated,true);
 session.clear();
 assert.deepEqual(auth.read(),rotated,'rotated refresh token must replace stale token');
 now+=8*86400000;
 session.clear();
 assert.equal(auth.read(),null,'remember-me access must expire');
 auth.save(rotated,true);
 auth.clear();
 assert.equal(auth.read(),null,'explicit logout must erase both stores');
 assert.match(client,/name="remember" value="yes"/);
 assert.match(client,/wfClearAuth\(\);if\(previous\)/);
});

test('Password recovery goes to the correct Work origin and never enables public MINI demo',()=>{
 const start=client.indexOf('function wfAuthReturnUrl(){');
 const end=client.indexOf('function wfResendConfirmationModal(){',start);
 assert.ok(start>=0&&end>start);
 const callback=new Function('wfMiniMode','wfAdminMode','location',client.slice(start,end)+';return wfAuthReturnUrl();');
 for(const [url,mini,admin] of [
  ['https://lab-google.github.io/Work/?view=register',false,false],
  ['https://lab-google.github.io/Work/employee/?tab=punch',true,false],
  ['https://lab-google.github.io/Work/mini/',true,false],
  ['https://lab-google.github.io/Work/admin/',false,true],
  ['https://work.monsterport.com/mini/',true,false]
 ]){
  const expected=url.includes('github.io')?'https://lab-google.github.io/Work/?view=login':'https://work.monsterport.com/?view=login';
  assert.equal(callback(mini,admin,{href:url}),expected);
 }
 assert.ok(client.includes("'/auth/v1/signup?redirect_to='+encodeURIComponent(wfAuthReturnUrl())"));
 assert.ok(client.includes("'/auth/v1/resend?redirect_to='+encodeURIComponent(wfAuthReturnUrl())"));
 assert.ok(client.includes('若已註冊，請直接登入或重設密碼'));
 const messageStart=client.indexOf('function wfSignupMessage(');
 const messageEnd=client.indexOf('function showAuth(){',messageStart);
 assert.ok(messageStart>=0&&messageEnd>messageStart);
 const message=new Function(client.slice(messageStart,messageEnd)+';return wfSignupMessage;')();
 assert.match(message({identities:[]}),/^此電子郵件已註冊/);
 assert.match(message({user:{identities:[]}}),/^此電子郵件已註冊/);
 assert.match(message({identities:[{}]}),/^請查收註冊驗證信/);
 assert.match(message({}),/^如為新帳號/);
 assert.ok(client.includes('name="password" required autocomplete="current-password"'));
 assert.ok(!client.includes('name="password" minlength='));
 assert.match(client,/app\.mode=wfMiniMode\?'real':'demo';app\.tenantId=wfMiniMode\?'':DEMO_ID/);
});

test('MINI uses the same Supabase tenancy, separate LINE context, no public demo by default',()=>{
 assert.match(client,/if\(wfMiniMode&&!app\.token&&!wfEmployeeTrial\)\{app\.mode='real'/);
 assert.match(client,/const wfEmployeeTrial=wfEmployeeMode&&wfWebQuery\.get\('view'\)==='trial'/);
 assert.match(client,/app\.mode=wfMiniMode\?'real':'demo'/);
 assert.match(client,/wfMiniMode\?'':'<button class="btn" data-action="demoMode"/);
 assert.match(client,/channel_env:wfMiniMode&&!wfEmployeeMode\?wfMiniEnvironment:null/);
 assert.match(client,/const selectedId=wfMiniMode&&!wfEmployeeMode\?config\.miniEnvironments/);
 assert.match(client,/liff\.init\(\{liffId:selected\.liffId,withLoginOnExternalBrowser:false\}\)/);
});
test('Each environment uses correct LIFF ID with server-side LINE audience verification',()=>{
 for(const [env,id] of [['developing','2012649404-nz3TBQdG'],['review','2012649405-ADWLM7h9'],['published','2012649406-KzlLEZT6']]){
  assert.ok(sql.includes("'"+env+"'")&&sql.includes("'"+id+"'"));
  assert.ok(setup.includes(id));
 }
 for(const expression of [/client_id',p_channel/,/v->>'aud' is distinct from p_channel/,/auth\.uid\(\)/,/LINE_ACCOUNT_MISMATCH_UNBIND_FIRST/])assert.match(sql,expression);
 assert.doesNotMatch(client,/\/functions\/v1\/wm-line/);
 assert.match(client,/if\(!Object\.hasOwn\(wfMiniEnvironmentNames,wfMiniEnvironment\)\)throw/);
});
test('Original authorization and GPS are preserved, with no fake LINE user injection',()=>{
 assert.match(client,/if\(app\.mode!=='real'\|\|!app\.token\)throw Error\('請先登入企業帳號'\)/);
 assert.match(client,/wm_clock/);
 assert.match(client,/getCurrentPosition/);
 assert.match(sql,/NO_ACTIVE_MEMBERSHIP/);
 assert.match(sql,/not is_demo/);
 assert.doesNotMatch(client,/line_sub\s*:\s*liff\.getProfile/);
 assert.match(setup,/不免除定位授權/);
});

test('Public marketing, enterprise administration and LINE are separate surfaces',()=>{
 const admin=src('../admin/index.html');
 assert.doesNotMatch(website,/id="appContent"|import\('\.\/app\.js'\)/);
 assert.match(admin,/id="appContent"/);
 assert.match(client,/function wfSurfaceTabs/);
 assert.match(client,/wfMiniClientReady=liff\.isInClient\(\)&&liff\.isLoggedIn\(\)/);
 assert.doesNotMatch(client,/function qrUrl\(|data-qr-action/);
 assert.match(client,/wfEmployeeEntry\(\{invite:result\.token\}\)/);
 assert.match(client,/員工請使用工作入口/);
});

test('Role menus only link to a verified member and do not grant permission',()=>{
 assert.match(sql,/action='sync_menu'/);
 assert.match(sql,/l\.line_sub is distinct from sub/);
 assert.match(sql,/wm_private\.wm_line_menu\(sub,m\.role,false\)/);
 assert.match(client,/function wfSyncMiniMenu/);
 assert.match(client,/miniRequestedSection==='swap'/);
});

test('Marketing directs staff to ordinary HTTPS employee portal, without MINI or QR requirements',()=>{
 assert.ok(website.includes('href="./employee/"'));
 assert.ok(client.includes("new URL('../employee/',location.href)"));
 assert.match(client,/let wfMiniClientReady=wfEmployeeMode/);
 assert.match(src('../employee/index.html'),/員工工作入口/);
 assert.ok(client.includes("const wfOfficialAccountUrl='https://line.me/R/ti/p/%40415aaykm'"));
 assert.match(client,/function wfEmployeeEntry\(params=\{\}\)/);
});


test('Trial status and sign-in entry are not duplicated across workspaces',()=>{
 const app=src('../app.js');
 assert.ok(app.includes("identity.hidden=app.mode==='demo'||!app.token"));
 assert.ok(app.includes("identity.textContent=identity.hidden?'':"));
 for(const p of ['../admin/index.html','../employee/index.html','../mini/index.html']){
  const html=src(p);
  assert.equal((html.match(/id="modePill"/g)||[]).length,1);
  assert.equal((html.match(/id="authBtn"/g)||[]).length,1);
  assert.ok(!html.includes('id="switchReal"'));
  assert.doesNotMatch(html,/id="demoBanner"|本機試用資料|共用示範資料|id="pageEyebrow"/);
  assert.match(html,/id="pageTitle" class="wf-sr-only"/);
  assert.match(html,/id="pageActions" class="wf-page-actions"/);
 }
});


test('Trial setup is locally editable and location requires an explicit click',()=>{
 const app=src('../app.js');
 assert.ok(app.includes("['attendance_rule','branch_gps'].includes(name))return wfTrialSave"));
 assert.ok(app.includes('wfTrialApply(data)'));
 assert.ok(app.includes("locate.addEventListener('click'"));
 assert.ok(app.includes('navigator.geolocation.getCurrentPosition(pos=>'));
 assert.ok(app.includes('if(!active())return;'));
 assert.ok(app.includes('data-line="flush"'));
 assert.ok(app.includes("if(app.mode!=='demo'||app.tab!=='line')return"));
 assert.ok(app.includes("if(app.mode==='demo'){await wfTrialLineAction(b.dataset.line);return;}"));
 assert.equal((app.match(/function wfRenderLinePage\(/g)||[]).length,1);
 assert.ok(!app.includes('data-trial-line='));
 assert.ok(!app.includes('data-employee-trial-line'));
});


test('Employee trial requires explicit ordinary web entry and has a reciprocal trial link',()=>{
 const admin=src('../admin/index.html'),employee=src('../employee/index.html');
 assert.match(admin,/id="modePill"[^>]*>試用版<\/span><a[^>]*id="wfTrialSwitch" href="\.\.\/employee\/\?view=trial"/);
 assert.match(employee,/id="modePill"[^>]*>試用版<\/span><a[^>]*id="wfTrialSwitch" href="\.\.\/admin\/\?view=trial"/);
 assert.match(client,/if\(wfIsEmployeeTrial\(\)\)return wfTrialEmployee\(\)\?\.role/);assert.match(client,/function wfTrialCanReview\(/);assert.match(client,/function wfGroupSidebar\(/);
 assert.match(client,/function wfEmployeeTrialRender\(/);
});
