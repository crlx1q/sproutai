// Integration: actual guarded HTTP handler and a fresh real mongod.
// Requires no credentials; local transport adapter supplies synthetic identities.
// This is not the app's full authentication/FCM/AI stack.
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createServer} from 'node:http';
import {createServer as probe} from 'node:net';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createRequire} from 'node:module';
import {spawn} from 'node:child_process';
import {handleObservedCare} from '../../server/src/services/observedCare.js';
const serverRequire=createRequire(new URL('../../server/package.json',import.meta.url));
const mongoose=serverRequire(process.env.SPROUT_MONGOOSE_ENTRY ? resolve(process.env.SPROUT_MONGOOSE_ENTRY) : 'mongoose');
const temporary=await mkdtemp(join(process.env.SPROUT_TEST_TMP??tmpdir(),'sprout-night-db-'));
const port=await new Promise((ok,no)=>{const t=probe().listen(0,'127.0.0.1',()=>{const p=t.address().port;t.close(()=>ok(p));});t.on('error',no);});
const child=spawn(process.env.MONGOD_BIN??'mongod',['--dbpath',temporary,'--bind_ip','127.0.0.1','--port',String(port),'--nounixsocket','--wiredTigerCacheSizeGB','0.25','--setParameter','diagnosticDataCollectionEnabled=false'],{stdio:['ignore','pipe','pipe']});
let log='';const read=x=>{for(const line of x.toString().split('\n')){if(/error|exception|failed|denied|panic/i.test(line))log=(log+'\n'+line).slice(-6500);}};child.stdout.on('data',read);child.stderr.on('data',read);
const exit=once(child,'close');
let server;
try {
  await mongoose.connect('mongodb://127.0.0.1:'+port+'/night_sprout_unique_fixture',{serverSelectionTimeoutMS:18000});
  const s=new mongoose.Schema({userId:mongoose.Schema.Types.ObjectId,lastWateredAt:Date,lastFertilizedAt:Date,wateringSnoozedUntil:Date,fertilizingSnoozedUntil:Date,lastWaterNotifiedAt:Date,lastWaterDeliveredAt:Date,lastFertilizeNotifiedAt:Date,lastFertilizeDeliveredAt:Date});
  const store=mongoose.model('LocalSprout',s);
  const u=new mongoose.Types.ObjectId(),other=new mongoose.Types.ObjectId();
  const plant=await store.create({userId:u,lastWateredAt:null,lastFertilizedAt:null});
  let notify=0;
  server=createServer(async(req,out)=>{
    const [,api,plants,id,action]=new URL(req.url,'http://127.0.0.1').pathname.split('/');
    if(req.method!=='POST'||api!=='api'||plants!=='plants'||!['water','fertilize'].includes(action)){out.writeHead(404).end();return;}
    const user=req.headers['x-synthetic-user']==='A'?u:other;
    let body='';for await (const part of req)body+=part;
    const res={status(n){out.statusCode=n;return this;},json(value){
      if(req.headers['x-disconnect-after-commit']==='yes') {out.socket.destroy();return;}
      out.setHeader('content-type','application/json');out.end(JSON.stringify(value));
    }};
    try {await handleObservedCare({user:{_id:user},params:{id},body:JSON.parse(body)},res,{store,action,validId:mongoose.isValidObjectId,sync:async()=>{notify++;},view:async p=>p.toObject()});}
    catch(e){out.statusCode=500;out.end();console.error(e.name,e.message);}
  }).listen(0,'127.0.0.1');
  await once(server,'listening');
  const base='http://127.0.0.1:'+server.address().port+'/api/plants/'+plant.id;
  const post=(action,observedAt,headers={})=>fetch(base+'/'+action,{method:'POST',headers:{'x-synthetic-user':'A','content-type':'application/json',...headers},body:JSON.stringify({observedAt})});
  await assert.rejects(post('water',null,{'x-disconnect-after-commit':'yes'}));
  const first=(await store.findById(plant.id)).lastWateredAt;
  assert.ok(first instanceof Date);
  assert.equal((await post('water',null)).status,409);
  assert.equal(+(await store.findById(plant.id)).lastWateredAt,+first);
  const race=await Promise.all(Array.from({length:12},()=>post('water',first.toISOString())));
  const statuses=race.map(r=>r.status);
  assert.equal(statuses.filter(v=>v===200).length,1);
  assert.equal(statuses.filter(v=>v===409).length,11);
  const final=(await store.findById(plant.id)).lastWateredAt;
  assert.ok(+final>+first);
  assert.equal((await post('water',final.toISOString(),{'x-synthetic-user':'B'})).status,404);
  assert.equal((await post('fertilize',null)).status,200);
  assert.equal(+(await store.findById(plant.id)).lastWateredAt,+final);
  assert.equal((await post('fertilize','oops')).status,400);
  assert.equal(notify,3);
  console.log('OK: lost TCP response after Mongo commit, retry 409 with original timestamp, 12-way race (1 updated, 11 conflicts), independent fertilizer action, wrong owner 404, bad timestamp 400; successful writes/sync calls = 3.');
} catch(e){console.error('Night test failed:',e.message,'; mongo diagnostics:',log); process.exitCode=1;}
finally {
  if(server){server.closeAllConnections();await new Promise(ok=>server.close(ok));}
  await mongoose.disconnect();
  if(child.exitCode===null && child.signalCode===null)child.kill('SIGTERM');
  await exit.catch(()=>{});
  // Only the directory freshly created by this process.
  await rm(temporary,{recursive:true,force:true});
}
