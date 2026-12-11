// Hivemind's Engine (nn/engine.h) on ONNX Runtime Web: the backend
// engine_ort.cc is for native builds, with the same contract.
//
// A search thread enqueues a batch and later synchronizes on it, one request
// in flight per search worker. Here enqueue copies the planes and asks the
// worker's JavaScript thread, through Emscripten's proxying queue, to run
// them on that search worker's ONNX Runtime instance (Module.hmInfer, in the
// page's worker: one instance per search worker, as native gives each search
// worker its own request on a shared CPU session). The JavaScript writes the
// outputs into this worker's buffers and wakes the search thread waiting in
// synchronize. Outputs are double-buffered as native's are: those handed out
// stay valid until the worker's next synchronize. The portable FP32 build's
// __half is float, so planes and outputs pass through unconverted, as in the
// native CPU build.
#include "nn/engine.h"

#include <emscripten.h>
#include <emscripten/proxying.h>
#include <emscripten/threading.h>

#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <iostream>

#include "environment/constants.h"
#include "search/search_params.h"

extern int g_webInputChannels;

namespace {
enum : int32_t { IDLE = 0, PENDING = 1, DONE = 2, FAILED = 3 };

// One search worker's request: its planes, its outputs and its state.
struct WebWorker {
    int index = 0;
    int batch = 0;
    int channels = 0;
    std::vector<float> input;
    // value, policy A, policy B, WDL, moves left; two sets.
    std::array<std::array<std::vector<float>, 5>, 2> outputSets;
    size_t outputSet = 0;
    std::atomic<int32_t> state{IDLE};
};
}  // namespace

struct Engine::OrtState {
    std::vector<std::unique_ptr<WebWorker>> workers;
};

EM_JS(void, hm_infer_start, (int index, const float* input, int batch, int channels, int policySize,
                             float* value, float* policyA, float* policyB, float* wdl,
                             float* movesLeft, int* state), {
    const finish = (code) => {
        const flags = new Int32Array(wasmMemory.buffer);
        Atomics.store(flags, state >> 2, code);
        Atomics.notify(flags, state >> 2);
    };
    let data;
    try {
        data = new Float32Array(wasmMemory.buffer, input, batch * channels * 64).slice();
    } catch (error) {
        finish(3);
        return;
    }
    Promise.resolve().then(() => Module.hmInfer(index, data, batch, channels)).then((out) => {
        const put = (array, pointer, length, name) => {
            if (!array || array.length !== length) throw new Error('Unexpected network output ' + name);
            new Float32Array(wasmMemory.buffer, pointer, length).set(array);
        };
        put(out.value, value, batch, 'value');
        put(out.policyA, policyA, batch * policySize, 'pi_a');
        put(out.policyB, policyB, batch * policySize, 'pi_b');
        put(out.wdl, wdl, batch * 3, 'wdl');
        put(out.movesLeft, movesLeft, batch, 'moves_left');
        finish(2);
    }).catch((error) => {
        if (Module.hmInferFailed) Module.hmInferFailed(String(error && error.message || error));
        finish(3);
    });
});

namespace {

void start_on_main_thread(void* arg) {
    auto* worker = static_cast<WebWorker*>(arg);
    auto& out = worker->outputSets[worker->outputSet];
    hm_infer_start(worker->index, worker->input.data(), worker->batch, worker->channels,
                   static_cast<int>(NB_POLICY_VALUES()), out[0].data(), out[1].data(),
                   out[2].data(), out[3].data(), out[4].data(),
                   reinterpret_cast<int*>(&worker->state));
}

}  // namespace

const char* Engine::backendName() { return "ONNX Runtime Web"; }

Engine::Engine(int deviceId, int batchSize)
    : m_deviceId(deviceId),
      m_batchSize(batchSize > 0 ? batchSize : SearchParams::BATCH_SIZE),
      m_ort(std::make_unique<OrtState>()) {}

Engine::~Engine() {
    if (!m_ort) return;
    // A request still running writes into its worker: wait for it, as native
    // drains its worker threads before the session goes.
    for (auto& worker : m_ort->workers) {
        int32_t s;
        while ((s = worker->state.load()) == PENDING) {
            emscripten_futex_wait(&worker->state, PENDING, 1000.0);
        }
    }
}

bool Engine::loadNetwork(const std::string& onnxFile, const std::string& /*engineFile*/) {
    m_inputChannels = g_webInputChannels;
    if (m_inputChannels != NB_INPUT_CHANNELS && m_inputChannels != NB_LEGACY_INPUT_CHANNELS) {
        std::cerr << "Network takes " << m_inputChannels << " input planes; expected "
                  << NB_INPUT_CHANNELS << " (or " << NB_LEGACY_INPUT_CHANNELS
                  << " for a network from before the clock planes)" << std::endl;
        return false;
    }
    m_valueName = "value";
    m_policyAName = "pi_a";
    m_policyBName = "pi_b";
    m_wdlName = "wdl_out";
    m_movesLeftName = "moves_left";
    m_jointFactorRank = 0;
    const int workerCount = std::max(1, SearchParams::NUM_SEARCH_THREADS);
    for (int i = 0; i < workerCount; ++i) {
        auto worker = std::make_unique<WebWorker>();
        worker->index = i;
        worker->batch = m_batchSize;
        worker->channels = m_inputChannels;
        worker->input.resize(static_cast<size_t>(m_batchSize) * m_inputChannels * BOARD_HEIGHT * BOARD_WIDTH);
        for (auto& set : worker->outputSets) {
            set[0].resize(m_batchSize);
            set[1].resize(static_cast<size_t>(m_batchSize) * NB_POLICY_VALUES());
            set[2].resize(static_cast<size_t>(m_batchSize) * NB_POLICY_VALUES());
            set[3].resize(static_cast<size_t>(m_batchSize) * 3);
            set[4].resize(m_batchSize);
        }
        m_ort->workers.push_back(std::move(worker));
    }
    std::cout << "info string backend " << backendName() << " (wasm) model " << onnxFile
              << " batch " << m_batchSize << " workers " << workerCount
              << " precision fp32 input planes " << m_inputChannels << std::endl;
    return true;
}

bool Engine::enqueueInferenceHalf(const __half* obs, size_t workerIndex) {
    if (!obs || !m_ort || workerIndex >= m_ort->workers.size()) return false;
    auto& worker = *m_ort->workers[workerIndex];
    if (worker.state.load() != IDLE) return false;  // One request in flight per worker.
    // Copy rather than alias the caller's buffer, as native does: the search
    // reuses its observation slabs as soon as it has enqueued. A legacy
    // network gets the planes without the clock planes.
    if (m_inputChannels != NB_INPUT_CHANNELS) {
        drop_clock_planes(obs, worker.input.data(), static_cast<size_t>(m_batchSize));
    } else {
        std::memcpy(worker.input.data(), obs, worker.input.size() * sizeof(float));
    }
    worker.state.store(PENDING);
    emscripten_proxy_async(emscripten_proxy_get_system_queue(),
                           emscripten_main_runtime_thread_id(),
                           start_on_main_thread, &worker);
    return true;
}

bool Engine::synchronizeInferenceHalf(HalfInferenceOutputs& outputs, size_t workerIndex) {
    if (!m_ort || workerIndex >= m_ort->workers.size()) return false;
    auto& worker = *m_ort->workers[workerIndex];
    int32_t s = worker.state.load();
    if (s == IDLE) return false;
    while ((s = worker.state.load()) == PENDING) {
        emscripten_futex_wait(&worker.state, PENDING, 1000.0);
    }
    worker.state.store(IDLE);
    if (s != DONE) {
        std::cerr << "ONNX Runtime Web inference failed" << std::endl;
        return false;
    }
    const auto& set = worker.outputSets[worker.outputSet];
    // The caller reads this set until its next synchronize; the next request
    // fills the other.
    worker.outputSet ^= 1;
    outputs.value = set[0].data();
    outputs.policyA = set[1].data();
    outputs.policyB = set[2].data();
    outputs.wdl = set[3].data();
    outputs.movesLeft = set[4].data();
    outputs.jointFactorsA = nullptr;
    outputs.jointFactorsB = nullptr;
    outputs.jointFactorRank = 0;
    return true;
}

bool Engine::runInferenceHalf(const __half* obs, HalfInferenceOutputs& outputs, size_t workerIndex) {
    if (!enqueueInferenceHalf(obs, workerIndex)) return false;
    return synchronizeInferenceHalf(outputs, workerIndex);
}

bool Engine::runInference(float* obs, float* value, float* piA, float* piB,
                          float* wdl, float* movesLeft, size_t workerIndex) {
    HalfInferenceOutputs outputs;
    if (!runInferenceHalf(obs, outputs, workerIndex)) return false;
    const size_t batch = static_cast<size_t>(m_batchSize);
    auto copy = [](const float* src, float* dst, size_t count) {
        if (src && dst) std::memcpy(dst, src, count * sizeof(float));
    };
    copy(outputs.value, value, batch);
    copy(outputs.policyA, piA, batch * NB_POLICY_VALUES());
    copy(outputs.policyB, piB, batch * NB_POLICY_VALUES());
    copy(outputs.wdl, wdl, batch * 3);
    copy(outputs.movesLeft, movesLeft, batch);
    return true;
}
