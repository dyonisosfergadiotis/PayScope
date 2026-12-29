import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { generateKeyPairSync, createHash, sign } from 'node:crypto';
import cbor from 'cbor';
import { stripTypeScriptTypes } from 'node:module';
const source=fs.readFileSync(new URL('../src/index.ts',import.meta.url),'utf8').replace("from './device-auth'", "from '"+new URL('../src/device-auth.ts',import.meta.url).href+"'").replace("import { DurableObject } from 'cloudflare:workers';",'class DurableObject { constructor(ctx,env){this.ctx=ctx;this.env=env;} }');
const js=stripTypeScriptTypes(source, { mode: 'strip' });
const {DeviceSchedule,reminderBody,default:worker}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
function fixture(){const values=new Map();const db=new DatabaseSync(":memory:");const storage={sql:{exec(query,...args){const rows=db.prepare(query).all(...args);return {toArray:()=>rows,one:()=>rows[0]};}},async get(k){return structuredClone(values.get(k));},async put(k,v){if(typeof k==='object')for(const [a,b]of Object.entries(k))values.set(a,structuredClone(b));else values.set(k,structuredClone(v));},async setAlarm(t){values.set('alarm',t)},async deleteAlarm(){values.delete('alarm')}};return {object:new DeviceSchedule({storage},{}),values};}
function plan(){const now=Date.now()/1000;return {revision:1,environment:'sandbox',token:'a'.repeat(64),startToken:'b'.repeat(64),reminderMinutes:15,reminders:true,live:'shift',shifts:[{id:'123',start:now+1800,end:now+5400,attributes:{},state:{}}]};}
test('plans reminders and activity starts at correct times',async()=>{const {object,values}=fixture(),p=plan();await object.replace(p);assert.equal(values.get('jobs').length,2);assert.equal(values.get('jobs')[0].at,p.shifts[0].start-900);});
test('replacement cancels deleted shifts',async()=>{const {object,values}=fixture(),p=plan();await object.replace(p);await object.replace({...p,revision:2,shifts:[]});assert.deepEqual(values.get('jobs'),[]);assert.equal(values.has('alarm'),false);});
test('older snapshots cannot restore deleted shifts',async()=>{const {object,values}=fixture(),p=plan();await object.replace({...p,revision:2,shifts:[]});await object.replace(p);assert.deepEqual(values.get('jobs'),[]);});
test('activity token schedules end and disabling ends it immediately',async()=>{const {object,values}=fixture(),p=plan();await object.replace(p);await object.activity('123','c'.repeat(64));assert.ok(values.get('jobs').some(j=>j.kind==='end'));await object.replace({...p,revision:2,live:'off',reminders:false});assert.equal(values.get('jobs').length,1);assert.ok(values.get('jobs')[0].at<=Date.now()/1000);});
test('delivered starts do not repeat after resync',async()=>{const {object,values}=fixture(),p=plan();values.set('sent',{'123:start':Date.now()/1000});await object.replace(p);assert.equal(values.get('jobs').filter(j=>j.kind==='start').length,0);});
test('API rejects unauthenticated requests before allocating state',async()=>{const r=await worker.fetch(new Request('https://example.test/v1/plan',{method:'PUT'}),{PAIRING_KEY:'secret'},{});assert.equal(r.status,401);});

test('enrollment challenges are single-use and bounded',()=>{const {object}=fixture();const nonce=object.challenge();object.consume(nonce);assert.throws(()=>object.consume(nonce));for(let i=0;i<8;i++)object.challenge();assert.throws(()=>object.challenge());});
test('unregistered device cannot authorize any signed request',()=>{const {object}=fixture();const nonce=object.challenge();assert.equal(object.authorize(nonce,'forged','PUT\n/v1/plan'),false);});
test('forged attestation cannot create an identity',()=>{const {object}=fixture();const nonce=object.challenge();assert.throws(()=>object.enroll('a'.repeat(43)+'=',nonce,'ZmFrZQ=='));assert.equal(object.authorize(nonce,'forged','payload'),false);});
test('old shared pairing key is no longer accepted',async()=>{const r=await worker.fetch(new Request('https://example.test/v1/plan',{method:'PUT',headers:{Authorization:'Bearer old-key','X-Device-ID':'old-device-id-123456789'}}),{PAIRING_KEY:'old-key'},{});assert.equal(r.status,401);});

function signedFixture(){
 const f=fixture();f.object.env={APNS_TEAM_ID:'TEAM',BUNDLE_ID:'app'};
 const keys=generateKeyPairSync('ec',{namedCurve:'prime256v1'});f.object.challenge();
 f.object.ctx.storage.sql.exec('INSERT INTO identity VALUES (1,?,0)',keys.publicKey.export({type:'spki',format:'pem'}));
 const evidence=(payload,count)=>{const auth=Buffer.alloc(37);createHash('sha256').update('TEAM.app').digest().copy(auth);auth.writeUInt32BE(count,33);const nonce=createHash('sha256').update(Buffer.concat([auth,createHash('sha256').update(payload).digest()])).digest();const sig=sign('sha256',nonce,keys.privateKey);return Buffer.concat([Buffer.from([0xa2,0x69]),Buffer.from('signature'),Buffer.from([0x58,sig.length]),sig,Buffer.from([0x71]),Buffer.from('authenticatorData'),Buffer.from([0x58,auth.length]),auth]).toString('base64');};
 return {...f,evidence};
}
test('valid assertion accepted once and counter cannot be reused',()=>{const {object,evidence}=signedFixture();let nonce=object.challenge();let payload='PUT\n/v1/plan\n'+nonce+'\n{}';assert.equal(object.authorize(nonce,evidence(payload,1),payload),true);assert.equal(object.authorize(nonce,evidence(payload,2),payload),false);nonce=object.challenge();payload='PUT\n/v1/plan\n'+nonce+'\n{}';assert.equal(object.authorize(nonce,evidence(payload,1),payload),false);});
test('signature is bound to route, content and device key',()=>{const a=signedFixture(),b=signedFixture();const nonce=a.object.challenge();const original='PUT\n/v1/plan\n'+nonce+'\n{}';assert.equal(a.object.authorize(nonce,a.evidence(original,1),original+'tampered'),false);const other=b.object.challenge();const payload='PUT\n/v1/plan\n'+other+'\n{}';assert.equal(b.object.authorize(other,a.evidence(payload,1),payload),false);});

test('reminder describes actual remaining time, including delayed sends',()=>{
 assert.equal(reminderBody(1000,400),'Deine Schicht beginnt in 10 Minuten.');
 assert.equal(reminderBody(1000,820),'Deine Schicht beginnt in 3 Minuten.');
 assert.equal(reminderBody(1000,940),'Deine Schicht beginnt in einer Minute.');
 assert.equal(reminderBody(1000,970),'Deine Schicht beginnt in weniger als einer Minute.');
});

test('locally active activity suppresses duplicate push start without waiting for token',async()=>{const {object,values}=fixture();await object.replace({...plan(),activeIDs:['123'],activityTokens:{}});assert.equal(values.get('jobs').some(j=>j.kind==='start'),false);});
test('editing end time replaces pending end job',async()=>{const {object,values}=fixture(),p=plan();await object.replace(p);await object.activity('123','c'.repeat(64));p.revision=2;p.shifts[0].end+=3600;await object.replace(p);assert.equal(values.get('jobs').find(j=>j.kind==='end').at,p.shifts[0].end);});
test('local deletion removes remote token and all obsolete jobs',async()=>{const {object,values}=fixture(),p=plan();await object.replace(p);await object.activity('123','c'.repeat(64));await object.replace({...p,revision:2,shifts:[],activeIDs:[],activityTokens:{}});assert.deepEqual(values.get('jobs'),[]);assert.deepEqual(values.get('activities'),{});});
test('foreground lease defers server delivery and remains bounded',async()=>{const {object,values}=fixture(),p=plan();object.initializeAuth();object.ctx.storage.sql.exec('INSERT INTO identity VALUES (1,?,0)','test');p.reminders=false;p.shifts[0].start=Date.now()/1000-1;p.foregroundUntil=Date.now()/1000+30;await object.replace(p);await object.alarm();assert.ok(values.get('alarm')>Date.now()+20000);assert.ok(values.get('alarm')<=Date.now()+32000);assert.ok(values.get('jobs').some(j=>j.kind==='start'));});

test('last-hour update waits for activity token and carries following shift',async()=>{
 const {object,values}=fixture(),p=plan();
 p.shifts[0].end=p.shifts[0].start+8*3600;
 p.shifts[0].state={nextShiftStart:900000000,nextShiftDurationSeconds:27000};
 await object.replace(p);
 assert.equal(values.get('jobs').some(j=>j.kind==='update'),false);
 await object.activity('123','c'.repeat(64));
 const update=values.get('jobs').find(j=>j.kind==='update');
 assert.equal(update.at,p.shifts[0].end-3600);
 assert.equal(update.expires,p.shifts[0].end);
 assert.deepEqual(update.shift.state,p.shifts[0].state);
 values.set('sent',{[update.id]:Date.now()/1000});
 await object.replace({...p,revision:2});
 assert.ok(values.get('jobs').some(j=>j.kind==='update'&&j.id!==update.id));
 await object.replace({...p,revision:3,live:'off'});
 assert.equal(values.get('jobs').some(j=>j.kind==='update'),false);
});

test('short shifts update at start and absent following shifts need no update',async()=>{
 const {object,values}=fixture(),p=plan();
 p.shifts[0].end=p.shifts[0].start+1800;
 p.shifts[0].state={nextShiftStart:900000000};
 await object.replace(p);await object.activity('123','c'.repeat(64));
 assert.equal(values.get('jobs').find(j=>j.kind==='update').at,p.shifts[0].start);
 p.shifts[0].state={};await object.replace({...p,revision:2});
 assert.equal(values.get('jobs').some(j=>j.kind==='update'),false);
});

test('widget token schedules a refresh at both shift boundaries',async()=>{
 const {object,values}=fixture(),p={...plan(),widgetToken:'d'.repeat(64)};
 await object.replace(p);
 const jobs=values.get('jobs').filter(j=>j.kind==='widget');
 assert.deepEqual(jobs.map(j=>j.at),[p.shifts[0].start+1,p.shifts[0].end+1]);
 await object.replace({...p,revision:2,widgetToken:undefined});
 assert.equal(values.get('jobs').some(j=>j.kind==='widget'),false);
});
test('widget refresh uses the WidgetKit push type, topic and payload',async()=>{
 const {object,values}=fixture(),p={...plan(),widgetToken:'d'.repeat(64),reminders:false,live:'off'};
 const keys=generateKeyPairSync('ec',{namedCurve:'prime256v1'});
 object.env={APNS_KEY:keys.privateKey.export({type:'pkcs8',format:'pem'}),APNS_KEY_ID:'K',APNS_TEAM_ID:'T',BUNDLE_ID:'app'};
 object.initializeAuth();object.ctx.storage.sql.exec('INSERT INTO identity VALUES (1,?,0)','test');
 p.shifts[0].start=Date.now()/1000-2;
 await object.replace(p);
 const original=globalThis.fetch;let sent;
 globalThis.fetch=async(url,init)=>{sent={url,...init};return new Response(null,{status:200});};
 try{await object.alarm();}finally{globalThis.fetch=original;}
 assert.ok(sent.url.endsWith('/3/device/'+'d'.repeat(64)));
 assert.equal(sent.headers['apns-push-type'],'widgets');
 assert.equal(sent.headers['apns-topic'],'app.push-type.widgets');
 assert.deepEqual(JSON.parse(sent.body),{aps:{'content-changed':true}});
 assert.equal(values.get('jobs').filter(j=>j.kind==='widget').length,1);
});
