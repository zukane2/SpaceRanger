cmake_minimum_required(VERSION 3.20)
project(SpaceRangerPortableTests LANGUAGES CXX)
enable_testing()
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
add_executable(ts2_input_replay_format_check
    ../test_input_replay_format.cpp
)
target_include_directories(ts2_input_replay_format_check PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}/../../include"
)
add_test(NAME ts2_input_replay_format_check COMMAND ts2_input_replay_format_check)
