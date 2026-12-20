# Hivemind 3 for the browser

This folder builds Hivemind 3, the neural-network bughouse engine
([aminwoo/hivemind](https://github.com/aminwoo/hivemind), release 3.0.3), to
run **entirely in a visitor's browser, on the CPU**. It is the engine of the
site's `/bughouse` board and, on request, its `/bughouse-games` page (see the
[frontend guide](../../python/twic-position-finder/frontend/README.md#bughouse-board)).

`prepare_assets.py` runs on every frontend build. The ONNX Runtime it copies
also serves the Expectimax tab's Maia.

## What is built

`CMakeLists.txt` compiles upstream's release, revision
`7a4dbdb8623881abf144d078cd2459b5ca898aaa`, with no patch to its search: its
own UCI front end (`interface/uci.cc`), joint search, single-board search and
Fairy-Stockfish mate probe, with threads (four search threads, as upstream's
release). Two adapters replace what a browser lacks:

* `engine_web.cc` stands in for native ONNX Runtime (`nn/engine_ort.cc`). A
  search thread's batch of eight positions goes to the page's worker
  (`Module.hmInfer`), which evaluates it on ONNX Runtime Web and writes the
  value, both policies, WDL and moves-left back into the engine's memory.
* `bridge.cc` stands in for the stdin loop. `hm_start(planes, batch)` starts
  one engine thread that runs `UCI::loop`'s body; `hm_command(line)` queues a
  UCI command; every line the engine prints arrives at `Module.hmLine`.
  `hm_position` gives both boards' FENs and legal moves after a move list,
  for `test_rules.py`.

The module needs threads, so it runs only on a cross-origin isolated page
(`public/_headers` isolates `/bughouse`, `/bughouse-games` and
`/bughouse-engine/*`).

The frontend's side is three files in `src/analysis/`: `hivemind.ts` (the
UCI conversation and the page's results), `hivemind.worker.ts` (the first
download, the module, and the network copies) and `hivemind-net.worker.ts`
(one copy of the network on ONNX Runtime Web's WebAssembly backend, one
thread). Up to four copies run, one per search thread: four
single-threaded copies evaluate about two and a half times as many positions
a second as one copy with four threads. `wasm-memory.ts` makes each worker's
shared memory, so the 2 GB this module declares (`MAXIMUM_MEMORY`) and the
4 GB ONNX Runtime declares are not set aside in full on an iPhone
([Memory](../../python/twic-position-finder/frontend/README.md#bughouse-board)). The page searches at about a third of
the native engine's speed; [the numbers](../../docs/HIVEMIND.md#the-web-build).

## The network

`prepare_assets.py` downloads `twin-s-clock.onnx` (RL iteration 10, the
network release 3.0.3 embeds) from
`huggingface.co/aminwoo/bughouse-twin-s-clock`, pinned by revision and
SHA-256. Its model card states the **MIT** licence, so the site serves its own
copy. The published file is FP16; the script widens it to FP32 with the same
edits as upstream's `engine/scripts/convert_onnx_fp32.py` (written against the
ONNX protobuf directly, so the build needs no `onnx` package) and checks the
result's SHA-256. Set `HIVEMIND_NETWORK` to a local copy of the published file
to skip the download; `build/hivemind-web/` keeps it between builds.

## First download

| File | Bytes |
|---|---:|
| `ort-wasm-simd-threaded.wasm` (ONNX Runtime Web, CPU build) | 11,210,254 |
| `model-14ca85694d60-0.bin` (the FP32 network, gzipped) | 2,293,729 |
| `hivemind.wasm` | 1,376,933 |

14.9 MB in all, once: the page checks each file against the size and SHA-256
in `model.json` and keeps it in Cache Storage (`hivemind3-v1`). A phone or
a data-saving connection is asked, with the size, before the download starts.

## Deploy on Cloudflare Pages

| Setting | Value |
| --- | --- |
| Root directory | `python/twic-position-finder/frontend` |
| Build command | `npm run build` |
| Output directory | `dist` |
| Build environment | Node 22.12+ and Python 3.11+ (standard Pages build environment) |
| Bughouse environment variables / bindings | None |

The `prebuild` step runs the puzzle, prep and analysis tests and the Astro
type check, then `prepare_assets.py` and `tools/prepare_prep_web.py`. `prepare_assets.py` checks the committed
module against `public/bughouse-engine/build.json` (a stale binary fails the
build), prepares the network, copies ONNX Runtime Web's plain build from the
pinned npm dependency, writes `model.json`, and copies the licences. The
build fails if any engine asset is at or above Pages' 25 MiB file limit.

Pages does **not** compile C++, install Emscripten or start an engine
process: the compiled module and its source archive are committed.

## Rebuild the WebAssembly module

Only needed when an adapter or the pinned source changes. With Emscripten SDK
**4.0.15**, from the repository root:

```sh
scripts/ci.sh with -- python3 tools/bughouse_web/build.py --emsdk /path/to/emsdk
```

The script checks out the pinned revision under ignored `build/` (or takes
`--source /path/to/hivemind`, a clean checkout at that revision, which it
never edits), compiles, and writes `hivemind.mjs`, `hivemind.wasm`,
`hivemind-source.tar.gz` and `build.json` into `public/bughouse-engine/`.
Commit those four together with the adapter change. The network's parts,
`model.json`, ONNX Runtime and the licence copies are ignored and recreated
by `prepare_assets.py`.

## Licences

Hivemind is MIT. The Fairy-Stockfish it embeds is GPL-3.0-or-later, so the
compiled module is distributed under the GPL: `hivemind-source.tar.gz`, served
beside it, holds the exact engine source the module was built from, the two
adapters, `CMakeLists.txt` and the licence texts, and `build.json` records the
revision, the compiler and every hash. No upstream file is patched. The
network is MIT, ONNX Runtime MIT, the site AGPL-3.0; their texts are copied
into `public/bughouse-engine/` on every build.

## Verification

```sh
scripts/ci.sh with -- python3 tools/bughouse_web/test_rules.py
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run build
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run test:bughouse:hivemind:browser
```

`test_rules.py` compares 250 two-board positions from the compiled module
with the python-chess bughouse model (cross-board captures, drops, en
passant, castling, promoted captures) and checks that invalid input is
rejected without corrupting the module. Hivemind promotes to a queen or a
knight only, so rook and bishop promotions are left out of the comparison.
It needs the development `python-chess` dependency.

The browser check is described in the
[frontend guide](../../python/twic-position-finder/frontend/README.md#checks).

Against the native Linux build of 3.0.3 (`go nodes`, mate probe off, one
position at a time): on 48 positions from 24 two-board games the raw network
value differs by at most 1.2e-06 and the policies by at most 1e-06, with the
same three top moves on both boards every time; an 800-node search picks the
same joint move on 24 of 24 positions, and its scores differ from native's by
0.2 winning-percentage points on average, which is also what two native runs
differ by.

References: [Pages asset limits](https://developers.cloudflare.com/pages/platform/limits/),
[ONNX Runtime Web deployment](https://onnxruntime.ai/docs/tutorials/web/deploy.html),
[the pinned engine source](https://github.com/aminwoo/hivemind/tree/7a4dbdb8623881abf144d078cd2459b5ca898aaa).
