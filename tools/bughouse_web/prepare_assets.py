#!/usr/bin/env python3
"""Prepare /bughouse-engine/: Hivemind 3 for the /bughouse board, and ONNX Runtime Web.

No compiler, service or credentials at deploy time. Every site build:

* checks the committed browser Hivemind (hivemind.mjs, hivemind.wasm, its source
  archive) against build.json, and the adapters against the hashes recorded
  there (a stale binary fails the build);
* downloads Hivemind 3.0.3's network, twin-s-clock (RL iteration 10), pinned by
  revision and checksum from Hugging Face, where it is published under the MIT
  licence, unless HIVEMIND_NETWORK names a local copy or build/hivemind-web/
  already holds it; converts it from FP16 to FP32 as Hivemind's own CPU release
  does (engine/scripts/convert_onnx_fp32.py upstream, here without the onnx
  package) and checks the result's checksum; and puts it gzipped in parts below
  Cloudflare Pages' 25 MiB file limit;
* copies ONNX Runtime Web's plain WebAssembly build from the pinned npm package:
  Hivemind's network runs on it, and so does the Expectimax tab's Maia;
* writes model.json (every part's checksum, the network's, the runtime's and the
  engine's) and the licences beside them.
"""

import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
FRONTEND = ROOT / "python/twic-position-finder/frontend"
PUBLIC = FRONTEND / "public/bughouse-engine"
CACHE = ROOT / "build/hivemind-web"
NETWORK = "twin-s-clock.onnx"
NETWORK_URL = ("https://huggingface.co/aminwoo/bughouse-twin-s-clock/resolve/"
               "30995e780f192d56393cce94acdae234f25f6331/twin-s-clock.onnx")
# Upstream's pin (src/hivemind/network.py at v3.0.3): the published FP16 file.
NETWORK_SHA256 = "40b1f9b6c6e875a068372a6510d060d14acc5c85a8c88527d39d0194e12b2ab4"
# The FP32 conversion below of exactly that file.
FP32_SHA256 = "14ca85694d60e860809fe153faac88238ceae6841e9aac0cfe8dc9a5ce63e973"
RUNTIME = ["ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm"]
CHUNK = 16 * 1024 * 1024
LIMIT = 25 * 1024 * 1024
FP16, FP32 = 10, 1


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


# ---- FP16 -> FP32, on the ONNX protobuf ------------------------------------
# The same edits as upstream's convert_onnx_fp32.py: initializers and attribute
# tensors widened to FP32, graph inputs, outputs and value_info retyped, and
# Cast(to=FLOAT16) retargeted to FLOAT. Fields are rewritten in place and
# everything else is kept byte for byte.

def _varint(data: bytes, i: int) -> tuple[int, int]:
    result = shift = 0
    while True:
        byte = data[i]
        i += 1
        result |= (byte & 0x7F) << shift
        shift += 7
        if byte < 0x80:
            return result, i


def _encode_varint(n: int) -> bytes:
    out = bytearray()
    while True:
        byte = n & 0x7F
        n >>= 7
        if n:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def _parse(data: bytes) -> list[list]:
    fields, i = [], 0
    while i < len(data):
        key, i = _varint(data, i)
        number, wire = key >> 3, key & 7
        if wire == 0:
            value, i = _varint(data, i)
        elif wire == 1:
            value, i = data[i:i + 8], i + 8
        elif wire == 5:
            value, i = data[i:i + 4], i + 4
        elif wire == 2:
            length, i = _varint(data, i)
            value, i = data[i:i + length], i + length
        else:
            raise SystemExit(f"Unexpected protobuf wire type {wire} in the network.")
        fields.append([number, wire, value])
    return fields


def _emit(fields: list[list]) -> bytes:
    out = bytearray()
    for number, wire, value in fields:
        out += _encode_varint(number << 3 | wire)
        if wire == 0:
            out += _encode_varint(value)
        elif wire == 2:
            out += _encode_varint(len(value)) + value
        else:
            out += value
    return bytes(out)


def _tensor(data: bytes) -> bytes:
    """A TensorProto: FP16 data (raw_data or int32_data) as FP32 raw_data."""
    fields = _parse(data)
    if not any(number == 2 and value == FP16 for number, _, value in fields):
        return data
    halves: list[float] = []
    for number, wire, value in fields:
        if number == 9:  # raw_data
            halves += struct.unpack(f"<{len(value) // 2}e", value)
        elif number == 5:  # int32_data, one FP16 bit pattern each
            bits = []
            if wire == 2:
                i = 0
                while i < len(value):
                    n, i = _varint(value, i)
                    bits.append(n)
            else:
                bits.append(value)
            halves += struct.unpack(f"<{len(bits)}e", struct.pack(f"<{len(bits)}H", *bits))
    kept = [field for field in fields if field[0] not in (5, 9)]
    for field in kept:
        if field[0] == 2:
            field[2] = FP32
    kept.append([9, 2, struct.pack(f"<{len(halves)}f", *halves)])
    return _emit(kept)


def _value_info(data: bytes) -> bytes:
    fields = _parse(data)
    for field in fields:
        if field[0] != 2:  # type: TypeProto
            continue
        kinds = _parse(field[2])
        for kind in kinds:
            if kind[0] != 1:  # tensor_type
                continue
            tensor = _parse(kind[2])
            for element in tensor:
                if element[0] == 1 and element[2] == FP16:
                    element[2] = FP32
            kind[2] = _emit(tensor)
        field[2] = _emit(kinds)
    return _emit(fields)


def _attribute(data: bytes) -> bytes:
    fields = _parse(data)
    name = next((bytes(value) for number, _, value in fields if number == 1), b"")
    for field in fields:
        if field[0] == 3 and name == b"to" and field[2] == FP16:
            field[2] = FP32
        elif field[0] in (5, 10):  # t, tensors
            field[2] = _tensor(field[2])
        elif field[0] in (6, 11):
            raise SystemExit("The network has a subgraph attribute; this conversion does not handle one.")
    return _emit(fields)


def _graph(data: bytes) -> bytes:
    fields = _parse(data)
    for field in fields:
        if field[0] == 1:  # node
            node = _parse(field[2])
            for part in node:
                if part[0] == 5:  # attribute
                    part[2] = _attribute(part[2])
            field[2] = _emit(node)
        elif field[0] == 5:  # initializer
            field[2] = _tensor(field[2])
        elif field[0] in (11, 12, 13):  # input, output, value_info
            field[2] = _value_info(field[2])
    return _emit(fields)


def to_fp32(model: bytes) -> bytes:
    fields = _parse(model)
    for field in fields:
        if field[0] == 7:  # graph
            field[2] = _graph(field[2])
    return _emit(fields)


# ---- The site's files ------------------------------------------------------

def network() -> bytes:
    """The pinned FP16 network: HIVEMIND_NETWORK, the build cache, or a download."""
    local = os.environ.get("HIVEMIND_NETWORK")
    cached = CACHE / NETWORK
    for path in [Path(local)] if local else [cached]:
        if path.is_file():
            data = path.read_bytes()
            if digest(data) == NETWORK_SHA256:
                return data
            if local:
                raise SystemExit(f"HIVEMIND_NETWORK={local} is not Hivemind 3.0.3's pinned network.")
    print("Downloading Hivemind 3.0.3's network (twin-s-clock) for the static website…", flush=True)
    with urllib.request.urlopen(NETWORK_URL, timeout=120) as response:
        data = response.read()
    if digest(data) != NETWORK_SHA256:
        raise SystemExit("Hivemind network checksum mismatch.")
    CACHE.mkdir(parents=True, exist_ok=True)
    cached.write_bytes(data)
    return data


def main():
    PUBLIC.mkdir(parents=True, exist_ok=True)
    build = json.loads((PUBLIC / "build.json").read_text())
    for name, expected in build["sha256"].items():
        if not (PUBLIC / name).is_file() or digest((PUBLIC / name).read_bytes()) != expected:
            raise SystemExit(f"Missing or changed {name}: run tools/bughouse_web/build.py first.")
    for name, expected in build["bridge_sha256"].items():
        if not (HERE / name).is_file() or digest((HERE / name).read_bytes()) != expected:
            raise SystemExit(f"The compiled engine is stale after changes to {name}. Rebuild it first.")
    model = to_fp32(network())
    if digest(model) != FP32_SHA256:
        raise SystemExit("The FP32 network does not match its pinned checksum.")
    packed = gzip.compress(model, compresslevel=9, mtime=0)
    for old in PUBLIC.glob("model-*.bin"):
        old.unlink()
    chunks = []
    for index, start in enumerate(range(0, len(packed), CHUNK)):
        chunk = packed[start:start + CHUNK]
        name = f"model-{FP32_SHA256[:12]}-{index}.bin"
        (PUBLIC / name).write_bytes(chunk)
        chunks.append({"file": name, "bytes": len(chunk), "sha256": digest(chunk)})
    runtime = FRONTEND / "node_modules/onnxruntime-web/dist"
    for name in RUNTIME:
        shutil.copyfile(runtime / name, PUBLIC / name)
    # The WebGPU (.jsep) runtime the September build used: no page loads it now.
    for old in PUBLIC.glob("ort-wasm-simd-threaded.jsep.*"):
        old.unlink()

    def entry(name: str) -> dict:
        data = (PUBLIC / name).read_bytes()
        return {"file": name, "bytes": len(data), "sha256": digest(data)}

    manifest = {
        "network": "twin-s-clock (Hivemind 3.0.3, RL iteration 10), FP32",
        "model_sha256": FP32_SHA256, "model_bytes": len(model), "chunks": chunks,
        "runtime": entry("ort-wasm-simd-threaded.wasm"), "engine": entry("hivemind.wasm"),
        "input": "data", "planes": 78,
        "outputs": {"value": "value", "policyA": "pi_a", "policyB": "pi_b", "wdl": "wdl_out", "movesLeft": "moves_left"},
    }
    (PUBLIC / "model.json").write_text(json.dumps(manifest, indent=2) + "\n")
    for name in ["HIVEMIND_LICENSE.txt", "FAIRY_STOCKFISH_LICENSE.txt"]:
        shutil.copyfile(HERE / name, PUBLIC / name)
    for name in ["ONNXRUNTIME_LICENSE.txt", "ONNXRUNTIME_THIRD_PARTY_NOTICES.txt"]:
        shutil.copyfile(ROOT / "assets/licenses" / name, PUBLIC / name)
    shutil.copyfile(ROOT / "LICENSE", PUBLIC / "CHESS_AUTO_PREP_LICENSE.txt")
    for path in PUBLIC.iterdir():
        if path.is_file() and path.stat().st_size >= LIMIT:
            raise SystemExit(f"{path.name} exceeds Cloudflare Pages' 25 MiB file limit")
    print("Static Hivemind assets ready; every file is below 25 MiB.")


if __name__ == "__main__":
    main()
