/**
 * An engine's first download: each file is fetched once, checked against the
 * size and SHA-256 its manifest gives, and kept in the Cache API, so a later
 * visit reads it from there. A kept file that no longer checks out is fetched
 * again. HypeBeast's net (engine.ts) and Hivemind 3's files
 * (hivemind.worker.ts) both come this way.
 */

/** One file of a download, as its manifest names it. */
export interface Chunk { file: string; bytes: number; sha256: string }

export const DOWNLOAD_FAILED = 'The engine download failed. Check your connection and try again.';

export async function sha256(buffer: ArrayBuffer): Promise<string> {
  return [...new Uint8Array(await crypto.subtle.digest('SHA-256', buffer))].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** A fetch whose network errors read as a failed download. */
export async function download(url: string): Promise<Response> {
  const response = await fetch(url).catch(() => null);
  if (!response?.ok || !response.body) throw new Error(DOWNLOAD_FAILED);
  return response;
}

/** `chunk` of `directory`, from the cache or the network; `progress` hears the bytes received so far. */
export async function fetchChunk(directory: string, chunk: Chunk, cache: Cache | null, progress: (bytes: number) => void): Promise<ArrayBuffer> {
  const url = directory + chunk.file;
  const kept = await cache?.match(url).catch(() => undefined);
  if (kept) {
    const buffer = await kept.arrayBuffer();
    if (buffer.byteLength === chunk.bytes && await sha256(buffer) === chunk.sha256) { progress(chunk.bytes); return buffer; }
    await cache?.delete(url).catch(() => undefined);
  }
  const reader = (await download(url)).body!.getReader();
  const parts: Uint8Array[] = [];
  let received = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    parts.push(value);
    received += value.byteLength;
    progress(received);
  }
  const buffer = await new Blob(parts as BlobPart[]).arrayBuffer();
  if (buffer.byteLength !== chunk.bytes || await sha256(buffer) !== chunk.sha256)
    throw new Error('The engine download was incomplete. Try again.');
  try { await cache?.put(url, new Response(buffer)); } catch { /* Private mode or quota: run from memory. */ }
  return buffer;
}
