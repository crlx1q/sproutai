#!/usr/bin/env python3
"""Diff native C-ABI replies against the WASM imported by the real server.
No production data, network requests, databases or Node dependencies are needed.
"""
from ctypes import CDLL, c_void_p, c_uint32, memmove, string_at
from itertools import product
import json
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
file = {'darwin': 'libsprout_core.dylib', 'win32': 'sprout_core.dll'}.get(sys.platform, 'libsprout_core.so')
lib = CDLL(str(os.environ.get('SPROUT_CORE_LIB', root / 'rust-core' / 'target' / 'debug' / file)))
lib.sprout_alloc.argtypes = [c_uint32]
lib.sprout_alloc.restype = c_void_p
lib.sprout_run.argtypes = [c_void_p, c_uint32]
lib.sprout_run.restype = c_void_p
lib.sprout_free.argtypes = [c_void_p, c_uint32]
lib.sprout_free.restype = None

def native(command):
    buf = json.dumps(command, ensure_ascii=False).encode()
    ptr = lib.sprout_alloc(len(buf))
    if not ptr:
        raise RuntimeError("allocation")
    try:
        memmove(ptr, buf, len(buf))
        out = lib.sprout_run(ptr, len(buf))
        if not out:
            raise RuntimeError("response")
        n = int.from_bytes(string_at(out, 4), "little")
        try:
            return json.loads(string_at(out + 4, n))
        finally:
            lib.sprout_free(out, n + 4)
    finally:
        lib.sprout_free(ptr, len(buf))

def samples():
    t = 1797480000000
    day = 86400000
    yield 'info', {}
    for score in [-1, 0, 29, 30, 49, 50, 69, 70, 84, 85, 100, 101, 54.5, 'null', None]:
        for severity in ['none', 'mild', 'moderate', 'severe', 'critical', None]:
            result = dict(isPlant=True, isHealthy=(severity == 'none'), severity=severity, healthScore=score,
                          diagnosis=dict(confidence=1.2, title='Жапырақ 🍃'), treatmentPlan=['  Полить ', 7, None])
            yield 'analysis', result
            yield 'snapshot', dict(result=result, previous=75)
            yield 'diagnosis', result
            yield 'apply', dict(result=result, manual=['temperature'], previous=75, now=t)
    for value in [None, -1, 0, 1, 7, 10, 30, 31, 365, 366, 100000, 100001, '7', '0.5', 'test']:
        row = dict(wateringIntervalDays=value, fertilizerIntervalDays=value, waterAmountMl=value)
        yield 'care', row
        yield 'validateCare', row
        yield 'changedFields', dict(current=row, updates=dict(wateringIntervalDays=7))
        yield 'due', dict(base=t-day, now=t, days=value, snooze=t+10)
        yield 'snooze', dict(days=value, now=t, previous=t+8*day)
        yield 'page', value
        yield 'like', dict(count=value, liked=True)
        yield 'cleanText', value
    for stale, rotated, retried in product([True, False], repeat=3):
        for url in ['/api/auth/login', '/api/auth/refresh?x=1', '/api/plants', '/api/auth/login-more']:
            yield 'session', dict(path=url, stale=stale, rotated=rotated, retried=retried, status=401)
    for ready, permitted, registered, enabled in product([True, False], repeat=4):
        yield 'remoteDecision', dict(ready=ready, permitted=permitted, registered=registered, enabled=enabled)
        for due in [t-1, t, t+1]:
            yield 'localDecision', dict(due=due, now=t, pending=ready, same=permitted, sameTitle=registered)
            yield 'deliver', dict(due=due, now=t, disabled=enabled, sent=t-1 if permitted else None)
    for until in [None, t-1, t, t+1, 'bad']:
        for plan in ['free', 'pro']:
            yield 'quota', dict(plan=plan, now=t, until=until, used=7, limit=5)
            yield 'pro', dict(plan=plan, now=t, until=until)
    yield 'tasks', list(range(64))
    yield 'profile', dict(email=' QA@EXAMPLE.TEST ', name=' Әлия ', register=True)
    yield 'profile', dict(email=' qa@@example.test ', name=' @ ', register=True)
    yield 'weeks', dict(start=t-day*35, now=t, entries=[[t - (i%36)*day, i%4 == 1] for i in range(1001)])
    yield 'reminders', [dict(id='Гүл' + str(i), due=[t+i, t-i, t], enabled={'checkup':False}) for i in range(80)]
    for key in ['Гүл 🌱', '📔:checkup', '42:watering', '井', 'Жапырақ:fertilizing']:
        yield 'reminderId', key

commands = [dict(op=op, data=data) for op, data in samples()]
script = """
import {core} from './server/src/services/core.js';
import fs from 'node:fs';
const commands = JSON.parse(fs.readFileSync(0, 'utf8'));
const replies = commands.map(({op, data}) => {
  try {return {ok:core(op, data)}} catch (e) {return {error:e.message}}
});
process.stdout.write(JSON.stringify(replies));
"""
wasm = json.loads(subprocess.check_output(['node', '--input-type=module', '-e', script],
                                          cwd=root, input=json.dumps(commands).encode()))
def equivalent(left, right):
    # JSON has one numeric type; never let Python equate true with 1 or false with 0.
    if type(left) in (int, float) and type(right) in (int, float):
        return left == right
    if type(left) is not type(right):
        return False
    if isinstance(left, dict):
        return left.keys() == right.keys() and all(equivalent(left[k], right[k]) for k in left)
    if isinstance(left, list):
        return len(left) == len(right) and all(equivalent(l, r) for l, r in zip(left, right))
    return left == right

for i, (command, expected) in enumerate(zip(commands, wasm, strict=True)):
    actual = native(command)
    if not equivalent(actual, expected):
        raise SystemExit("FAIL case %s / %s:\n%s\n%s" % (i, command['op'], actual, expected))
print(f"PASS {len(commands)} pairs / {len(set(cmd['op'] for cmd in commands))} operations, native C ABI == server WebAssembly")
