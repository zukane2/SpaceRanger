#include "librecomp/rsp.hpp"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <vector>

RspExitReason ts2_aspMain(uint8_t*, uint32_t);
RspExitReason ts2_aspMain_scalar(uint8_t*, uint32_t);
static RspUcodeFunc* selected;
static RspUcodeFunc* select_audio(const OSTask*) { return selected; }

int main(int argc, char** argv) {
    if (argc < 3) {
        std::cerr << "Usage: ts2_audio_replay <8MiB-RDRAM-snapshot.bin> <OSTask.bin> [output-directory]\n";
        return 64;
    }
    const std::filesystem::path snapshot_path = argv[1];
    const std::filesystem::path task_path = argv[2];
    const std::filesystem::path output_dir = argc > 3
        ? std::filesystem::path(argv[3])
        : std::filesystem::current_path() / "audio-replay-output";

    std::ifstream input(snapshot_path, std::ios::binary);
    if (!input) {
        std::cerr << "Cannot open RDRAM snapshot: " << snapshot_path.string() << '\n';
        return 2;
    }
    std::vector<uint8_t> normal((std::istreambuf_iterator<char>(input)), {});
    if (input.bad() || normal.size() != 0x800000) {
        std::cerr << "RDRAM snapshot must contain exactly 8 MiB: "
            << normal.size() << " bytes\n";
        return 2;
    }
    std::vector<uint8_t> scalar = normal;

    OSTask task{};
    std::ifstream task_input(task_path, std::ios::binary);
    if (!task_input ||
        !task_input.read(reinterpret_cast<char*>(&task), sizeof(task)) ||
        task_input.peek() != std::ifstream::traits_type::eof()) {
        std::cerr << "OSTask file is missing, truncated, or has trailing data: "
            << task_path.string() << '\n';
        return 3;
    }
    if (task.t.type != 2 || task.t.data_size == 0) {
        std::cerr << "Capture does not describe a non-empty audio task.\n";
        return 3;
    }

    recomp::rsp::constants_init();
    recomp::rsp::set_callbacks({select_audio});
    selected = ts2_aspMain;
    if (!recomp::rsp::run_task(normal.data(), &task)) return 4;
    selected = ts2_aspMain_scalar;
    if (!recomp::rsp::run_task(scalar.data(), &task)) return 5;

    size_t changed = 0;
    for (size_t i = 0; i < normal.size(); ++i) {
        if (normal[i] != scalar[i]) ++changed;
    }
    std::error_code ec;
    std::filesystem::create_directories(output_dir, ec);
    if (ec) {
        std::cerr << "Cannot create output directory: " << ec.message() << '\n';
        return 6;
    }
    const auto simd_path = output_dir / "audio-replay-simd.bin";
    const auto scalar_path = output_dir / "audio-replay-scalar.bin";
    std::ofstream simd_output(simd_path, std::ios::binary | std::ios::trunc);
    std::ofstream scalar_output(scalar_path, std::ios::binary | std::ios::trunc);
    if (!simd_output || !scalar_output) {
        std::cerr << "Cannot create replay output files in: " << output_dir.string() << '\n';
        return 6;
    }
    simd_output.write(reinterpret_cast<const char*>(normal.data()),
        static_cast<std::streamsize>(normal.size()));
    scalar_output.write(reinterpret_cast<const char*>(scalar.data()),
        static_cast<std::streamsize>(scalar.size()));
    simd_output.close();
    scalar_output.close();
    if (!simd_output || !scalar_output) {
        std::cerr << "Failed while writing audio replay outputs.\n";
        return 6;
    }
    std::cout << "SIMD/scalar replay differing bytes: " << changed << '\n';
    std::cout << "SIMD output: " << simd_path.string() << '\n';
    std::cout << "Scalar output: " << scalar_path.string() << '\n';
    return changed ? 1 : 0;
}
