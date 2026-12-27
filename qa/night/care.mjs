import {test} from 'node:test';
import assert from 'node:assert/strict';
import {parseObservedAt, recordObservedCare, handleObservedCare} from '../../server/src/services/observedCare.js';
const a = new Date('2026-12-18T03:05:23.001Z');
function memory() {
  const row = {_id:'plant', userId:'ali', lastWateredAt:null, lastFertilizedAt:null};
  let count = 0;
  return {row,get count(){return count;},exists:async q=>row._id===q._id && row.userId===q.userId, async findOneAndUpdate(q,u,o) {
    assert.equal(o.runValidators,true); assert.equal(o.new,true);
    for(const [k,v] of Object.entries(q)){
      if(v instanceof Date ? +row[k]!==+v : row[k]!==v)return null;
    }
    Object.assign(row,u.$set); count++; return {...row};
  }};
}
function req(store, observed, options={}) {
  let status=200; let out;
  const res={status(n){status=n;return this;},json(j){out=j;return this;}};
  return handleObservedCare({user:{_id:options.user??'ali'},params:{id:options.id??'plant'},body:{observedAt:observed}},res,{
    store, action:options.action??'water', validId:x=>x==='plant', sync:async()=>{}, view:async p=>p,
  }).then(()=>({status,body:out}));
}
test('canonical UTC, null, fractional, reject malformed and impossible dates',()=>{
  for(const v of [1,'','December 1',{},undefined,'2026-02-30T01:01:01.000Z','2026-12-18T03:05:23.000123Z'])assert.throws(()=>parseObservedAt(v),TypeError);
  assert.equal(parseObservedAt(null),null); assert.equal(+parseObservedAt(a.toISOString()),+a); assert.equal(+parseObservedAt('2026-12-18T03:05:23.001000Z'),+a);
});
test('response lost: same observed stamp cannot move care time again',async()=>{
  const s=memory();
  assert.equal((await req(s,null)).status,200);
  const at=+s.row.lastWateredAt;
  assert.equal((await req(s,null)).status,409);assert.equal(+s.row.lastWateredAt,at);assert.equal(s.count,1);
});
test('parallel original observations: exactly one commit',async()=>{
  const s=memory();const replies=await Promise.all(Array.from({length:12},()=>req(s,null)));
  assert.equal(replies.filter(r=>r.status===200).length,1);
  assert.equal(replies.filter(r=>r.status===409).length,11);assert.equal(s.count,1);
});
test('read latest then explicitly mark a new care event; keep actions independent',async()=>{
  const s=memory();await req(s,null);const stamp=s.row.lastWateredAt.toISOString();
  assert.equal((await req(s,stamp)).status,200);assert.ok(+s.row.lastWateredAt>Date.parse(stamp));
  assert.equal((await req(s,null,{action:'fertilize'})).status,200);assert.equal(s.count,3);
});
test('clock rollback/new write at same millisecond remains monotonic',async()=>{
  const s=memory();s.row.lastWateredAt=a;
  await recordObservedCare({store:s,plantId:'plant',userId:'ali',observed:a.toISOString(),now:new Date(0),action:'water'});
  assert.equal(+s.row.lastWateredAt,+a+1);
});
test('bad ID, malformed observation & another owner never write',async()=>{
  const s=memory();assert.equal((await req(s,null,{id:'x'})).status,400);
  assert.equal((await req(s,{})).status,400);assert.equal((await req(s,null,{user:'other'})).status,404);assert.equal(s.count,0);
});
