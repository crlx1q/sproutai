// Standalone acceptance test: starts a temporary local MongoDB, no .env,
// no real tokens, no external model, no existing databases, no cloud uploads.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, rm, mkdir, writeFile } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import mongoose from 'mongoose';
import sharp from 'sharp';
import {referenceSource, referenceCommit} from './reference.js';

async function freePort() {
  const s = createServer().listen(0, '127.0.0.1');
  await once(s, 'listening');
  const { port } = s.address();
  await new Promise((resolve) => s.close(resolve));
  return port;
}

const reference = process.env.SPROUT_REFERENCE_BACKEND === '1';
test(reference ? 'Sprout AI mobile ↔ original server ' + referenceCommit : 'Sprout AI HTTP / Express / Rust / MongoDB', {timeout: 90000}, async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'sprout-isolated-'));
  const port = await freePort();
  const mongoDir = join(dir, 'mongo');
  await mkdir(mongoDir);
  // Do not reuse an existing service, database, .env or external storage.
  for (const key of Object.keys(process.env)) {
    if (/^(GOOGLE_|FIREBASE_|CLOUDINARY_|GEMINI_|ADMIN_|JWT_|DOTENV_|MONGODB_)/.test(key)) delete process.env[key];
  }
  Object.assign(process.env, {
    MONGODB_URI: `mongodb://127.0.0.1:${port}/sprout_qa_${randomUUID()}?serverSelectionTimeoutMS=5000`,
    DOTENV_CONFIG_PATH: join(dir, 'absent.env'), SPROUT_UPLOADS_DIR: join(dir, 'images'),
    JWT_SECRET: randomUUID(), JWT_REFRESH_SECRET: randomUUID(), FREE_SCANS_PER_MONTH: '5',
    ADMIN_EMAIL: 'qa-admin@example.test', ADMIN_PASSWORD: randomUUID(),
  });
  const proc = spawn(process.env.MONGOD_BIN || 'mongod', [
    '--dbpath', mongoDir, '--bind_ip', '127.0.0.1', '--port', String(port),
    '--wiredTigerCacheSizeGB', '0.25',
    '--nounixsocket', '--quiet',
  ], {stdio: ['ignore', 'pipe', 'pipe']});
  let server;
  t.after(async () => {
    if (server) {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
    await mongoose.disconnect();
    if (proc.pid && proc.exitCode === null && proc.signalCode === null) {
      const stopped = once(proc, 'exit');
      proc.kill('SIGTERM');
      await stopped;
    }
    await rm(dir, {recursive: true, force: true});
  });
  await new Promise((resolve, reject) => {
    let log = '';
    const timer = setTimeout(() => reject(new Error('Mongo start timeout ' + log.slice(-600))), 15000);
    const finish = () => { clearTimeout(timer); resolve(); };
    const output = (data) => {
      log = (log + data).slice(-4096);
      if (log.includes('Waiting for connections')) finish();
    };
    proc.stdout.on('data', output);
    proc.stderr.on('data', output);
    proc.once('error', (e) => { clearTimeout(timer); reject(e); });
    proc.once('exit', () => { clearTimeout(timer); reject(new Error('Mongo failed: ' + log.slice(-2400))); });
  });
  const src = reference ? await referenceSource(t) : new URL('../src/', import.meta.url);
  const load = module => import(new URL(module, src));
  const {app} = await load('index.js');
  const {connectDb} = await load('db.js');
  const {User} = await load('models/User.js');
  const {modelGateway} = await load('services/gemini.js');
  const {Plant} = await load('models/Plant.js');
  await connectDb();
  await User.init();
  server = app.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const url = 'http://127.0.0.1:' + server.address().port;
  const request = async (path, method='GET', data=null, token='', status=200) => {
    const upload = data instanceof FormData;
    const headers = {};
    if (data && !upload) headers['content-type']='application/json';
    if (token) headers.authorization = 'Bearer ' + token;
    const r = await fetch(url + '/api/' + path, {method, headers,
      body: data ? upload ? data : JSON.stringify(data) : undefined });
    const body = await r.json();
    assert.equal(r.status, status, method + ' ' + path + ' ' + (body.error || ''));
    return body;
  };
  const jpeg = await sharp({create: { width: 24, height: 24, channels: 3, background: '#316341' }}).jpeg().toBuffer();
  const form = (field) => {
    const f=new FormData();
    f.set(field, new Blob([jpeg],{type:'image/jpeg'}), 'scan.jpg');
    return f;
  };
  const ai = {isPlant:true,isHealthy:false,healthScore:96,severity:'moderate', diagnosis:{title:'Проверка',confidence:1.6},
    species:'Testus',growthStage:'growing',treatmentPlan:[' Проверить полив '],careAdvice:{waterAmountMl:400,wateringIntervalDays:3}};
  let result = ai;
  const model = t.mock.method(modelGateway,'generate', async (payload) => {
    assert.ok(payload.contents[0].parts.some((part) => part.inlineData?.mimeType === 'image/jpeg'));
    return {text: JSON.stringify(result)};
  });
  async function mobile() {
    await t.test('real Flutter client providers against the isolated HTTP fixture', async () => {
      result = ai;
      const file = join(dir,'synthetic.jpg');
      await writeFile(file, jpeg);
      const child = spawn('flutter', ['test', '--no-pub', '--concurrency=1', '-r', 'expanded',
        '--dart-define=SPROUT_LOCAL_NOTIFICATIONS=true', 'qa/end_to_end_test.dart'], {
        cwd: new URL('../../app/', import.meta.url),
        stdio: 'inherit',
        env: {...process.env,SPROUT_TEST_PASS:randomUUID(),SPROUT_TEST_API:url,SPROUT_TEST_IMAGE:file},
      });
      const [code]=await once(child, 'exit');
      assert.equal(code,0);
    });
  }
  if (reference) return mobile();
  let alice, bob, admin, scan, plantId, postId;
  const account={name:' Тест ',email:' QA@EXAMPLE.TEST ',password:randomUUID()};
  await t.test('real register / login / refresh / me, duplicate, bad fields, unauthenticated', async()=>{
    assert.equal((await request('health')).engine.abi,1);
    await request('plants','GET',null,'',401);
    await request('auth/register','POST',{...account,name:'  '},'',400);
    await request('auth/login','POST',{email:1,password:{}},'',401);
    await request('auth/register','POST',account,'',201);
    await request('auth/register','POST',account,'',409);
    const login=await request('auth/login','POST',account);
    assert.equal(login.user.email,'qa@example.test');
    assert.equal(login.user.name,'Тест');
    alice=(await request('auth/refresh','POST',{refreshToken:login.refreshToken})).accessToken;
    await request('auth/refresh','POST',{refreshToken:'invalid'},'',401);
    const {user}=await request('auth/me','GET',null,alice);
    assert.ok(!user.passwordHash && !user.fcmTokens);
    bob=(await request('auth/register','POST',{...account,email:'test2@example.test'},'',201)).accessToken;
    admin=(await request('auth/login','POST',{email:process.env.ADMIN_EMAIL,password:process.env.ADMIN_PASSWORD})).accessToken;
  });
  await t.test('DB outage during refresh returns 503, not an invalid session',async()=>{
    const {refreshToken}=await request('auth/login','POST',account);
    const outage=t.mock.method(User,'findById',async()=>{ throw new Error('offline'); });
    try { await request('auth/refresh','POST',{refreshToken},'',503); } finally {outage.mock.restore();}
    await request('auth/refresh','POST',{refreshToken});
  });
  await t.test('real JPEG multipart, Rust adjusts report, scan saved once',async()=>{
    scan=await request('scan','POST',form('image'),alice);
    assert.equal(scan.result.healthScore,69);
    assert.equal(scan.result.diagnosis.confidence,1);
    assert.equal(scan.quota.remaining,4);
    assert.equal((await request('scan/history','GET',null,alice)).scans.length,1);
    const saved=await request('plants','POST',{name:'Драцена',scanId:scan.scanId},alice,201);
    plantId=saved.plant._id;
    assert.equal(saved.plant.stage,'growing');
    assert.equal(saved.plant.care.waterAmountMl,400);
    await request('plants','POST',{name:'Драцена 2',scanId:scan.scanId},alice,409);
    await request('plants/'+plantId,'GET',null,bob,404);
    assert.equal(model.mock.callCount(),1);
  });
  await t.test('manual plant: authenticated care replay, ownership and independent fertilizer dates',async()=>{
    const {plant}=await request('plants','POST',{name:'Папоротник'},alice,201);
    const path='plants/'+plant._id;
    assert.equal(plant.lastWateredAt,null);
    assert.equal(plant.lastFertilizedAt??null,null);
    await request(path+'/water','POST',{observedAt:null},'',401);
    await request(path+'/water','POST',{observedAt:null},bob,404);
    await request(path+'/water','POST',{observedAt:'not a time'},alice,400);
    const first=(await request(path+'/water','POST',{observedAt:null},alice)).plant;
    assert.ok(Number.isFinite(Date.parse(first.lastWateredAt)));
    const again=await request(path+'/water','POST',{observedAt:null},alice,409);
    assert.equal(again.code,'CARE_CHANGED');
    assert.equal((await request(path,'GET',null,alice)).plant.lastWateredAt,first.lastWateredAt);
    const fed=(await request(path+'/fertilize','POST',{observedAt:null},alice)).plant;
    assert.ok(Number.isFinite(Date.parse(fed.lastFertilizedAt)));
    assert.equal(fed.lastWateredAt,first.lastWateredAt);
    await request(path,'DELETE',null,alice);
  });
  await t.test('two authenticated bulk requests observing the same due plant count it exactly once',async()=>{
    const {plant}=await request('plants','POST',{name:'Розмарин'},alice,201);
    const path='plants/'+plant._id;
    await Plant.updateOne({_id:plant._id},{$set:{lastWateredAt:new Date(Date.now()-60*86400000)}});
    // Deterministic interleaving: both HTTP requests finish the real DB read
    // before either may apply the mutation. No mocking of writes or dates.
    const original=Plant.find.bind(Plant);
    let release; const gate=new Promise(resolve=>{release=resolve;});
    let entered=0; const unlock=setTimeout(release,3000);
    const barrier=t.mock.method(Plant,'find',async (...args)=>{
      const rows=await original(...args).exec();
      if(++entered===2) release();
      await gate; return rows;
    });
    let responses;
    try {responses=await Promise.all([1,2].map(()=>request('plants/water-all','POST',{},alice)));}
    finally {barrier.mock.restore();clearTimeout(unlock);release();}
    assert.equal(entered,2);
    assert.deepEqual(responses.map(r=>r.watered).sort(),[0,1]);
    assert.equal((await request('plants/water-all','POST',{},alice)).watered,0);
    await request(path,'DELETE',null,alice);
  });
  await t.test('manual care survives second scan, saved weekly photos, refund nonplant/invalid AI',async()=>{
    const path='plants/'+plantId;
    await request(path,'PATCH',{care:{waterAmountMl:100001}},alice,400);
    await request(path,'PATCH',{care:{waterAmountMl:100000,wateringIntervalDays:12}},alice);
    result={...ai,healthScore:93, severity:'none',isHealthy:true};
    const check=await request(path+'/checkup','POST',form('photo'),alice,201);
    assert.equal(check.plant.care.waterAmountMl,100000);
    assert.equal(check.plant.care.wateringIntervalDays,12);
    assert.equal(check.plant.healthTrend,'up');
    assert.deepEqual(check.plant.lastDiagnosis.treatmentPlan,[]);
    assert.equal(check.result.comparisonBasis,'photos');
    assert.equal(check.quota.remaining,3);
    result={isPlant:false};
    await request(path+'/checkup','POST',form('photo'),alice,422);
    const nonplant=await request('scan','POST',form('image'),alice);
    assert.equal(nonplant.quota.remaining,3);
    result={isPlant:true};
    await request('scan','POST',form('image'),alice,502);
    assert.equal((await request('scan/quota','GET',null,alice)).remaining,3);
    const state=await request(path,'GET',null,alice);
    assert.equal(state.weeklyHistory[0].entries.length,2);
    assert.equal(state.plant.healthScore,93);
  });
  await t.test('snoozing twice never brings alarm forward, user can water, disable and re-enable reminders',async()=>{
    const path='plants/'+plantId;
    const postpone=async(days)=>(await request(path+'/care/snooze','POST',{type:'watering',days},alice)).plant;
    const due=(await postpone(22)).wateringDueAt;
    assert.equal((await postpone(1)).wateringDueAt,due);
    assert.equal((await request(path+'/water','POST',{},alice)).plant.wateringSnoozedUntil,null);
    await request(path+'/fertilize','POST',{},alice);
    const reminders=(await request(path+'/reminders','GET',null,alice)).reminders;
    assert.equal(reminders.length,3);
    const reminder=reminders.find((x)=>x.type==='checkup');
    const off=await request(path+'/reminders/'+reminder._id,'DELETE',null,alice);
    assert.equal(off.plant.reminderEnabled.checkup,false);
    const on=await request(path+'/reminders','POST',{type:'checkup',intervalDays:21},alice);
    assert.equal(on.reminder.intervalDays,7);
    assert.equal(on.plant.reminderEnabled.checkup,true);
    await Plant.updateOne({_id:plantId},{lastWateredAt:new Date(0)});
    assert.equal((await request('plants/tasks/today','GET',null,alice)).count,1);
    assert.equal((await request('plants/water-all','POST',{},alice)).watered,1);
    assert.equal((await request('plants/tasks/today','GET',null,alice)).count,0);
  });
  await t.test('community: permissions, blank text, simultaneous likes/comments and invalid id',async()=>{
    const path='community/posts';
    await request(path,'POST',{text:'  '},alice,400);
    await request(path,'POST',{text:'x',plantId},bob,404);
    await request(path+'/invalid/like','POST',{},alice,400);
    postId=(await request(path,'POST',{text:'  Ура  ',plantId},alice,201)).post.id;
    const post=path+'/'+postId;
    await Promise.all([alice,bob].map((id)=>request(post+'/like','POST',{},id)));
    await request(post+'/comments','POST',{text:' '},bob,400);
    await Promise.all([alice,bob,bob,alice].map((id)=>request(post+'/comments','POST',{text:'Тест'},id,201)));
    const feed=await request(path+'?page=bad','GET',null,alice);
    assert.equal(feed.page,1); assert.equal(feed.posts[0].text,'Ура');
    assert.equal(feed.posts[0].likesCount,2); assert.equal(feed.posts[0].commentsCount,4);
    const unlike=await request(post+'/like','POST',{},alice);
    assert.deepEqual(unlike,{likesCount:1,likedByMe:false});
    await request(post,'DELETE',null,bob,404); await request(post,'DELETE',null,alice);
  });
  await t.test('admin: literal search, validation, expired Pro, permission boundary',async()=>{
    await request('admin/users','GET',null,alice,403);
    const users=await request('admin/users?q=%5B&page=NaN','GET',null,admin);
    assert.equal(users.total,0); assert.equal(users.page,1);
    const uid=(await request('auth/me','GET',null,alice)).user.id;
    await request('admin/users/'+uid,'PATCH',{plan:'pro',proUntil:'broken'},admin,400);
    await request('admin/users/'+uid,'PATCH',{plan:'pro',proUntil:'2000-01-01'},admin);
    const stats=await request('admin/stats','GET',null,admin);
    assert.equal(stats.proUsers,1); // Only the local administrator is active.
    assert.equal((await request('scan/quota','GET',null,alice)).plan,'free');
  });
  await t.test('synthetic device registration and logout, delete garden and check history',async()=>{
    const device={token:'fake-not-deliverable-sprout-qa-device'};
    await request('notifications/token','POST',device,alice);
    assert.equal((await request('notifications/status','GET',null,alice)).registeredDevices,1);
    await request('notifications/token','DELETE',device,alice);
    assert.equal((await request('notifications/status','GET',null,alice)).registeredDevices,0);
    await request('plants/'+plantId,'DELETE',null,alice);
    assert.equal((await request('plants','GET',null,alice)).plants.length,0);
    assert.equal((await request('scan/history','GET',null,alice)).scans[0].plantId,null);
  });
  if (process.env.SPROUT_MOBILE_E2E === '1') await mobile();
});
