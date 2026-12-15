// SPDX-License-Identifier: GPL-2.0-only
// See ps2_jit_allocator.h.

#include "ps2_jit_allocator.h"

#include <algorithm>
#include <cstdint>
#include <iterator>
#include <map>
#include <mutex>

#if defined(PS2_JIT_USE_ARMSX3_DUAL_MAP)
// Declared here rather than included, so this file builds without RPCS3's include tree.
// The declarations must match ios/core/ios_jit_dual_map.h exactly (usz is std::size_t there).
namespace utils
{
	enum class jit_pool
	{
		asmjit_arena,
		jit_memory,
		llvm_code,
	};

	void* jit_dual_map_carve(jit_pool pool, std::size_t size) noexcept;
	void jit_dual_map_release(jit_pool pool, void* unit) noexcept;
	bool jit_dual_map_decommit(void* p, std::size_t size) noexcept;
	bool jit_dual_map_commit(void* p, std::size_t size, bool executable) noexcept;
	extern std::ptrdiff_t g_code_rw_offset;
}

namespace
{
	void* armsx3_carve(std::size_t size)
	{
		void* base = utils::jit_dual_map_carve(utils::jit_pool::llvm_code, size);
		if(base != nullptr)
		{
			// Inside the block this only checks the access the pages already have; it never calls mprotect.
			utils::jit_dual_map_commit(base, size, true);
		}
		return base;
	}

	void armsx3_release(void* base, std::size_t size)
	{
		// Decommit first, so the next owner of the unit never runs stale PS2 code.
		utils::jit_dual_map_decommit(base, size);
		utils::jit_dual_map_release(utils::jit_pool::llvm_code, base);
	}

	void* armsx3_writable(void* code)
	{
		return static_cast<unsigned char*>(code) + utils::g_code_rw_offset;
	}

	constexpr ps2jit::Backend default_backend{armsx3_carve, armsx3_release, armsx3_writable};
}
#else
namespace
{
	// Without ARMSX3 there is no block: CodeGen keeps its own allocation.
	void* no_carve(std::size_t) { return nullptr; }
	void no_release(void*, std::size_t) {}
	void* identity(void* code) { return code; }
	constexpr ps2jit::Backend default_backend{no_carve, no_release, identity};
}
#endif

namespace
{
	struct Chunk
	{
		unsigned char* base = nullptr;
		std::size_t size = 0;
		std::size_t used = 0;
		std::size_t live = 0;
	};

	struct Allocator
	{
		std::mutex mutex;
		ps2jit::Backend backend = default_backend;
		// Keyed by base address so a function's chunk is found with upper_bound.
		std::map<std::uintptr_t, Chunk> chunks;
		std::uintptr_t current = 0; // key of the chunk new functions go into, 0 when none
		bool unavailable = false;

		static std::size_t round_up(std::size_t value, std::size_t align)
		{
			return (value + align - 1) / align * align;
		}

		Chunk* chunk_of(const void* code)
		{
			const auto address = reinterpret_cast<std::uintptr_t>(code);
			auto it = chunks.upper_bound(address);
			if(it == chunks.begin()) return nullptr;
			--it;
			Chunk& chunk = it->second;
			if(address >= it->first + chunk.size) return nullptr;
			return &chunk;
		}

		Chunk* new_chunk(std::size_t need)
		{
			const std::size_t size = round_up(std::max(need, ps2jit::chunk_size), ps2jit::chunk_granularity);
			void* base = backend.carve(size);
			if(base == nullptr) return nullptr;
			Chunk chunk;
			chunk.base = static_cast<unsigned char*>(base);
			chunk.size = size;
			const auto key = reinterpret_cast<std::uintptr_t>(base);
			auto [it, inserted] = chunks.emplace(key, chunk);
			(void)inserted;
			return &it->second;
		}

		void retire_if_empty(std::uintptr_t key)
		{
			auto it = chunks.find(key);
			if(it == chunks.end()) return;
			if(it->second.live != 0 || key == current) return;
			backend.release(it->second.base, it->second.size);
			chunks.erase(it);
		}

		void* alloc(std::size_t size, void** writeAlias)
		{
			std::lock_guard lock(mutex);
			if(unavailable) return nullptr;
			const std::size_t need = round_up(std::max<std::size_t>(size, 1), ps2jit::function_align);

			Chunk* chunk = nullptr;
			if(current != 0)
			{
				Chunk& open = chunks.at(current);
				if(open.used + need <= open.size) chunk = &open;
			}
			if(chunk == nullptr)
			{
				Chunk* fresh = new_chunk(need);
				if(fresh == nullptr)
				{
					// Only the very first refusal means the mechanism is off; later ones mean the pool is full,
					// and CodeGen falling back to vm_protect there would crash, so report it the same way and
					// let CodeGen's own path try. On a device with the dual map that path cannot succeed either.
					if(chunks.empty()) unavailable = true;
					return nullptr;
				}
				const std::uintptr_t previous = current;
				current = reinterpret_cast<std::uintptr_t>(fresh->base);
				if(previous != 0) retire_if_empty(previous);
				chunk = fresh;
			}

			unsigned char* code = chunk->base + chunk->used;
			chunk->used += need;
			chunk->live += 1;
			*writeAlias = backend.writable(code);
			return code;
		}

		bool free(void* code)
		{
			std::lock_guard lock(mutex);
			Chunk* chunk = chunk_of(code);
			if(chunk == nullptr) return false;
			if(chunk->live > 0) chunk->live -= 1;
			retire_if_empty(reinterpret_cast<std::uintptr_t>(chunk->base));
			return true;
		}

		void* writable(void* code)
		{
			std::lock_guard lock(mutex);
			return chunk_of(code) != nullptr ? backend.writable(code) : code;
		}
	};

	Allocator& allocator()
	{
		static Allocator instance;
		return instance;
	}
}

void ps2jit::set_backend(const Backend& backend)
{
	auto& a = allocator();
	std::lock_guard lock(a.mutex);
	for(auto& [key, chunk] : a.chunks)
	{
		a.backend.release(chunk.base, chunk.size);
	}
	a.chunks.clear();
	a.current = 0;
	a.unavailable = false;
	a.backend = backend;
}

ps2jit::Stats ps2jit::stats()
{
	auto& a = allocator();
	std::lock_guard lock(a.mutex);
	Stats s;
	s.chunks = a.chunks.size();
	for(const auto& [key, chunk] : a.chunks)
	{
		s.bytes_reserved += chunk.size;
		s.live_functions += chunk.live;
	}
	s.unavailable = a.unavailable;
	return s;
}

extern "C" void* codegen_external_jit_alloc(std::size_t size, void** writeAlias)
{
	return allocator().alloc(size, writeAlias);
}

extern "C" bool codegen_external_jit_free(void* code, std::size_t)
{
	return allocator().free(code);
}

extern "C" void* codegen_external_jit_writable(void* code)
{
	return allocator().writable(code);
}
