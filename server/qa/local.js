// Start the real server entry point with a private, loopback-only MongoDB.
// Keeps test records across restarts; never imports credentials from .env.
import { randomBytes } from 'node:crypto';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { createServer } from 'node:net';
import { fileURLToPath } from 'node:url';
import { resolve, join } from 'node:path';
import { createInterface } from 'node:readline';

const dir = fileURLToPath(new URL('../', import.meta.url));
const data = resolve(process.env.SPROUT_QA_DIR || join(dir, 'local-fixtures'));
const mongoDir = join(data, 'mongo');
const port = Number(process.env.SPROUT_QA_PORT || 3131);
const host = '127.0.0.1';
const env = Object.fromEntries(['PATH', 'HOME', 'USERPROFILE', 'SystemRoot',
  'TMPDIR', 'TMP', 'TEMP', 'LANG', 'LC_ALL'].filter(k => process.env[k]).map(k => [k, process.env[k]]));
if (!Number.isSafeInteger(port) || port < 1024 || port > 65535) {
  throw new Error('SPROUT_QA_PORT: нужен номер порта от 1024 до 65535');
}

async function reservePort(n = 0) {
  const probe = createServer().listen(n, host);
  await once(probe, 'listening');
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  return port;
}
async function localKeys() {
  const file = join(data, 'keys.json');
  const keys = [randomBytes(32).toString('hex'), randomBytes(32).toString('hex')];
  try {
    await writeFile(file, JSON.stringify(keys), { mode: 0o600, flag: 'wx' });
  } catch (err) {
    if (err.code !== 'EEXIST') throw err;
  }
  const pair = JSON.parse(await readFile(file, 'utf8'));
  if (!Array.isArray(pair) || pair.length !== 2 || pair[0] === pair[1] ||
      !pair.every(k => typeof k === 'string' && /^[a-f0-9]{64}$/.test(k))) {
    throw new Error('Невозможно прочитать локальные ключи. Данные сохранены.');
  }
  return pair;
}

let db, app, exiting = false;
async function stop(proc) {
  if (!proc?.pid || proc.exitCode !== null || proc.signalCode !== null) return;
  const closed = once(proc, 'close').catch(() => {});
  proc.kill('SIGTERM');
  const limit = setTimeout(() => proc.kill('SIGKILL'), 15000);
  try { await closed; } finally { clearTimeout(limit); }
}
async function shutdown(code) {
  if (exiting) return;
  exiting = true;
  process.exitCode = code;
  await stop(app);
  await stop(db);
}
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => shutdown(0));

try {
  await reservePort(port);
  await mkdir(mongoDir, { recursive: true, mode: 0o700 });
  const [jwt, refresh] = await localKeys();
  const dbPort = await reservePort();
  if (exiting) throw new Error('Остановлено');
  db = spawn(process.env.MONGOD_BIN || 'mongod', [
    '--dbpath', mongoDir, '--bind_ip', host, '--port', String(dbPort),
    '--wiredTigerCacheSizeGB', '0.25',
    ...(process.platform === 'win32' ? [] : ['--nounixsocket']),
  ], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  db.stderr.on('data', message => process.stderr.write(message));
  await new Promise((accept, reject) => {
    const timeout = setTimeout(() => reject(new Error('Таймаут запуска MongoDB')), 30000);
    const fail = err => { clearTimeout(timeout); reject(err); };
    db.once('error', err => fail(err.code === 'ENOENT'
      ? new Error('Нужен MongoDB: установи mongod или задай MONGOD_BIN') : err));
    db.once('close', code => {
      fail(new Error('MongoDB остановлен: ' + code));
      if (app && !exiting) shutdown(1);
    });
    createInterface({ input: db.stdout }).on('line', line => {
      // Only our own mongod process can signal it bound the port.
      if (line.includes('Waiting for connections')) {
        clearTimeout(timeout); accept();
      }
    });
  });
  if (exiting) throw new Error('Остановлено');
  app = spawn(process.execPath, [join(dir, 'src', 'index.js')], {
    cwd: dir, stdio: 'inherit', env: {
      ...env, HOST: host, PORT: String(port),
      MONGODB_URI: `mongodb://${host}:${dbPort}/sprout_local?serverSelectionTimeoutMS=5000`,
      JWT_SECRET: jwt, JWT_REFRESH_SECRET: refresh,
      DOTENV_CONFIG_PATH: join(data, 'no-dotenv'), FIREBASE_SERVICE_ACCOUNT: join(data, 'no-firebase'),
      SPROUT_UPLOADS_DIR: join(data, 'images'),
    }
  });
  app.once('error', () => shutdown(1));
  app.once('close', code => shutdown(code ?? 1));
  console.log(`[local] http://${host}:${port}/api/health · Ctrl+C для остановки`);
} catch (error) {
  if (!exiting) console.error('[local]', error.message);
  await shutdown(1);
}
