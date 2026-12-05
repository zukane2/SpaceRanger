#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <initializer_list>
namespace ts2::input_replay {
struct Poll {
    uint16_t buttons;
    uint16_t pad;
    float x;
    float y;
};
struct FramePoll {
    uint32_t frame;
    uint16_t buttons;
    uint16_t pad;
    float x;
    float y;
};
static_assert(sizeof(Poll) == 12, "poll record layout");
static_assert(sizeof(FramePoll) == 16, "frame poll record layout");
inline constexpr char Magic[8] = { 'T', 'S', '2', 'I', 'N', 'P', '2', '\0' };
struct ReplayData {
    bool frame_tagged = false;
    std::vector<Poll> polls;
    std::vector<FramePoll> frames;
};
inline bool valid_axis(float value) {
    return std::isfinite(value) && value >= -1.0f && value <= 1.0f;
}
inline bool decode(const std::vector<uint8_t>& bytes, ReplayData& output, std::string& error) {
    output = {};
    error.clear();
    const size_t prefix_size = std::min<size_t>(bytes.size(), 6);
    const bool has_ts2_prefix = prefix_size != 0 &&
        std::memcmp(bytes.data(), "TS2INP", prefix_size) == 0;
    if (has_ts2_prefix) {
        if (bytes.size() < sizeof(Magic) ||
            std::memcmp(bytes.data(), Magic, sizeof(Magic)) != 0) {
            error = "invalid TS2 input recording header";
            return false;
        }
        const size_t payload_size = bytes.size() - sizeof(Magic);
        if (payload_size == 0 || payload_size % sizeof(FramePoll) != 0) {
            error = "frame-tagged input recording is empty or truncated";
            return false;
        }
        output.frames.reserve(payload_size / sizeof(FramePoll));
        uint32_t previous_frame = 0;
        bool first = true;
        for (size_t offset = sizeof(Magic); offset < bytes.size(); offset += sizeof(FramePoll)) {
            FramePoll record{};
            std::memcpy(&record, bytes.data() + offset, sizeof(record));
            if (!valid_axis(record.x) || !valid_axis(record.y)) {
                error = "frame-tagged input recording contains invalid stick values";
                output = {};
                return false;
            }
            if (!first && record.frame < previous_frame) {
                error = "frame-tagged input recording is not ordered by frame";
                output = {};
                return false;
            }
            previous_frame = record.frame;
            first = false;
            output.frames.push_back(record);
        }
        output.frame_tagged = true;
        return true;
    }
    if (bytes.empty() || bytes.size() % sizeof(Poll) != 0) {
        error = "legacy input recording is empty or truncated";
        return false;
    }
    output.polls.reserve(bytes.size() / sizeof(Poll));
    for (size_t offset = 0; offset < bytes.size(); offset += sizeof(Poll)) {
        Poll record{};
        std::memcpy(&record, bytes.data() + offset, sizeof(record));
        if (!valid_axis(record.x) || !valid_axis(record.y)) {
            error = "legacy input recording contains invalid stick values";
            output = {};
            return false;
        }
        output.polls.push_back(record);
    }
    return true;
}
}
