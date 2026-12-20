/**
 * Shared WebAssembly memory that fits a phone.
 *
 * A threaded WebAssembly build declares the most its memory may ever grow to,
 * and Safari sets that whole maximum aside when the memory is made, out of
 * the 16 GB of address space a page on an iPhone or iPad has for all its
 * buffers. Hivemind 3's engine declares 2 GB and every copy of ONNX Runtime
 * 4 GB, so an iPhone given the engine and four network copies was asked for
 * 18 GB and answered "Out of memory", and with fewer copies whatever an
 * earlier load of the page still held decided it.
 *
 * So each worker that hosts one of them makes its shared memory through
 * `sharedMemory`: no larger a maximum than the worker says it needs, and
 * where the browser refuses even that, less, down to no room to grow. A
 * memory with a smaller maximum is a valid import for the module; it only
 * stops growing sooner. Measured in Chrome: a network copy's memory stays at
 * 19 MB, and the engine's at the 256 MB it starts with through a one-minute
 * search of a middlegame.
 */

/** Bytes in a WebAssembly page. */
export const PAGE_BYTES = 65536;
/** Room to grow below this many pages (16 MB) is not worth another try: the memory is made at its initial size. */
const LEAST_ROOM = 256;

type Create = (descriptor: WebAssembly.MemoryDescriptor) => WebAssembly.Memory;

/**
 * A shared memory of `initial` pages that may grow to `maximum`, or to as
 * much of that as the browser will set aside: each refusal (a RangeError)
 * halves the room to grow. Throws what the browser threw when `initial`
 * itself is refused.
 */
export function sharedMemory(initial: number, maximum: number, create: Create): WebAssembly.Memory {
  let top = Math.max(initial, maximum);
  for (;;) {
    try {
      return create({ initial, maximum: top, shared: true });
    } catch (error) {
      if (top <= initial || !(error instanceof RangeError)) throw error;
      const room = Math.floor((top - initial) / 2);
      top = room < LEAST_ROOM ? initial : initial + room;
    }
  }
}

/**
 * From now on, in this worker, a shared memory is made by `sharedMemory`
 * with its maximum held to `cap` pages (never below what it starts with).
 * Call it before the WebAssembly runtime the worker hosts starts: neither
 * ONNX Runtime nor Emscripten's pthread build takes a maximum as an option.
 */
export function limitSharedMemory(cap = Infinity): void {
  const Native = WebAssembly.Memory;
  const create: Create = (descriptor) => new Native(descriptor);
  const Limited = function (descriptor: WebAssembly.MemoryDescriptor): WebAssembly.Memory {
    if (!descriptor.shared || descriptor.maximum === undefined) return create(descriptor);
    return sharedMemory(descriptor.initial, Math.min(descriptor.maximum, cap), create);
  };
  Limited.prototype = Native.prototype;
  (WebAssembly as { Memory: unknown }).Memory = Limited;
}

/** What the page says when the browser has no memory left for the engine. */
export const OUT_OF_MEMORY = 'This device has no memory left for Hivemind 3. Close other tabs, then try again.';

/** Whether a failure's text is the browser running out of memory: Safari's "Out of memory", Chrome's "could not allocate memory", Emscripten's abort. */
export function isOutOfMemory(text: string): boolean {
  return /out of memory|could not allocate memory|allocation failed|Aborted\(OOM\)|Cannot enlarge memory/i.test(text);
}
