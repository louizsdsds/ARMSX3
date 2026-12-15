# Desktop test of the PS2 core glue: builds Play!'s core with the CodeGen patch, the session and the
# JIT allocator, and runs them headless with Play!'s null GS. It needs no Apple SDK.
#   cmake -S tests -B build-tests -G Ninja -DPLAY_SOURCE_DIR=/path/to/Play   (in ARMSX3: -S ios/ps2/tests)
#   cmake --build build-tests && ./build-tests/ps2_core_test
cmake_minimum_required(VERSION 3.18)

set(PLAY_SOURCE_DIR "" CACHE PATH "Play! checkout with patches/play applied")
# Play!'s Header module picks the platform, and only does so for the top-level project.
set(CMAKE_MODULE_PATH ${PLAY_SOURCE_DIR}/deps/Dependencies/cmake-modules ${CMAKE_MODULE_PATH})
include(Header)

project(ps2_core_tests CXX C)
set(ENABLE_AMAZON_S3 OFF CACHE BOOL "" FORCE)

add_subdirectory(${PLAY_SOURCE_DIR}/Source ${CMAKE_CURRENT_BINARY_DIR}/PlayCore)
# PUBLIC: MemoryFunction.h has a member under this define, so every user must see the same layout.
target_compile_definitions(CodeGen PUBLIC CODEGEN_EXTERNAL_JIT_ALLOCATOR=1)

# The kit keeps core/ at ios/ps2/core; an installed ARMSX3 has the tests beside it in ios/ps2/tests.
if(EXISTS ${CMAKE_CURRENT_SOURCE_DIR}/../core/ps2_session.cpp)
	set(PS2_CORE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../core)
else()
	set(PS2_CORE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../ios/ps2/core)
endif()

add_library(ps2_core STATIC
	${PS2_CORE_DIR}/ps2_session.cpp
	${PS2_CORE_DIR}/ps2_jit_allocator.cpp
)
target_include_directories(ps2_core PUBLIC ${PS2_CORE_DIR} ${PLAY_SOURCE_DIR}/Source)
target_link_libraries(ps2_core PUBLIC PlayCore)

add_executable(ps2_core_test ps2_core_test.cpp)
target_link_libraries(ps2_core_test PRIVATE ps2_core)
