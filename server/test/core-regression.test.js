import { test } from 'node:test';
import assert from 'node:assert/strict';
import { core, coreInfo } from '../src/services/core.js';
import { changedCareFields, applyPlantAnalysis } from '../src/utils/plantCare.js';
import { quotaView } from '../src/services/scanQuota.js';

test('core ABI, corrupt request and memory growth do not poison later calls', () => {
  assert.equal(coreInfo.abi, 1);
  assert.throws(() => core('missing', null));
  const large = '🍀ж'.repeat(50000);
  assert.equal(core('cleanText', ' ' + large + ' '), large);
  for (let i = 0; i < 300; ++i) assert.equal(core('page', undefined), 1);
});

test('preserve the last measurement if AI did not provide new temperature or light', () => {
  const plant = {care: {light: 'Юг', temperature: '28°C'}};
  applyPlantAnalysis(plant, core('analysis', {isPlant:true,healthScore:85,careAdvice:{}}));
  assert.equal(plant.care.light,'Юг');
  assert.equal(plant.care.temperature,'28°C');
  assert.deepEqual(changedCareFields(plant.care, {light:'Юг',temperature:'26°C'}),['temperature']);
});

test('do not interpret corrupt expiry or a negative counter as unlimited access', () => {
  const view = quotaView({plan:'pro',proUntil:'broken',scansUsed:-8},5);
  assert.deepEqual(view,{plan:'free',used:0,limit:5,remaining:5});
});

test('public profile validation and reminder preflight reject invalid fields', () => {
  assert.throws(() => core('profile',{name:'Имя',email:'@',register:true}));
  assert.throws(() => core('snooze',{now:100,days:31}));
  assert.equal(core('deliver',{now:1000,due:900,sent:900}),false);
  assert.equal(core('deliver',{now:1000,due:900,sent:899}),true);
  assert.equal(core('deliver',{now:1000,due:900,disabled:true}),false);
});
