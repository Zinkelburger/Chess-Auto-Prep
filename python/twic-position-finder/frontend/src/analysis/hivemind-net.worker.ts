/**
 * One copy of Hivemind 3's network on ONNX Runtime Web's CPU (WebAssembly)
 * backend, on one thread. The engine's worker (hivemind.worker.ts) starts a
 * few of these and hands each search thread's batches to one of them: four
 * single-threaded copies evaluate about two and a half times as many
 * positions a second as one copy given four threads (docs/HIVEMIND.md, The
 * web build).
 *
 * The runtime and the network arrive as bytes the engine's worker has already
 * checked against the manifest; only ONNX Runtime's small loader script is
 * fetched here.
 */
import * as ort from 'onnxruntime-web/wasm';
import { PAGE_BYTES, limitSharedMemory } from './wasm-memory';

/** The most a copy's memory may grow to. It uses 19 MB; ONNX Runtime asks for 4 GB, which Safari sets aside in full (wasm-memory.ts). */
const MEMORY_BYTES = 256 * 1024 * 1024;
limitSharedMemory(MEMORY_BYTES / PAGE_BYTES);

export interface NetNames { input: string; value: string; policyA: string; policyB: string; wdl: string; movesLeft: string }
export type NetRequest =
  | { type: 'init'; runtime: ArrayBuffer; model: ArrayBuffer; names: NetNames }
  | { type: 'run'; id: number; data: Float32Array; batch: number; channels: number };
export interface NetOutputs { value: Float32Array; policyA: Float32Array; policyB: Float32Array; wdl: Float32Array; movesLeft: Float32Array }
export type NetReply =
  | { type: 'ready' }
  | { type: 'failed'; text: string }
  | ({ type: 'done'; id: number } & NetOutputs)
  | { type: 'error'; id: number; text: string };

let session: ort.InferenceSession | null = null;
let names: NetNames | null = null;
const reply = (message: NetReply) => postMessage(message);
const text = (error: unknown) => (error instanceof Error ? error.message : String(error));

async function init(request: Extract<NetRequest, { type: 'init' }>) {
  ort.env.wasm.numThreads = 1;
  ort.env.wasm.wasmBinary = request.runtime;
  ort.env.wasm.wasmPaths = new URL('/bughouse-engine/', self.location.origin).href;
  names = request.names;
  session = await ort.InferenceSession.create(new Uint8Array(request.model), { executionProviders: ['wasm'], graphOptimizationLevel: 'all' });
}

async function run(request: Extract<NetRequest, { type: 'run' }>): Promise<NetOutputs> {
  if (!session || !names) throw new Error('The network is not loaded.');
  const out = await session.run({ [names.input]: new ort.Tensor('float32', request.data, [request.batch, request.channels, 8, 8]) });
  const read = (name: string) => out[name].data as Float32Array;
  return { value: read(names.value), policyA: read(names.policyA), policyB: read(names.policyB), wdl: read(names.wdl), movesLeft: read(names.movesLeft) };
}

self.onmessage = (event: MessageEvent<NetRequest>) => {
  const request = event.data;
  if (request.type === 'init') init(request).then(() => reply({ type: 'ready' }), (e: unknown) => reply({ type: 'failed', text: text(e) }));
  else run(request).then((out) => reply({ type: 'done', id: request.id, ...out }), (e: unknown) => reply({ type: 'error', id: request.id, text: text(e) }));
};
