// Check the production entry point, including local launcher isolation and restarts.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

test('npm local · real entry point, localhost-only, persists synthetic signup after restart', { timeout: 90000 }, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'sprout-startup-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const probe = createServer().listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  const url = 'http://127.0.0.1:' + port;
  const record = { name: 'Сад', email: 'qa@example.test', password: randomUUID() };
  let token;
  for (const path of ['register', 'login']) {
    const child = spawn(process.execPath, [fileURLToPath(new URL('./local.js', import.meta.url))], {
      env: { ...process.env, SPROUT_QA_DIR: dir, SPROUT_QA_PORT: String(port),
        MONGODB_URI: 'mongodb://127.0.0.1:1/should_never_be_used', ADMIN_EMAIL: record.email,
        FIREBASE_SERVICE_ACCOUNT_JSON: 'not-a-service-account', JWT_SECRET: 'ambient-unused' },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    const closed = once(child, 'close');
    let log = '';
    child.stdout.on('data', buf => { log += buf; });
    child.stderr.on('data', buf => { log += buf; });
    try {
      let health;
      for (let n = 0; n < 140 && child.exitCode === null; n++) {
        try {
          health = await fetch(url + '/api/health', { signal: AbortSignal.timeout(1000) }).then(r => r.json());
          break;
        } catch {
          await delay(130);
        }
      }
      assert.equal(health?.engine?.name, 'sprout-core', log.slice(-700));
      assert.equal(health.push.enabled, false);
      assert.ok(!log.includes('0.0.0.0:'));
      if (path === 'login') {
        const restored = await fetch(url + '/api/auth/me', {headers: {authorization: 'Bearer ' + token}});
        assert.equal(restored.status, 200);
      }
      const response = await fetch(url + '/api/auth/' + path, {
        method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify(record),
      });
      assert.equal(response.status, path === 'register' ? 201 : 200);
      const result = await response.json();
      assert.equal(result.user.name, record.name);
      assert.notEqual(result.user.role, 'admin');
      token = result.accessToken;
      assert.ok(token);
    } finally {
      if (child.exitCode === null) child.kill('SIGTERM');
      await closed;
    }
  }
});
