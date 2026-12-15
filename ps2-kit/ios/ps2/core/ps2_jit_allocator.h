// SPDX-License-Identifier: GPL-2.0-only
// JIT memory for Play!'s code generator inside ARMSX3.
//
// On a device ARMSX3 builds one big JIT block with an executable half and a writable alias
// (ios/core/ios_jit_dual_map.h). Play!'s CodeGen would otherwise call vm_protect on its own pages,
// which the newer iOS JIT rules forbid. With CODEGEN_EXTERNAL_JIT_ALLOCATOR set, CodeGen asks this
// allocator instead: it carves chunks from the block's pool 3, the one RPCS3's LLVM uses, and
// sub-allocates Play!'s many small functions from them. Pool 3 is free while a PS2 game runs,
// because no PS3 game can run at the same time.

#pragma once

#include <cstddef>

namespace ps2jit
{
	// Where chunks come from. The default backend uses ARMSX3's dual map; tests install their own.
	struct Backend
	{
		// Returns the executable base of `size` bytes (a multiple of chunk_granularity), or nullptr.
		void* (*carve)(std::size_t size);
		// Gives a chunk back. The allocator has already stopped using it.
		void (*release)(void* base, std::size_t size);
		// Writable alias of an executable address inside a chunk.
		void* (*writable)(void* code);
	};

	constexpr std::size_t chunk_granularity = 16 * 1024;
	constexpr std::size_t chunk_size = 4 * 1024 * 1024;
	constexpr std::size_t function_align = 16;

	// Replaces the backend. Only valid while no PS2 code is alive.
	void set_backend(const Backend& backend);

	// Statistics, for the diagnostics screen and the tests.
	struct Stats
	{
		std::size_t chunks = 0;
		std::size_t bytes_reserved = 0;
		std::size_t live_functions = 0;
		bool unavailable = false; // the backend refused, so CodeGen uses its own allocation
	};
	Stats stats();
}

// The three hooks CodeGen calls (patches/play/0001-codegen-external-jit-allocator.patch).
extern "C" void* codegen_external_jit_alloc(std::size_t size, void** writeAlias);
extern "C" bool codegen_external_jit_free(void* code, std::size_t size);
extern "C" void* codegen_external_jit_writable(void* code);
