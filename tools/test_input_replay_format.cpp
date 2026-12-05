#include "ts2_input_replay_format.hpp"
#include <cstdio>
#include <initializer_list>
#include <cstring>
#include <limits>
#include <vector>
using namespace ts2::input_replay;
namespace {
int failures = 0;
void check(bool condition, const char* name) {
    if (!condition) {
        std::fprintf(stderr, "FAIL: %s\n", name);
        ++failures;
    }
}
template <typename T>
void append(std::vector<uint8_t>& bytes, const T& value) {
    const auto* first = reinterpret_cast<const uint8_t*>(&value);
    bytes.insert(bytes.end(), first, first + sizeof(T));
}
std::vector<uint8_t> tagged(std::initializer_list<FramePoll> records) {
    std::vector<uint8_t> bytes(Magic, Magic + sizeof(Magic));
    for (const auto& record : records) append(bytes, record);
    return bytes;
}
}
int main() {
    ReplayData decoded;
    std::string error;
    auto valid = tagged({{0, 1, 0, 0.25f, -0.5f}, {0, 2, 0, 1.0f, 0.0f}, {4, 0, 0, 0.0f, 0.0f}});
    check(decode(valid, decoded, error), "valid frame-tagged recording");
    check(decoded.frame_tagged && decoded.frames.size() == 3 && decoded.frames[2].frame == 4,
        "frame-tagged records preserved");
    auto empty = std::vector<uint8_t>(Magic, Magic + sizeof(Magic));
    check(!decode(empty, decoded, error), "empty frame-tagged recording rejected");
    auto truncated = valid;
    truncated.pop_back();
    check(!decode(truncated, decoded, error), "truncated frame-tagged recording rejected");
    auto unordered = tagged({{5, 1, 0, 0.0f, 0.0f}, {4, 1, 0, 0.0f, 0.0f}});
    check(!decode(unordered, decoded, error), "out-of-order frame records rejected");
    auto invalid_axis = tagged({{0, 1, 0, std::numeric_limits<float>::quiet_NaN(), 0.0f}});
    check(!decode(invalid_axis, decoded, error), "NaN stick value rejected");
    auto out_of_range = tagged({{0, 1, 0, 1.5f, 0.0f}});
    check(!decode(out_of_range, decoded, error), "out-of-range stick value rejected");
    Poll legacy_record{3, 0, -1.0f, 0.75f};
    std::vector<uint8_t> legacy;
    append(legacy, legacy_record);
    check(decode(legacy, decoded, error), "valid legacy recording");
    check(!decoded.frame_tagged && decoded.polls.size() == 1 && decoded.polls[0].buttons == 3,
        "legacy record preserved");
    legacy.push_back(0);
    check(!decode(legacy, decoded, error), "truncated legacy recording rejected");
    std::vector<uint8_t> bad_version(Magic, Magic + sizeof(Magic));
    bad_version[6] = '3';
    bad_version.insert(bad_version.end(), sizeof(FramePoll), 0);
    check(!decode(bad_version, decoded, error), "unknown TS2 format version rejected");
    std::vector<uint8_t> partial_magic{'T', 'S', '2', 'I', 'N'};
    check(!decode(partial_magic, decoded, error), "truncated TS2 format prefix rejected");
    if (failures == 0) std::puts("PASS: input replay format validation");
    return failures == 0 ? 0 : 1;
}
