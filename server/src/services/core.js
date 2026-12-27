// Pure Rust ABI shared with the Android binary. Only domain payloads are
// serialized: tokens, model objects, files, and network handles stay in Node.
import { readFileSync } from 'node:fs';

const module = new WebAssembly.Module(
  readFileSync(new URL('../../native/sprout_core.wasm', import.meta.url))
);
const { memory, sprout_abi, sprout_alloc, sprout_run, sprout_free } =
  new WebAssembly.Instance(module, {}).exports;
if (sprout_abi() !== 1) throw new Error('Sprout: incompatible Rust ABI');

export function core(op, data) {
  const input = Buffer.from(JSON.stringify({ op, data }));
  if (input.length > 4 * 1024 * 1024) throw new RangeError('Слишком много данных');
  const ptr = sprout_alloc(input.length);
  if (!ptr) throw new Error('Недостаточно памяти');
  try {
    new Uint8Array(memory.buffer, ptr, input.length).set(input);
    const out = sprout_run(ptr, input.length);
    if (!out) throw new Error('Не удалось выполнить операцию');
    // Memory may have grown. Never retain an old memory.buffer across Rust calls.
    const size = new DataView(memory.buffer).getUint32(out, true);
    if (size > 16 * 1024 * 1024) throw new RangeError('Неверный размер ответа');
    try {
      const reply = JSON.parse(Buffer.from(memory.buffer, out + 4, size).toString('utf8'));
      if (Object.hasOwn(reply, 'error')) throw new Error(reply.error);
      return reply.ok;
    } finally {
      sprout_free(out, size + 4);
    }
  } finally {
    sprout_free(ptr, input.length);
  }
}

export const coreInfo = Object.freeze(core('info', {}));
