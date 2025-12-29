# android/app/src/main/cpp/CMakeLists.txt
cmake_minimum_required(VERSION 3.10)

project(native_launcher)

# Set C++ standard
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Add the native launcher library
add_library(
    native_launcher
    SHARED
    native_launcher.cpp
)

# Find and link required libraries
find_library(log-lib log)
find_library(android-lib android)

target_link_libraries(
    native_launcher
    ${log-lib}
    ${android-lib}
    dl
)