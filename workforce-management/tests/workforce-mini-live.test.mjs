import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../app.js',import.meta.url),'utf8');
const url=source.match(/const API='([^']+)'/)?.[1];
const key=source.match(/const KEY='([^']+)'/)?.[1];
const headers={apikey:key,'Content-Type':'application/json'};
const expected={developing:'2012649404-nz3TBQdG',review:'2012649405-ADWLM7h9',published:'2012649406-KzlLEZT6'};
test('SQL configuration advertises three MINI channels without exposing secrets',async()=>{
 const r=await fetch(url+'/rest/v1/rpc/wm_line_config',{method:'POST',headers,body:'{}',signal:AbortSignal.timeout(15000)});
 assert.equal(r.status,200);const data=await r.json();assert.equal(data.miniConfigured,true);assert.equal(data.messagingConfigured,true);
 for(const [env,id] of Object.entries(expected)){assert.equal(data.miniEnvironments[env].configured,true);assert.equal(data.miniEnvironments[env].liffId,id);}
 assert.ok(!('token' in data)&&!('channelSecret' in data));
});
test('Anonymous binding is rejected by the SQL gateway',async()=>{
 const r=await fetch(url+'/rest/v1/rpc/wm_line_action',{method:'POST',headers,body:JSON.stringify({p_input:{action:'bind',tenant_id:'00000000-0000-0000-0000-000000000000',id_token:'fake'}}),signal:AbortSignal.timeout(15000)});
 assert.ok([401,403].includes(r.status),'Anonymous action must be forbidden');
});
