// SPDX-License-Identifier: GPL-2.0-only
// Headless test of the PS2 core glue on Linux.
//
// The JIT backend here imitates ARMSX3's dual map on a device: every chunk is mapped twice from one
// memfd, read+execute at one address and read+write at another. Executable pages are never writable,
// so if Play! wrote generated code anywhere but through the alias, the test would crash with SIGSEGV.
//
// Usage: ps2_core_test <work dir> [iso with SYSTEM.CNF] [non-PS2 iso]

#include <sys/mman.h>
#include <unistd.h>

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "gs/GSH_Null.h"
#include "PS2VM.h"
#include "ps2_jit_allocator.h"
#include "ps2_session.h"

namespace
{
	int g_failures = 0;

	void check(bool condition, const char* what)
	{
		std::printf("%s %s\n", condition ? "PASS" : "FAIL", what);
		if(!condition) g_failures++;
	}

	struct DualChunk
	{
		unsigned char* rx;
		unsigned char* rw;
		size_t size;
	};
	std::mutex g_chunkMutex;
	std::map<uintptr_t, DualChunk> g_chunks;
	size_t g_carves = 0;
	size_t g_releases = 0;

	void* dual_carve(size_t size)
	{
		int fd = memfd_create("ps2jit", 0);
		if(fd < 0) return nullptr;
		if(ftruncate(fd, static_cast<off_t>(size)) != 0) return nullptr;
		void* rx = mmap(nullptr, size, PROT_READ | PROT_EXEC, MAP_SHARED, fd, 0);
		void* rw = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
		close(fd);
		if(rx == MAP_FAILED || rw == MAP_FAILED) return nullptr;
		std::lock_guard lock(g_chunkMutex);
		g_chunks[reinterpret_cast<uintptr_t>(rx)] = {static_cast<unsigned char*>(rx), static_cast<unsigned char*>(rw), size};
		g_carves++;
		return rx;
	}

	void dual_release(void* base, size_t size)
	{
		std::lock_guard lock(g_chunkMutex);
		auto it = g_chunks.find(reinterpret_cast<uintptr_t>(base));
		if(it == g_chunks.end()) return;
		munmap(it->second.rx, size);
		munmap(it->second.rw, size);
		g_chunks.erase(it);
		g_releases++;
	}

	void* dual_writable(void* code)
	{
		// PS2_TEST_BROKEN_ALIAS=1 hands back the read+execute address, to show the test catches a write there.
		static const bool broken = std::getenv("PS2_TEST_BROKEN_ALIAS") != nullptr;
		if(broken) return code;
		std::lock_guard lock(g_chunkMutex);
		auto address = reinterpret_cast<uintptr_t>(code);
		auto it = g_chunks.upper_bound(address);
		--it;
		return it->second.rw + (address - it->first);
	}

	void put32(std::vector<uint8_t>& out, size_t at, uint32_t v)
	{
		for(int i = 0; i < 4; i++) out[at + i] = static_cast<uint8_t>(v >> (i * 8));
	}
	void put16(std::vector<uint8_t>& out, size_t at, uint16_t v)
	{
		out[at] = static_cast<uint8_t>(v);
		out[at + 1] = static_cast<uint8_t>(v >> 8);
	}

	// Two blocks that jump to each other forever, so the JIT compiles them and then links them:
	//   0x100000: addiu t0,t0,1 ; j 0x100100 ; nop
	//   0x100100: addiu t1,t1,1 ; j 0x100000 ; nop
	std::string write_test_elf(const std::string& dir)
	{
		const uint32_t base = 0x00100000;
		const size_t headerSize = 52 + 32;
		const size_t codeSize = 0x200;
		std::vector<uint8_t> elf(headerSize + codeSize, 0);
		elf[0] = 0x7F; elf[1] = 'E'; elf[2] = 'L'; elf[3] = 'F';
		elf[4] = 1; elf[5] = 1; elf[6] = 1;
		put16(elf, 16, 2);           // ET_EXEC
		put16(elf, 18, 8);           // EM_MIPS
		put32(elf, 20, 1);           // version
		put32(elf, 24, base);        // entry
		put32(elf, 28, 52);          // phoff
		put32(elf, 32, 0);           // shoff
		put16(elf, 40, 52);          // ehsize
		put16(elf, 42, 32);          // phentsize
		put16(elf, 44, 1);           // phnum
		put16(elf, 46, 40);          // shentsize
		const size_t ph = 52;
		put32(elf, ph + 0, 1);       // PT_LOAD
		put32(elf, ph + 4, headerSize);
		put32(elf, ph + 8, base);
		put32(elf, ph + 12, base);
		put32(elf, ph + 16, codeSize);
		put32(elf, ph + 20, codeSize);
		put32(elf, ph + 24, 7);
		put32(elf, ph + 28, 0x10);
		const size_t code = headerSize;
		put32(elf, code + 0x000, 0x25080001); // addiu t0,t0,1
		put32(elf, code + 0x004, 0x08040040); // j 0x100100
		put32(elf, code + 0x008, 0x00000000);
		put32(elf, code + 0x100, 0x25290001); // addiu t1,t1,1
		put32(elf, code + 0x104, 0x08040000); // j 0x100000
		put32(elf, code + 0x108, 0x00000000);
		const std::string path = dir + "/loop.elf";
		std::ofstream(path, std::ios::binary).write(reinterpret_cast<const char*>(elf.data()), elf.size());
		return path;
	}

	uint32_t gpr(CPS2VM* vm, int index)
	{
		return vm->m_ee->m_EE.m_State.nGPR[index].nV[0];
	}
}

int main(int argc, char** argv)
{
	if(argc < 2)
	{
		std::fprintf(stderr, "usage: %s <work dir> [ps2 iso] [other iso]\n", argv[0]);
		return 2;
	}
	const std::string work = argv[1];
	ps2::set_data_directory(work + "/data");
	ps2jit::set_backend({dual_carve, dual_release, dual_writable});

	// Disc detection.
	if(argc >= 3)
	{
		check(ps2::is_supported_image(argv[2]), "a .iso is a supported image");
		const auto id = ps2::disc_id(argv[2]);
		std::printf("     disc id: '%s'\n", id.c_str());
		check(id == "SLUS-20062", "the disc id comes from BOOT2 in SYSTEM.CNF");
		check(ps2::is_bootable(argv[2]), "the PS2 disc is bootable");
	}
	if(argc >= 4)
	{
		check(ps2::disc_id(argv[3]).empty(), "an ISO without SYSTEM.CNF has no PS2 id");
		check(!ps2::is_bootable(argv[3]), "an ISO without SYSTEM.CNF is not bootable");
	}
	check(!ps2::is_supported_image(work + "/game.txt"), "a .txt is not an image");

	const auto elfPath = write_test_elf(work);
	check(ps2::is_bootable(elfPath), "the MIPS ELF is bootable");

	auto& session = ps2::Session::shared();
	check(session.boot({work + "/missing.iso", CGSH_Null::GetFactoryFunction(), {}}) == ps2::BootResult::file_missing,
	      "a missing file is reported");

	std::string error;
	const auto result = session.boot({elfPath, CGSH_Null::GetFactoryFunction(), {}}, &error);
	check(result == ps2::BootResult::ok, "the ELF boots");
	if(result != ps2::BootResult::ok)
	{
		std::printf("     error: %s\n", error.c_str());
		return 1;
	}
	check(session.boot({elfPath, CGSH_Null::GetFactoryFunction(), {}}) == ps2::BootResult::already_running,
	      "a second boot is refused while one runs");

	std::this_thread::sleep_for(std::chrono::milliseconds(1500));
	session.pause();
	const uint32_t t0 = gpr(session.vm(), 8);
	const uint32_t t1 = gpr(session.vm(), 9);
	std::printf("     t0=%u t1=%u\n", t0, t1);
	check(t0 > 1000 && t1 > 1000, "the JIT ran both blocks many times");
	check(t0 - t1 <= 1, "the two linked blocks alternate");

	const auto stats = ps2jit::stats();
	std::printf("     jit chunks=%zu reserved=%zu KiB live functions=%zu carves=%zu\n",
	            stats.chunks, stats.bytes_reserved / 1024, stats.live_functions, g_carves);
	check(!stats.unavailable && stats.chunks >= 1 && stats.live_functions >= 2,
	      "generated code lives in the dual-mapped chunks");

	check(session.save_state(1), "save state to slot 1");
	check(session.has_state(1), "slot 1 has a state");
	session.resume();
	std::this_thread::sleep_for(std::chrono::milliseconds(300));
	session.pause();
	const uint32_t later = gpr(session.vm(), 8);
	check(later > t0, "the game kept running after the save");
	check(session.load_state(1), "load state from slot 1");
	const uint32_t restored = gpr(session.vm(), 8);
	std::printf("     t0 after load=%u (saved %u, later %u)\n", restored, t0, later);
	check(restored == t0, "loading restores the saved registers");

	session.set_button(13, true); // CROSS
	session.set_axis(0, 2.0f);    // clamped
	session.set_axis(13, 0.5f);   // not an axis, ignored
	check(true, "pad input does not crash");

	session.resume();
	std::this_thread::sleep_for(std::chrono::milliseconds(200));
	session.stop();
	check(!session.running(), "stop ends the session");
	const auto after = ps2jit::stats();
	std::printf("     after stop: chunks=%zu live=%zu releases=%zu\n", after.chunks, after.live_functions, g_releases);
	check(after.live_functions == 0, "every generated function was freed");

	// A second game in the same process, as when the player picks another title.
	check(session.boot({elfPath, CGSH_Null::GetFactoryFunction(), {}}) == ps2::BootResult::ok, "a second boot after stop");
	std::this_thread::sleep_for(std::chrono::milliseconds(300));
	session.pause();
	check(gpr(session.vm(), 8) > 100, "the second boot runs too");
	session.stop();

	std::printf("%s: %d failure(s)\n", g_failures ? "FAILED" : "OK", g_failures);
	return g_failures ? 1 : 0;
}
