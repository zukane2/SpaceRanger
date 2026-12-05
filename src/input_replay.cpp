// Input record/replay for automated testing.
//
//   TS2_INPUT_RECORD=path   record controller 1 (every game read) to path
//   TS2_INPUT_REPLAY=path   feed the recording back instead of the pad
//   TS2_REPLAY_EXIT=1       quit shortly after the replay ends
//
// Frame-tagged TS2INP2 recordings replay by game frame. Older 12-byte
// untagged recordings remain supported in read order. Replay requests fail
// closed: a missing or invalid recording can never fall through to live input.

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <fstream>
#include <iterator>
#include <mutex>
#include <string>
#include <utility>
#include <vector>
#include "recompinput/profiles.h"
#include "ts2_input_replay_format.hpp"

extern "C" uint64_t ts2_game_frame_serial();

namespace {
using Poll = ts2::input_replay::Poll;
using FramePoll = ts2::input_replay::FramePoll;
std::mutex replay_mutex;
FILE* record_file = nullptr;
bool initialized = false;
bool replaying = false;
bool replay_requested = false;
bool replay_valid = true;
bool record_requested = false;
bool record_valid = true;
bool frame_tagged = false;
std::vector<Poll> replay;
size_t replay_pos = 0;
uint64_t polls_after_end = 0;
std::vector<FramePoll> frame_replay;
uint64_t current_frame = UINT64_MAX;
size_t frame_first = 0;
size_t frame_count = 0;
size_t frame_read = 0;
bool finished_reported = false;

void init_locked() {
    if (initialized) return;
    initialized = true;
    if (const char* path = std::getenv("TS2_INPUT_REPLAY"); path && *path) {
        replay_requested = true;
        replaying = true;
        std::ifstream input(path, std::ios::binary);
        if (!input) {
            replay_valid = false;
            std::fprintf(stderr, "TS2 INPUT: cannot open replay %s; live input is disabled.\n", path);
            return;
        }
        const std::vector<uint8_t> bytes{
            std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>()};
        if (input.bad()) {
            replay_valid = false;
            std::fprintf(stderr, "TS2 INPUT: failed while reading replay %s; live input is disabled.\n", path);
            return;
        }
        ts2::input_replay::ReplayData decoded;
        std::string error;
        if (!ts2::input_replay::decode(bytes, decoded, error)) {
            replay_valid = false;
            std::fprintf(stderr, "TS2 INPUT: invalid replay %s: %s; live input is disabled.\n",
                path, error.c_str());
            return;
        }
        frame_tagged = decoded.frame_tagged;
        replay = std::move(decoded.polls);
        frame_replay = std::move(decoded.frames);
        if (frame_tagged) {
            std::fprintf(stderr, "TS2 INPUT: replaying %zu frame-tagged reads (frames 0-%u) from %s\n",
                frame_replay.size(), frame_replay.back().frame, path);
        }
        else {
            std::fprintf(stderr, "TS2 INPUT: replaying %zu polls (untagged, read order) from %s\n",
                replay.size(), path);
        }
        return;
    }
    if (const char* path = std::getenv("TS2_INPUT_RECORD"); path && *path) {
        record_requested = true;
        record_file = std::fopen(path, "wb");
        if (record_file &&
            (std::fwrite(ts2::input_replay::Magic,
                sizeof(ts2::input_replay::Magic), 1, record_file) != 1 ||
             std::fflush(record_file) != 0)) {
            std::fclose(record_file);
            record_file = nullptr;
        }
        record_valid = record_file != nullptr;
        std::fprintf(stderr, "TS2 INPUT: recording frame-tagged reads to %s (%s)\n",
            path, record_valid ? "ok" : "FAILED");
    }
}

void replay_finished(uint64_t frame) {
    if (finished_reported) return;
    finished_reported = true;
    std::fprintf(stderr, "TS2 INPUT: replay finished at frame %llu\n",
        static_cast<unsigned long long>(frame));
    const char* exit_after_replay = std::getenv("TS2_REPLAY_EXIT");
    if (exit_after_replay && exit_after_replay[0] != '\0' &&
        std::strcmp(exit_after_replay, "0") != 0) {
        std::fflush(stderr);
        std::_Exit(0);
    }
}

void clear_input(uint16_t* buttons, float* x, float* y) {
    *buttons = 0;
    *x = 0.0f;
    *y = 0.0f;
}

bool frame_replay_read(uint16_t* buttons, float* x, float* y) {
    const uint64_t frame = ts2_game_frame_serial();
    if (frame != current_frame) {
        current_frame = frame;
        frame_read = 0;
        size_t lo = 0, hi = frame_replay.size();
        while (lo < hi) {
            const size_t mid = (lo + hi) / 2;
            if (frame_replay[mid].frame < frame) lo = mid + 1;
            else hi = mid;
        }
        size_t end = lo;
        while (end < frame_replay.size() && frame_replay[end].frame == frame) ++end;
        if (end > lo) {
            frame_first = lo;
            frame_count = end - lo;
        }
        else {
            // No read was recorded in this frame: hold the previous state.
            frame_first = lo > 0 ? lo - 1 : 0;
            frame_count = lo > 0 ? 1 : 0;
        }
    }
    if (frame_count == 0) {
        clear_input(buttons, x, y);
    }
    else {
        const size_t index = frame_first +
            (frame_read < frame_count ? frame_read : frame_count - 1);
        ++frame_read;
        *buttons = frame_replay[index].buttons;
        *x = frame_replay[index].x;
        *y = frame_replay[index].y;
    }
    if (!frame_replay.empty() &&
        frame > uint64_t(frame_replay.back().frame) + 60) {
        clear_input(buttons, x, y);
        replay_finished(frame);
    }
    return true;
}
}

extern "C" bool ts2_validate_input_replay() {
    std::lock_guard<std::mutex> lock(replay_mutex);
    init_locked();
    return (!replay_requested || replay_valid) &&
        (!record_requested || record_valid);
}

extern "C" uint64_t ts2_input_replay_position() {
    std::lock_guard<std::mutex> lock(replay_mutex);
    if (!replaying || !replay_valid) return 0;
    return frame_tagged ? (frame_first + frame_read) : replay_pos;
}

bool ts2_get_input(int controller_num, uint16_t* buttons, float* x, float* y) {
    if (buttons == nullptr || x == nullptr || y == nullptr) return false;
    std::lock_guard<std::mutex> lock(replay_mutex);
    init_locked();
    if (replaying) {
        // Do not allow another controller index or a malformed recording to
        // fall through to a real device during a deterministic replay.
        if (!replay_valid || controller_num != 0) {
            clear_input(buttons, x, y);
            return true;
        }
        if (frame_tagged) return frame_replay_read(buttons, x, y);
        if (replay_pos < replay.size()) {
            const Poll& poll = replay[replay_pos++];
            *buttons = poll.buttons;
            *x = poll.x;
            *y = poll.y;
        }
        else {
            clear_input(buttons, x, y);
            if (++polls_after_end == 120) replay_finished(0);
        }
        return true;
    }
    const bool ok = recompinput::profiles::get_n64_input(controller_num, buttons, x, y);
    if (record_file && controller_num == 0) {
        const FramePoll poll{
            static_cast<uint32_t>(ts2_game_frame_serial()),
            ok ? *buttons : uint16_t(0), 0,
            ok ? *x : 0.0f, ok ? *y : 0.0f
        };
        if (std::fwrite(&poll, sizeof(poll), 1, record_file) != 1 ||
            std::fflush(record_file) != 0) {
            std::fprintf(stderr, "TS2 INPUT: recording write failed; recording stopped.\n");
            std::fclose(record_file);
            record_file = nullptr;
            record_valid = false;
        }
        else {
            static uint64_t recorded = 0;
            if ((++recorded % 300) == 0) {
                std::fprintf(stderr, "TS2 INPUT: read %llu frame %u at %lld\n",
                    static_cast<unsigned long long>(recorded), poll.frame,
                    static_cast<long long>(std::time(nullptr)));
            }
        }
    }
    return ok;
}
