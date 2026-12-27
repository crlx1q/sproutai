// Optional backwards-compatibility check. Extract the original HTTP routes at
// the pinned commit into an isolated temporary directory. No fetch or checkout.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const referenceCommit = '475010aa657be31f9489e1927d9a069b76c23078';

export async function referenceSource(t) {
  const project = fileURLToPath(new URL('../../', import.meta.url));
  const git = (...args) => execFileSync('git', ['--no-replace-objects', ...args],
    { cwd: process.env.SPROUT_GIT_REFERENCE || project, encoding: 'utf8' });
  const paths = git('ls-tree', '-r', '--name-only', referenceCommit, '--', 'server/src/')
    .trim().split('\n').filter(x => x.endsWith('.js'));
  assert.ok(paths.includes('server/src/index.js'));
  const tmp = join(project, 'server', 'local-fixtures');
  await mkdir(tmp, {recursive: true});
  const dir = await mkdtemp(join(tmp, 'reference-'));
  t.after(() => rm(dir, {recursive: true, force: true}));
  for (const path of paths) {
    assert.match(path, /^server\/src\/[\w/-]+\.js$/);
    const destination = join(dir, path.slice('server/'.length));
    await mkdir(dirname(destination), {recursive:true});
    let source = git('show', referenceCommit + ':' + path);
    if (path === 'server/src/index.js') {
      // The fixture owns listen(), startup and shutdown, bound only on loopback.
      assert.ok(source.includes('\nconnectDb()\n'));
      source = source.split('\nconnectDb()\n')[0] + '\nexport {app};\n';
    }
    if (path === 'server/src/services/gemini.js') {
      // Replace only the provider's constructor. Keep original parsing, image,
      // persistence and quota logic, without sending anything to a cloud AI.
      const provider = "import { GoogleGenAI, Type } from '@google/genai';";
      assert.ok(source.includes(provider));
      source = source.replace(provider, [
        "import { Type } from '@google/genai';",
        "export const modelGateway = {generate() {throw Error('provider not configured')}};",
        "class GoogleGenAI { models = {generateContent: data => modelGateway.generate(data)} }",
      ].join('\n'));
    }
    await writeFile(destination, source);
  }
  process.env.GEMINI_API_KEY = 'local-stub';
  return pathToFileURL(join(dir, 'src') + '/');
}
