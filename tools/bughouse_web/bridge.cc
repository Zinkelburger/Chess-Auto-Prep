// Hivemind 3's own UCI front end (interface/uci.cc) in a browser worker.
//
// Native Hivemind reads UCI commands from stdin in UCI::loop(). Here the page
// hands each command line to hm_command(), and one engine thread runs exactly
// that loop's body on them in order: the same UCI object, options, searches
// and output. The worker's own JavaScript thread never blocks, because it
// runs the network for the search threads (engine_web.cc) and a blocked
// thread could not answer them. Everything the engine prints on std::cout and
// std::cerr arrives at Module.hmLine(fd, line), one whole line at a time.
//
// hm_position() is the rules check's view of a position (tools/bughouse_web/
// test_rules.py): both boards and their legal moves after a list of moves.
#include "interface/uci.h"
#include "common/globals.h"
#include "environment/board.h"
#include "Fairy-Stockfish/src/apiutil.h"
#include "Fairy-Stockfish/src/bitboard.h"
#include "Fairy-Stockfish/src/position.h"

#include <emscripten.h>
#include <emscripten/proxying.h>
#include <emscripten/threading.h>

#include <array>
#include <cctype>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <iostream>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <streambuf>
#include <string>
#include <thread>

using namespace Stockfish;

// The input planes the loaded network reads (engine_web.cc), set by hm_start.
int g_webInputChannels = NB_INPUT_CHANNELS;

namespace {

EM_JS(void, hm_emit, (int fd, const char* text), {
    if (Module.hmLine) Module.hmLine(fd, UTF8ToString(text));
});

struct Emission {
    int fd;
    char* text;
};

void emit_on_main_thread(void* arg) {
    auto* emission = static_cast<Emission*>(arg);
    hm_emit(emission->fd, emission->text);
    std::free(emission->text);
    delete emission;
}

// A stream buffer that hands each finished line to the page. Every thread
// builds its own line, so lines printed at once by the search and the mate
// probe never interleave.
class LineBuffer : public std::streambuf {
public:
    explicit LineBuffer(int fd) : fd_(fd) {}

protected:
    int overflow(int c) override {
        if (c == traits_type::eof()) return traits_type::not_eof(c);
        std::string& line = pending();
        if (c == '\n') {
            flush_line(line);
        } else {
            line.push_back(static_cast<char>(c));
        }
        return c;
    }

    std::streamsize xsputn(const char* s, std::streamsize n) override {
        for (std::streamsize i = 0; i < n; ++i) overflow(static_cast<unsigned char>(s[i]));
        return n;
    }

private:
    std::string& pending() {
        thread_local std::array<std::string, 3> lines;
        return lines[fd_];
    }

    void flush_line(std::string& line) {
        auto* emission = new Emission{fd_, strdup(line.c_str())};
        line.clear();
        emscripten_proxy_async(emscripten_proxy_get_system_queue(),
                               emscripten_main_runtime_thread_id(),
                               emit_on_main_thread, emission);
    }

    int fd_;
};

LineBuffer outBuffer(1);
LineBuffer errBuffer(2);

std::mutex queueMutex;
std::condition_variable queueReady;
std::deque<std::string> commands;

// UCI::loop()'s body (interface/uci.cc) for one command; "quit" is ignored,
// since the worker, not the engine, decides when the engine goes away.
void dispatch(::UCI& uci, const std::string& cmd) {
    std::istringstream is(cmd);
    std::string token;
    is >> std::skipws >> token;
    try {
        if (token == "uci")             uci.send_uci_response();
        else if (token == "isready")  { std::cout << "info string livenodes " << Node::live_count() << std::endl; std::cout << "readyok" << std::endl; }
        else if (token == "go")         uci.go(is);
        else if (token == "ponderhit")  uci.ponderhit();
        else if (token == "setoption")  uci.setoption(is);
        else if (token == "position")   uci.position(is);
        else if (token == "ucinewgame") uci.new_game();
        else if (token == "stop")       uci.stop();
        else if (token == "policy")     uci.policy();
        else if (token == "mateoracle") uci.mate_oracle(is);
    } catch (const std::exception& error) {
        uci.stop();
        std::cerr << "UCI command '" << token << "' failed: " << error.what() << std::endl;
        std::cout << "info string " << token << " failed: " << error.what() << std::endl;
    } catch (...) {
        uci.stop();
        std::cerr << "UCI command '" << token << "' failed with an unknown exception" << std::endl;
        std::cout << "info string " << token << " failed: unknown exception" << std::endl;
    }
}

// What main.cc does before UCI::loop(), then the loop on queued commands.
void engine_thread(int batchSize) {
    ::UCI uci;
    std::cout << "Hivemind " << HIVEMIND_VERSION << std::endl;
    // The network itself lives in the worker's ONNX Runtime sessions; this
    // file only stands where UCI::reload_engines expects a model file.
    const char* model = "/hivemind.onnx";
    std::ofstream(model) << "network held by ONNX Runtime Web\n";
    if (!uci.initializeEngines({0}, model, batchSize)) {
        std::cout << "info string hm_failed no inference engine is loaded" << std::endl;
        return;
    }
    std::cout << "info string hm_ready" << std::endl;
    for (;;) {
        std::string cmd;
        {
            std::unique_lock<std::mutex> lock(queueMutex);
            queueReady.wait(lock, [] { return !commands.empty(); });
            cmd = std::move(commands.front());
            commands.pop_front();
        }
        dispatch(uci, cmd);
    }
}

// ---- The rules check's position interface -------------------------------

std::string result;
const std::string start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[] w KQkq - 0 1";

std::string quote(const std::string& s) {
    std::string out = "\"";
    for (unsigned char c : s) {
        if (c == '\\' || c == '"') out += '\\';
        if (c >= 32) out += c;
    }
    return out + '"';
}

std::string colour(Color c) { return c == WHITE ? "white" : "black"; }

std::string move_san(Board& board, int which, Move move) {
    return SAN::move_to_san(*board.pos[which], move, NOTATION_SAN);
}

// Position::set assumes valid chess input. Validate structure before entering
// it, including kings/back ranks and castling rooks, to keep malformed input
// from reaching native array indexing assumptions.
int validate_fen(const std::string& fen) {
    if (fen.size() > 512) throw std::runtime_error("FEN is too long.");
    std::istringstream in(fen);
    std::string placement, turn, castles, ep, half, full, extra;
    if (!(in >> placement >> turn >> castles >> ep >> half >> full) || in >> extra)
        throw std::runtime_error("Each FEN needs six fields.");
    if (turn != "w" && turn != "b") throw std::runtime_error("Invalid side to move.");
    for (const auto& number : {half, full}) {
        if (number.empty() || number.size() > 5 || number.find_first_not_of("0123456789") != std::string::npos)
            throw std::runtime_error("Invalid FEN move counters.");
    }
    if (std::stoi(full) == 0) throw std::runtime_error("Move number starts at one.");
    const auto bracket = placement.find('[');
    std::string pocket;
    if (bracket != std::string::npos) {
        if (placement.back() != ']') throw std::runtime_error("Unclosed reserve in FEN.");
        pocket = placement.substr(bracket + 1, placement.size() - bracket - 2);
        placement.resize(bracket);
    }
    if (pocket.find_first_not_of("PNBRQpnbrq") != std::string::npos)
        throw std::runtime_error("Invalid reserve piece. Kings cannot be dropped.");
    int rank = 7, file = 0, kings[2] = {0, 0}, material = static_cast<int>(pocket.size());
    std::array<char, 64> squares{};
    char previous = 0;
    for (char c : placement) {
        if (c == '~') {
            if (std::string("NBRQnbrq").find(previous) == std::string::npos)
                throw std::runtime_error("Invalid promoted-piece marker.");
            previous = 0;
            continue;
        }
        if (c == '/') {
            if (file != 8 || --rank < 0) throw std::runtime_error("FEN needs eight ranks of eight squares.");
            file = 0;
        } else if (c >= '1' && c <= '8') file += c - '0';
        else {
            if (file >= 8 || rank < 0 || std::string("PNBRQKpnbrqk").find(c) == std::string::npos)
                throw std::runtime_error("Invalid FEN piece placement.");
            if ((c == 'P' || c == 'p') && (rank == 0 || rank == 7))
                throw std::runtime_error("Pawns cannot occupy the first or eighth rank.");
            squares[rank * 8 + file++] = c;
            kings[0] += c == 'K'; kings[1] += c == 'k'; material++;
        }
        if (file > 8) throw std::runtime_error("Too many squares in a rank.");
        previous = c;
    }
    if (rank != 0 || file != 8 || kings[0] != 1 || kings[1] != 1)
        throw std::runtime_error("Each board needs eight ranks and one king per colour.");
    if (castles != "-") {
        std::string seen;
        for (char c : castles) {
            if (std::string("KQkq").find(c) == std::string::npos || seen.find(c) != std::string::npos)
                throw std::runtime_error("Invalid castling rights.");
            seen += c;
            bool white = std::isupper(c);
            int row = white ? 0 : 56;
            if (squares[row + 4] != (white ? 'K' : 'k')
                || squares[row + (std::tolower(c) == 'k' ? 7 : 0)] != (white ? 'R' : 'r'))
                throw std::runtime_error("Castling rights require the king and rook on their starting squares.");
        }
    }
    if (ep != "-" && (ep.size() != 2 || ep[0] < 'a' || ep[0] > 'h'
        || ep[1] != (turn == "w" ? '6' : '3')))
        throw std::runtime_error("Invalid en passant square.");
    if (ep != "-") {
        const int target = (ep[1] - '1') * 8 + ep[0] - 'a';
        const int step = turn == "w" ? -8 : 8;
        if (squares[target] || squares[target - step]
            || squares[target + step] != (turn == "w" ? 'p' : 'P'))
            throw std::runtime_error("En passant requires a pawn that just advanced two squares.");
    }
    return material;
}

std::unique_ptr<Board> load_board(std::string fen) {
    if (fen.empty()) fen = start + "|" + start;
    if (fen.find('|') == std::string::npos) fen += "|" + start;
    const auto split = fen.find('|');
    const int material = validate_fen(fen.substr(0, split)) + validate_fen(fen.substr(split + 1));
    if (material > 64) throw std::runtime_error("Two boards cannot contain more than 64 pieces.");
    auto board = std::make_unique<Board>();
    board->set(fen);
    for (int i = 0; i < 2; i++) {
        const auto& p = *board->pos[i];
        if (p.attackers_to(p.square<KING>(~p.side_to_move())) & p.pieces(p.side_to_move()))
            throw std::runtime_error("The side that just moved cannot leave its king in check.");
    }
    return board;
}

}  // namespace

extern "C" {

// Starts the engine thread. `channels`: the network's input planes, read by
// the page from the model before it starts the engine.
EMSCRIPTEN_KEEPALIVE void hm_start(int channels, int batchSize) {
    g_webInputChannels = channels;
    std::cout.rdbuf(&outBuffer);
    std::cerr.rdbuf(&errBuffer);
    init_fairy_stockfish();
    init_policy_index();
    std::thread(engine_thread, batchSize > 0 ? batchSize : SearchParams::BATCH_SIZE).detach();
}

// Queues one UCI command line for the engine thread; returns at once.
EMSCRIPTEN_KEEPALIVE void hm_command(const char* line) {
    {
        std::lock_guard<std::mutex> lock(queueMutex);
        commands.emplace_back(line ? line : "");
    }
    queueReady.notify_one();
}

// Both boards' FENs and legal moves after `moves` (board-tagged "A:e4 B:Nf3",
// SAN or UCI) from `fen` (a dual FEN; empty for the start). JSON, or
// {"error": ...} for input the engine would not accept.
EMSCRIPTEN_KEEPALIVE const char* hm_position(const char* fen, const char* moves) {
    try {
        init_fairy_stockfish();
        auto board = load_board(fen ? fen : "");
        std::istringstream tokens(moves ? moves : "");
        std::string token;
        int count = 0;
        while (tokens >> token) {
            if (++count > 256 || token.size() > 20) throw std::runtime_error("Use up to 256 board-tagged SAN or UCI moves.");
            int which = 0;
            if (token.size() > 2 && token[1] == ':') {
                if (token[0] != 'A' && token[0] != 'B') throw std::runtime_error("Tag moves with A: or B:.");
                which = token[0] == 'B';
                token = token.substr(2);
            }
            Move chosen = MOVE_NONE;
            for (Move m : board->legal_moves(which)) {
                if (token == board->uci_move(which, m) || token == move_san(*board, which, m)) { chosen = m; break; }
            }
            if (chosen == MOVE_NONE) throw std::runtime_error("Illegal move on board " + std::string(which ? "B: " : "A: ") + token);
            board->push_move(which, chosen);
        }
        result = "{\"dual_fen\":" + quote(board->fen(0) + "|" + board->fen(1)) + ",\"boards\":{";
        for (int i = 0; i < 2; i++) {
            if (i) result += ',';
            auto& p = *board->pos[i];
            result += quote(i ? "B" : "A") + ":{\"fen\":" + quote(board->fen(i))
                + ",\"turn\":" + quote(colour(p.side_to_move()))
                + ",\"check\":" + (p.checkers() ? "true" : "false") + ",\"pockets\":{";
            for (Color c : {WHITE, BLACK}) {
                if (c == BLACK) result += ',';
                std::string pocket;
                for (PieceType t : {PAWN, KNIGHT, BISHOP, ROOK, QUEEN})
                    pocket += std::string(p.count_in_hand(c, t), p.piece_to_char()[make_piece(BLACK, t)]);
                result += quote(colour(c)) + ':' + quote(pocket);
            }
            result += "},\"legal_moves\":[";
            bool first = true;
            for (Move m : board->legal_moves(i)) {
                if (!first) result += ',';
                first = false;
                result += "{\"uci\":" + quote(board->uci_move(i, m)) + ",\"san\":" + quote(move_san(*board, i, m)) + '}';
            }
            result += "]}";
        }
        result += "}}";
    } catch (const std::exception& e) {
        result = "{\"error\":" + quote(e.what()) + '}';
    }
    return result.c_str();
}

}  // extern "C"
