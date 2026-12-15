// SPDX-License-Identifier: GPL-2.0-only
// One PS2 game at a time, run by Play!'s CPS2VM. Platform free: the iOS bridge passes in the
// GS (video) and sound handlers, and the tests pass in Play!'s null GS.

#pragma once

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>

#include "gs/GSHandler.h"
#include "sound/SoundHandler.h"

class CPS2VM;

namespace ps2
{
	// Where Play! keeps its config, memory cards and save states. Call before anything else.
	void set_data_directory(const std::string& path);
	std::string data_directory();

	// Disc images Play! opens, lower case with the dot.
	bool is_supported_image(const std::string& path);
	// True for a PS2 disc image or a PS2 ELF that Play! can boot.
	bool is_bootable(const std::string& path);
	// The disc's serial from SYSTEM.CNF, such as SLUS-20062; empty when it has none or is not a PS2 disc.
	std::string disc_id(const std::string& path);

	enum class BootResult : int
	{
		ok = 0,
		already_running = 1,
		file_missing = 2,
		not_bootable = 3,
		failed = 4,
	};

	class Session
	{
	public:
		struct Options
		{
			std::string path;
			CGSHandler::FactoryFunction gs;
			CSoundHandler::FactoryFunction sound; // empty for no audio
		};

		static Session& shared();

		BootResult boot(const Options& options, std::string* error = nullptr);
		void stop();
		void pause();
		void resume();

		bool running() const;
		bool paused() const;

		// Indices are PS2::CControllerInfo::BUTTON. Axes take -1…1, buttons true while held.
		void set_button(int button, bool pressed);
		void set_axis(int axis, float value);

		bool save_state(int slot);
		bool load_state(int slot);
		bool has_state(int slot) const;

		// Frames the GS presented since the last call; call once a second for frames per second.
		uint32_t take_frame_count();

		std::string current_path() const;

		// Direct access for the tests.
		CPS2VM* vm() { return m_vm.get(); }

	private:
		Session() = default;
		void destroy_locked();

		mutable std::recursive_mutex m_mutex;
		std::unique_ptr<CPS2VM> m_vm;
		std::string m_path;
		std::atomic<uint32_t> m_frames{0};
		std::shared_ptr<void> m_frameConnection;
	};
}
