# SPDX-License-Identifier: GPL-2.0-only
# The PS2 core for ARMSX3 on iOS: Play!'s emulator, its GL ES and Vulkan renderers, OpenAL sound, and
# the glue in core/. scripts/build-ps2-core-ios.sh configures this with Play!'s iOS toolchain and
# merges every archive into ios/build/ps2/libarmsx3_ps2_core.a, which the app links.
cmake_minimum_required(VERSION 3.18)

set(PLAY_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/Play" CACHE PATH "Play! checkout, patched by install.sh")
set(CMAKE_MODULE_PATH ${PLAY_SOURCE_DIR}/deps/Dependencies/cmake-modules ${CMAKE_MODULE_PATH})
include(Header)

project(armsx3_ps2 C CXX OBJCXX)

if(NOT TARGET_PLATFORM_IOS)
	message(FATAL_ERROR "Configure with Play!'s iOS toolchain and -DTARGET_IOS=ON (scripts/build-ps2-core-ios.sh does).")
endif()

# Same floor as ARMSX3 (ios/project.yml). Play!'s toolchain says 12.2 earlier in the flags; the last one wins.
foreach(lang C CXX OBJCXX)
	set(CMAKE_${lang}_FLAGS "${CMAKE_${lang}_FLAGS} -mios-version-min=17.4")
endforeach()

# Play!'s optional features that need services ARMSX3 does not ship.
set(ENABLE_AMAZON_S3 OFF CACHE BOOL "" FORCE)

option(PS2_WITH_VULKAN "Build Play!'s Vulkan renderer against ARMSX3's MoltenVK" ON)
set(PS2_MOLTENVK_INCLUDE_DIR "" CACHE PATH "MoltenVK include folder (ios/3rdparty/MoltenVK/ios-pkg/MoltenVK/include)")

if(PS2_WITH_VULKAN)
	if(NOT EXISTS "${PS2_MOLTENVK_INCLUDE_DIR}/vulkan/vulkan.h")
		message(WARNING "No Vulkan headers in '${PS2_MOLTENVK_INCLUDE_DIR}'; building the PS2 core with OpenGL ES only.")
		set(PS2_WITH_VULKAN OFF)
	else()
		# FindVulkan needs a library too; ARMSX3 links MoltenVK statically itself, so any existing file does.
		set(Vulkan_INCLUDE_DIR "${PS2_MOLTENVK_INCLUDE_DIR}" CACHE PATH "" FORCE)
		set(Vulkan_LIBRARY "${PS2_MOLTENVK_INCLUDE_DIR}/vulkan/vulkan.h" CACHE FILEPATH "" FORCE)
	endif()
endif()

# Play!'s core, with CodeGen taking its JIT memory from ARMSX3 (patches/play/0001).
add_subdirectory(${PLAY_SOURCE_DIR}/Source ${CMAKE_CURRENT_BINARY_DIR}/PlayCore)
# PUBLIC on purpose: MemoryFunction.h gains a member under this define, so every user needs the same layout.
target_compile_definitions(CodeGen PUBLIC CODEGEN_EXTERNAL_JIT_ALLOCATOR=1)

add_subdirectory(${PLAY_SOURCE_DIR}/Source/gs/GSH_OpenGL ${CMAKE_CURRENT_BINARY_DIR}/gs/GSH_OpenGL)
add_subdirectory(${PLAY_SOURCE_DIR}/Source/sound/SH_OpenAL ${CMAKE_CURRENT_BINARY_DIR}/SH_OpenAL)

set(PS2_SOURCES
	core/ps2_session.cpp
	core/ps2_session.h
	core/ps2_jit_allocator.cpp
	core/ps2_jit_allocator.h
	core/Ps2Bridge.mm
	${PLAY_SOURCE_DIR}/Source/ui_ios/GSH_OpenGLiOS.cpp
)
set(PS2_LIBS PlayCore gsh_opengl sh_openal)
set(PS2_DEFINITIONS PS2_JIT_USE_ARMSX3_DUAL_MAP=1)

if(PS2_WITH_VULKAN)
	add_subdirectory(${PLAY_SOURCE_DIR}/Source/gs/GSH_Vulkan ${CMAKE_CURRENT_BINARY_DIR}/gs/GSH_Vulkan)
	# patches/play/0003: find vkGetInstanceProcAddr in the app, where ARMSX3 links MoltenVK.
	target_compile_definitions(Framework_Vulkan PRIVATE FRAMEWORK_VULKAN_STATIC_MOLTENVK=1)
	list(APPEND PS2_SOURCES ${PLAY_SOURCE_DIR}/Source/ui_ios/GSH_VulkaniOS.cpp)
	list(APPEND PS2_LIBS gsh_vulkan)
	list(APPEND PS2_DEFINITIONS HAS_GSH_VULKAN=1)
endif()

# Play!'s iOS renderers are Objective-C++ in .cpp files.
set_source_files_properties(
	${PLAY_SOURCE_DIR}/Source/ui_ios/GSH_OpenGLiOS.cpp
	${PLAY_SOURCE_DIR}/Source/ui_ios/GSH_VulkaniOS.cpp
	PROPERTIES LANGUAGE OBJCXX
)

add_library(armsx3_ps2 STATIC ${PS2_SOURCES})
target_compile_definitions(armsx3_ps2 PRIVATE ${PS2_DEFINITIONS})
target_include_directories(armsx3_ps2 PRIVATE
	core
	${CMAKE_CURRENT_SOURCE_DIR}/../app/PS2
	${PLAY_SOURCE_DIR}/Source
)
target_compile_options(armsx3_ps2 PRIVATE $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
target_link_libraries(armsx3_ps2 PUBLIC ${PS2_LIBS})

# Tells the merge script which renderers went in.
file(WRITE ${CMAKE_CURRENT_BINARY_DIR}/ps2-features.txt "vulkan=${PS2_WITH_VULKAN}\n")
