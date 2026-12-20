/**
 * Hivemind 3 in the browser: this worker downloads the engine, runs its
 * WebAssembly build and gives it its network.
 *
 * The module (public/bughouse-engine/hivemind.mjs, built by
 * tools/bughouse_web) is Hivemind's own UCI front end and searches on
 * threads of its own, so the page must be cross-origin isolated. It takes UCI
 * command lines and gives back what the engine prints. Each of its search
 * threads asks this worker to evaluate a batch of positions; the batch goes
 * to one of the network copies (hivemind-net.worker.ts) and the answer back
 * into the engine's memory. A copy that cannot start is left out, and the
 * engine runs on those that did.
 *
 * The first use downloads the network, ONNX Runtime's WebAssembly and the
 * engine's: each file is checked against model.json's size and SHA-256 and
 * kept in the Cache API (download.ts).
 */
import { DOWNLOAD_FAILED, download, fetchChunk, sha256, type Chunk } from './download';
import type { NetNames, NetOutputs, NetReply, NetRequest } from './hivemind-net.worker';
import { limitSharedMemory } from './wasm-memory';

// The engine keeps the 2 GB it declares where the browser sets that aside, and takes less where it does not.
limitSharedMemory();

const DIRECTORY = '/bughouse-engine/';
const CACHE = 'hivemind3-v1';
/** Positions a search thread evaluates together, as the desktop release. */
const BATCH = 8;

interface Manifest {
  model_sha256: string;
  chunks: Chunk[];
  runtime: Chunk;
  engine: Chunk;
  input: string;
  planes: number;
  outputs: Omit<NetNames, 'input'>;
}

export type HivemindRequest =
  /** `copies`: network copies to run, one to four. */
  | { type: 'start'; copies: number }
  | { type: 'uci'; line: string };
export type HivemindReply =
  | { type: 'status'; text: string; fraction?: number }
  /** The engine is up: UCI lines may be sent. */
  | { type: 'ready' }
  /** A line the engine printed; `error` for its stderr. */
  | { type: 'line'; text: string; error: boolean }
  /** The engine cannot start or has died; the worker is of no more use. */
  | { type: 'failed'; text: string };

interface EngineModule {
  ccall(name: string, returns: null, types: string[], values: unknown[]): void;
  _hm_start(planes: number, batch: number): void;
}

const reply = (message: HivemindReply) => postMessage(message);
let engine: EngineModule | null = null;

/** One network copy: its worker and the requests it has not answered. */
class Net {
  private readonly waiting = new Map<number, { resolve: (out: NetOutputs) => void; reject: (error: Error) => void }>();
  private next = 0;
  private readonly worker: Worker;
  readonly ready: Promise<void>;

  constructor(runtime: ArrayBuffer, model: ArrayBuffer, names: NetNames) {
    const worker = new Worker(new URL('./hivemind-net.worker.ts', import.meta.url), { type: 'module' });
    this.worker = worker;
    this.ready = new Promise((resolve, reject) => {
      worker.onerror = (e) => reject(new Error(e.message || 'The network could not start.'));
      worker.onmessage = (event: MessageEvent<NetReply>) => {
        const message = event.data;
        if (message.type === 'ready') resolve();
        else if (message.type === 'failed') reject(new Error(message.text));
        else {
          const request = this.waiting.get(message.id);
          this.waiting.delete(message.id);
          if (message.type === 'done') request?.resolve(message);
          else request?.reject(new Error(message.text));
        }
      };
    });
    const init: NetRequest = { type: 'init', runtime, model, names };
    worker.postMessage(init, [runtime, model]);
  }

  /** Ends a copy that did not start. */
  stop() { this.worker.terminate(); }

  run(data: Float32Array, batch: number, channels: number): Promise<NetOutputs> {
    return new Promise((resolve, reject) => {
      const id = this.next++;
      this.waiting.set(id, { resolve, reject });
      const request: NetRequest = { type: 'run', id, data, batch, channels };
      this.worker.postMessage(request, [data.buffer]);
    });
  }
}

async function start(copies: number) {
  if (typeof SharedArrayBuffer === 'undefined' || !self.crossOriginIsolated)
    throw new Error('This browser blocks the shared memory Hivemind 3 needs.');
  reply({ type: 'status', text: 'Loading Hivemind 3…' });
  const manifest = await (await download(DIRECTORY + 'model.json')).json() as Manifest;
  let cache: Cache | null = null;
  try { cache = await caches.open(CACHE); } catch { /* Optional download cache. */ }
  const files = [...manifest.chunks, manifest.runtime, manifest.engine];
  const total = files.reduce((sum, f) => sum + f.bytes, 0);
  const got = files.map(() => 0);
  const megabytes = (bytes: number) => Math.round(bytes / 1e6);
  const buffers = await Promise.all(files.map((file, i) => fetchChunk(DIRECTORY, file, cache, (bytes) => {
    got[i] = bytes;
    const sum = got.reduce((a, b) => a + b, 0);
    if (sum < total) reply({ type: 'status', text: `Downloading Hivemind 3 · ${megabytes(sum)} of ${megabytes(total)} MB, once`, fraction: sum / total });
  })));
  reply({ type: 'status', text: 'Starting Hivemind 3…' });
  const engineBytes = buffers.pop()!, runtime = buffers.pop()!;
  const model = await new Response(new Blob(buffers).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
  if (await sha256(model) !== manifest.model_sha256) {
    for (const c of manifest.chunks) await cache?.delete(DIRECTORY + c.file).catch(() => undefined);
    throw new Error('The network did not check out. Try again to download it again.');
  }

  const names: NetNames = { input: manifest.input, ...manifest.outputs };
  const started = Array.from({ length: copies }, (_, i) => (i === copies - 1 ? new Net(runtime, model, names) : new Net(runtime.slice(0), model.slice(0), names)));
  const outcomes = await Promise.allSettled(started.map((net) => net.ready));
  const nets = started.filter((net, i) => {
    if (outcomes[i].status === 'fulfilled') return true;
    net.stop();
    return false;
  });
  const refused = outcomes.find((o) => o.status === 'rejected');
  if (!nets.length) throw refused?.reason ?? new Error('The network could not start.');

  const script = new URL(DIRECTORY + 'hivemind.mjs', self.location.origin).href;
  const create = (await import(/* @vite-ignore */ script) as { default: (options: object) => Promise<EngineModule> }).default;
  const ready = new Promise<void>((resolve, reject) => {
    void create({
      wasmBinary: engineBytes,
      locateFile: (file: string) => new URL(DIRECTORY + file, self.location.origin).href,
      hmLine: (fd: number, text: string) => {
        if (text === 'info string hm_ready') resolve();
        else if (text.startsWith('info string hm_failed')) reject(new Error('Hivemind 3 could not load its network.'));
        else reply({ type: 'line', text, error: fd === 2 });
      },
      // Search thread `index` always asks the same copy, so its requests stay in order.
      hmInfer: (index: number, data: Float32Array, batch: number, channels: number) => nets[index % nets.length].run(data, batch, channels),
      hmInferFailed: (text: string) => reply({ type: 'failed', text: `The network stopped: ${text}` }),
    }).then((module) => {
      engine = module;
      module._hm_start(manifest.planes, BATCH);
    }, reject);
  });
  await ready;
  reply({ type: 'ready' });
}

self.onmessage = (event: MessageEvent<HivemindRequest>) => {
  const request = event.data;
  if (request.type === 'uci') engine?.ccall('hm_command', null, ['string'], [request.line]);
  else start(request.copies).catch((e: unknown) => reply({ type: 'failed', text: e instanceof Error ? e.message : DOWNLOAD_FAILED }));
};
