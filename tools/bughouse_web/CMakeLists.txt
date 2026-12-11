cmake_minimum_required(VERSION 3.20)
project(hivemind_browser LANGUAGES CXX)
if(NOT EMSCRIPTEN)
  message(FATAL_ERROR "Configure with emcmake; this target runs in a browser worker")
endif()
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(SRC "${HIVEMIND_SOURCE}/engine/src")
set(FSF "${SRC}/Fairy-Stockfish/src")
# Upstream's LIB_SOURCES (engine/CMakeLists.txt) less its offline tools
# (benchmark, self-play, teacher and distillation data, search diagnostics,
# tournaments) and with engine_web.cc for engine_ort.cc; Fairy-Stockfish whole.
add_executable(hivemind
  bridge.cc engine_web.cc
  ${SRC}/common/globals.cc
  ${SRC}/environment/board.cc
  ${SRC}/environment/planes.cc
  ${SRC}/environment/zobrist.cc
  ${SRC}/nn/onnx_utils.cc
  ${SRC}/nn/embedded_files.cc
  ${SRC}/search/agent.cc
  ${SRC}/search/single_board.cc
  ${SRC}/search/mate_probe.cc
  ${SRC}/search/node.cc
  ${SRC}/search/searchthread.cc
  ${SRC}/interface/uci.cc
  ${FSF}/bitbase.cpp ${FSF}/bitboard.cpp ${FSF}/endgame.cpp ${FSF}/evaluate.cpp
  ${FSF}/material.cpp ${FSF}/misc.cpp ${FSF}/movegen.cpp ${FSF}/movepick.cpp
  ${FSF}/parser.cpp ${FSF}/pawns.cpp ${FSF}/piece.cpp ${FSF}/position.cpp
  ${FSF}/psqt.cpp ${FSF}/stubs.cpp ${FSF}/search.cpp ${FSF}/thread.cpp
  ${FSF}/timeman.cpp ${FSF}/tt.cpp ${FSF}/tune.cpp ${FSF}/uci.cpp
  ${FSF}/ucioption.cpp ${FSF}/variant.cpp)
target_include_directories(hivemind PRIVATE ${SRC})
# Upstream's definitions for its portable FP32 ONNX Runtime build, four search
# workers as its release; HIVEMIND_BACKEND_WEB marks this adapter.
target_compile_definitions(hivemind PRIVATE NDEBUG NNUE_EMBEDDING_OFF
  HIVEMIND_NUM_SEARCH_THREADS=4 HIVEMIND_BACKEND_ONNXRUNTIME HIVEMIND_BACKEND_WEB
  HIVEMIND_VERSION="3.0.3")
target_compile_options(hivemind PRIVATE -O3 -msimd128 -pthread -fexceptions)
target_link_options(hivemind PRIVATE
  -O3 -msimd128 -pthread -fexceptions --no-entry
  -sMODULARIZE=1 -sEXPORT_ES6=1 -sEXPORT_NAME=createHivemind
  -sENVIRONMENT=web,worker,node -sALLOW_MEMORY_GROWTH=1
  -sINITIAL_MEMORY=268435456 -sMAXIMUM_MEMORY=2147483648 -sSTACK_SIZE=4194304
  -sDEFAULT_PTHREAD_STACK_SIZE=4194304 -sPTHREAD_POOL_SIZE=24
  -sEXIT_RUNTIME=0
  "-sEXPORTED_FUNCTIONS=['_hm_start','_hm_command','_hm_position','_malloc','_free']"
  "-sEXPORTED_RUNTIME_METHODS=['ccall','UTF8ToString','FS']")
set_target_properties(hivemind PROPERTIES SUFFIX ".mjs")
