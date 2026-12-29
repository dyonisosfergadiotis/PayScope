import { DurableObject } from 'cloudflare:workers';
import { attest, assertion, type Identity } from './device-auth';

type Shift = { id: string; start: number; end: number; attributes: Record<string, unknown>; state: Record<string, unknown> };
type Plan = { foregroundUntil?: number; activeIDs?: string[]; activityTokens?: Record<string,string>; revision: number; environment: 'sandbox'|'production'; token?: string; startToken?: string; widgetToken?: string; reminderMinutes: number; reminders: boolean; live: 'off'|'shift'|'upcoming'; shifts: Shift[] };
type Job = { id: string; at: number; expires: number; kind: 'reminder'|'start'|'update'|'end'|'widget'; shift: Shift; attempts: number };
export function reminderBody(start: number, now: number): string {
 const seconds=Math.max(0,start-now);
 if(seconds<60)return 'Deine Schicht beginnt in weniger als einer Minute.';
 const minutes=Math.ceil(seconds/60);
 return minutes===1?'Deine Schicht beginnt in einer Minute.':`Deine Schicht beginnt in ${minutes} Minuten.`;
}
const encoder = new TextEncoder();
const b64 = (data: Uint8Array) => btoa(String.fromCharCode(...data)).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
async function authorization(env: Env) {
 const input=b64(encoder.encode(JSON.stringify({alg:'ES256',kid:env.APNS_KEY_ID})))+'.'+b64(encoder.encode(JSON.stringify({iss:env.APNS_TEAM_ID,iat:Math.floor(Date.now()/1000)})));
 const der=Uint8Array.from(atob(env.APNS_KEY.replace(/-----[^-]+-----|\s/g,'')),c=>c.charCodeAt(0));
 const key=await crypto.subtle.importKey('pkcs8',der,{name:'ECDSA',namedCurve:'P-256'},false,['sign']);
 const signature=await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},key,encoder.encode(input));
 return input+'.'+b64(new Uint8Array(signature));
}
export class RegistrationGate extends DurableObject<Env> {
 allow(limit: number): boolean {
  this.ctx.storage.sql.exec('CREATE TABLE IF NOT EXISTS throttle (id INTEGER PRIMARY KEY, minute INTEGER, count INTEGER)');
  const minute=Math.floor(Date.now()/60000);
  this.ctx.storage.sql.exec('INSERT INTO throttle VALUES (1, ?, 1) ON CONFLICT(id) DO UPDATE SET count=CASE WHEN minute=excluded.minute THEN count+1 ELSE 1 END, minute=excluded.minute',minute);
  return this.ctx.storage.sql.exec<{count:number}>('SELECT count FROM throttle WHERE id=1').one().count<=limit;
 }
}
export class DeviceSchedule extends DurableObject<Env> {
 private initializeAuth() {
  this.ctx.storage.sql.exec('CREATE TABLE IF NOT EXISTS identity (id INTEGER PRIMARY KEY, publicKey TEXT, counter INTEGER)');
  this.ctx.storage.sql.exec('CREATE TABLE IF NOT EXISTS challenges (nonce TEXT PRIMARY KEY, expires INTEGER)');
 }
 challenge(): string {
  this.initializeAuth();
  this.ctx.storage.sql.exec('DELETE FROM challenges WHERE expires < ?',Date.now());
  if(this.ctx.storage.sql.exec<{count:number}>('SELECT count(*) AS count FROM challenges').one().count>=8)throw new Error('Too many challenges');
  const nonce=crypto.randomUUID();
  this.ctx.storage.sql.exec('INSERT INTO challenges VALUES (?,?)',nonce,Date.now()+300000);
  return nonce;
 }
 private consume(nonce: string) {
  const result=this.ctx.storage.sql.exec('DELETE FROM challenges WHERE nonce=? AND expires>=? RETURNING nonce',nonce,Date.now()).toArray();
  if(result.length!==1)throw new Error('Expired challenge');
 }
 enroll(keyId: string, nonce: string, evidence: string) {
  this.initializeAuth(); this.consume(nonce);
  // A repeated registration after a lost response must never reset the assertion counter.
  const identity=attest(keyId,nonce,evidence,this.env.APNS_TEAM_ID,this.env.BUNDLE_ID);
  this.ctx.storage.sql.exec('INSERT INTO identity VALUES (1,?,0) ON CONFLICT(id) DO NOTHING',identity.publicKey);
 }
 authorize(nonce: string, evidence: string, payload: string): boolean {
  this.initializeAuth();
  const identity=this.ctx.storage.sql.exec<Identity & Record<string,SqlStorageValue>>('SELECT publicKey,counter FROM identity WHERE id=1').toArray()[0];
  if(!identity)return false;
  try{
   this.consume(nonce);
   const counter=assertion(identity,evidence,payload,this.env.APNS_TEAM_ID,this.env.BUNDLE_ID);
   this.ctx.storage.sql.exec('UPDATE identity SET counter=? WHERE id=1',counter);
   return true;
  }catch{return false;}
 }

 async replace(plan: Plan) {
  const previous=await this.ctx.storage.get<Plan>('plan');
  if(previous && previous.revision>plan.revision)return;
  const sent=await this.ctx.storage.get<Record<string,number>>('sent')??{};
  const now=Date.now()/1000;
  const jobs: Job[]=[];
  const oldTokens=await this.ctx.storage.get<Record<string,string>>('activities')??{};
  const tokens=plan.activeIDs ? Object.fromEntries(plan.activeIDs.map(id=>[id,plan.activityTokens?.[id]??oldTokens[id]]).filter(([,token])=>!!token)) : oldTokens;
  await this.ctx.storage.put('activities',tokens);
  for(const shift of plan.shifts){
   // Wake the Live Activity at the last-hour boundary even when the app is closed.
   // Revision scopes the update so edits to the following shift can refresh it too.
   if(plan.live!=='off' && tokens[shift.id] && shift.state.nextShiftStart != null) jobs.push({id:shift.id+':next:'+plan.revision,at:Math.max(shift.start,shift.end-3600),expires:shift.end,kind:'update',shift,attempts:0});
   if(plan.reminders && plan.token) jobs.push({id:shift.id+':reminder',at:shift.start-plan.reminderMinutes*60,expires:shift.start,kind:'reminder',shift,attempts:0});
   if(plan.live!=='off' && plan.startToken && !plan.activeIDs?.includes(shift.id) && !tokens[shift.id]) jobs.push({id:shift.id+':start',at:shift.start-(plan.live==='upcoming'?900:0),expires:Math.min(shift.end,shift.start+300),kind:'start',shift,attempts:0});
  }
  // Widgets already hold these transitions in their timeline; the push only repairs missed reloads.
  // One second late so the reloaded timeline lies past the boundary.
  if(plan.widgetToken)for(const shift of plan.shifts)for(const at of [shift.start,shift.end])jobs.push({id:shift.id+':widget:'+Math.floor(at),at:at+1,expires:at+900,kind:'widget',shift,attempts:0});
  for(const shift of plan.shifts)if(tokens[shift.id])jobs.push({id:shift.id+':end',at:plan.live==='off'?now:shift.end,expires:shift.end+3600,kind:'end',shift,attempts:0});
  // End activities whose shifts were removed from the replacement snapshot.
  for(const shift of previous?.shifts??[])if(tokens[shift.id]&&!plan.shifts.some(s=>s.id===shift.id))jobs.push({id:shift.id+':end',at:now,expires:now+3600,kind:'end',shift,attempts:0});
  await this.ctx.storage.put({plan,jobs:jobs.filter(j=>!sent[j.id]&&j.expires>now),sent:Object.fromEntries(Object.entries(sent).filter(([,t])=>t>now-86400*40))});
  await this.schedule();
 }
 async activity(id:string,token:string){
  const activities=await this.ctx.storage.get<Record<string,string>>('activities')??{};
  activities[id]=token; await this.ctx.storage.put('activities',activities);
  const plan=await this.ctx.storage.get<Plan>('plan'); if(plan)await this.replace({...plan,activeIDs:[...new Set([...(plan.activeIDs??[]),id])],activityTokens:{...plan.activityTokens,[id]:token}});
 }
 private async schedule(){
  const jobs=await this.ctx.storage.get<Job[]>('jobs')??[];
  if(jobs.length)await this.ctx.storage.setAlarm(Math.max(Date.now()+1000,Math.min(...jobs.map(j=>j.at))*1000));
  else await this.ctx.storage.deleteAlarm();
 }
 async alarm(){
  this.initializeAuth();
  if(this.ctx.storage.sql.exec('SELECT id FROM identity WHERE id=1').toArray().length===0){
   // Legacy shared-key schedules are no longer authorized after migration.
   await this.ctx.storage.deleteAll(); return;
  }
  const plan=await this.ctx.storage.get<Plan>('plan'); if(!plan)return;
  const jobs=await this.ctx.storage.get<Job[]>('jobs')??[];
  const job=jobs.sort((a,b)=>a.at-b.at)[0]; if(!job)return;
  if(job.at>Date.now()/1000){await this.schedule();return;}
  const activities=await this.ctx.storage.get<Record<string,string>>('activities')??{};
  if(job.kind!=='reminder' && (plan.foregroundUntil??0)>Date.now()/1000){
   await this.ctx.storage.setAlarm((Math.min(plan.foregroundUntil!,Date.now()/1000+30)+1)*1000);return;
  }
  const token=job.kind==='reminder'?plan.token:job.kind==='start'?plan.startToken:job.kind==='widget'?plan.widgetToken:activities[job.shift.id];
  let retry=false;
  if(token && job.expires>Date.now()/1000){
   const timestamp=Math.floor(Date.now()/1000);
   const pushType=job.kind==='reminder'?'alert':job.kind==='widget'?'widgets':'liveactivity';
   const aps=job.kind==='widget'?{'content-changed':true}:job.kind==='reminder'?{alert:{title:'Deine Schicht beginnt bald',body:reminderBody(job.shift.start,timestamp)},sound:'default'}:{timestamp,event:job.kind,'content-state':{...job.shift.state,...(job.kind==='end'?{isCompleted:true}:{})},...(job.kind==='start'?{'attributes-type':'PayScope_WidgetsAttributes',attributes:job.shift.attributes,alert:{title:'Deine Schicht',body:'PayScope begleitet deine Arbeitszeit.'},'stale-date':Math.floor(job.shift.end)}:job.kind==='end'?{'dismissal-date':timestamp}:{'stale-date':Math.floor(job.shift.end)})};
   try{
    const response=await fetch(`https://api${plan.environment==='sandbox'?'.sandbox':''}.push.apple.com/3/device/${token}`,{method:'POST',headers:{authorization:`bearer ${await authorization(this.env)}`,'apns-topic':this.env.BUNDLE_ID+(pushType==='alert'?'':'.push-type.'+pushType),'apns-push-type':pushType,'apns-priority':job.kind==='widget'?'5':'10','apns-expiration':String(Math.floor(job.expires)),'apns-collapse-id':job.id.slice(0,64)},body:JSON.stringify({aps}),signal:AbortSignal.timeout(15000)});
    retry=response.status===429||response.status>=500;
    console.log(JSON.stringify({event:'push-result',kind:job.kind,status:response.status}));
   }catch{retry=true;}
  }
  // Re-read to preserve a newer snapshot submitted while APNs was in flight.
  const current=await this.ctx.storage.get<Job[]>('jobs')??[];
  const index=current.findIndex(j=>j.id===job.id);
  if(index>=0){
   if(retry && job.attempts<5 && job.expires>Date.now()/1000+60)current[index]={...job,attempts:job.attempts+1,at:Date.now()/1000+60*2**job.attempts};
   else {current.splice(index,1);const sent=await this.ctx.storage.get<Record<string,number>>('sent')??{};sent[job.id]=Date.now()/1000;await this.ctx.storage.put('sent',sent);if(job.kind==='end'){delete activities[job.shift.id];await this.ctx.storage.put('activities',activities);}}
   await this.ctx.storage.put('jobs',current);
  }
  await this.schedule();
 }
}
export default {
 async fetch(request:Request,env:Env,ctx:ExecutionContext):Promise<Response>{
  const url=new URL(request.url);
  if(url.pathname==='/health')return Response.json({service:'payscope-push',version:2});
  const keyId=request.headers.get('X-App-Attest-Key')??'';
  if(!/^[A-Za-z0-9+/]{43}=$/.test(keyId))return new Response('Unauthorized',{status:401});
  if(!['/v2/challenge','/v2/register','/v1/plan','/v1/activity'].includes(url.pathname))return new Response('Not found',{status:404});
  const ip=request.headers.get('CF-Connecting-IP')??'unknown';
  {
   const hash=await crypto.subtle.digest('SHA-256',encoder.encode(ip));
   if(!await ctx.exports.RegistrationGate.getByName(b64(new Uint8Array(hash))).allow(url.pathname.startsWith('/v2/')?30:120))return new Response('Too many requests',{status:429});
  }
  const stub=ctx.exports.DeviceSchedule.getByName('attest:'+keyId);
  if(url.pathname==='/v2/challenge' && request.method==='POST') {
   try{return Response.json({challenge:await stub.challenge()},{headers:{'Cache-Control':'no-store'}});}catch{return new Response('Try later',{status:429});}
  }
  if(request.method!==(url.pathname==='/v2/register'?'POST':'PUT'))return new Response('Method not allowed',{status:405});
  const reader=request.body?.getReader();if(!reader)return new Response('Missing body',{status:400});
  const chunks: Uint8Array[]=[];let size=0;
  while(true){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>100000){await reader.cancel();return new Response('Too large',{status:413});}chunks.push(value);}
  const body=new Uint8Array(size);let offset=0;for(const chunk of chunks){body.set(chunk,offset);offset+=chunk.length;}
  const raw=new TextDecoder().decode(body);
  try{
   const data=JSON.parse(raw);
   if(url.pathname==='/v2/register') {
    try{if(typeof data.challenge!=='string'||typeof data.attestation!=='string')throw new Error();await stub.enroll(keyId,data.challenge,data.attestation);return Response.json({ok:true});}
    catch{return new Response('Attestation rejected',{status:401});}
   }
   const nonce=request.headers.get('X-App-Attest-Challenge')??'';
   const evidence=request.headers.get('X-App-Attest-Assertion')??'';
   const signed=request.method+'\n'+url.pathname+'\n'+nonce+'\n'+raw;
   if(!await stub.authorize(nonce,evidence,signed))return new Response('Unauthorized',{status:401});
   if(url.pathname==='/v1/plan'){
    if(!Number.isFinite(data.revision)||!['sandbox','production'].includes(data.environment)||!['off','shift','upcoming'].includes(data.live)||typeof data.reminders!=='boolean'||![5,15,30,60].includes(data.reminderMinutes)||!Array.isArray(data.shifts)||data.shifts.length>64)throw new Error();
    if(data.foregroundUntil!==undefined && (!Number.isFinite(data.foregroundUntil)||data.foregroundUntil>Date.now()/1000+60))throw new Error();
    if(data.activeIDs!==undefined && (!Array.isArray(data.activeIDs)||data.activeIDs.length>64||data.activeIDs.some((id: unknown)=>typeof id!=='string'||id.length>50)))throw new Error();
    if(data.activityTokens!==undefined && (typeof data.activityTokens!=='object'||data.activityTokens===null||Object.keys(data.activityTokens).length>64||Object.values(data.activityTokens).some(t=>typeof t!=='string'||! /^[a-f0-9]{32,512}$/.test(t))))throw new Error();
    for(const t of [data.token,data.startToken,data.widgetToken])if(t&&!/^[a-f0-9]{32,512}$/.test(t))throw new Error();
    for(const s of data.shifts)if(typeof s.id!=='string'||s.id.length>50||!Number.isFinite(s.start)||!Number.isFinite(s.end)||s.end<=s.start||s.end>Date.now()/1000+86400*40||!s.attributes||!s.state)throw new Error();
    await stub.replace(data);
   }else if(url.pathname==='/v1/activity'){
    if(typeof data.id!=='string'||data.id.length>50||! /^[a-f0-9]{32,512}$/.test(data.token))throw new Error();await stub.activity(data.id,data.token);
   }else return new Response('Not found',{status:404});
   return Response.json({ok:true});
  }catch{return new Response('Invalid request',{status:400});}
 }
} satisfies ExportedHandler<Env>;
