// SPDX-License-Identifier: GPL-2.0-only
// See ps2_session.h. The boot sequence follows Play!'s own iOS EmulatorViewController.

#include "ps2_session.h"

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <exception>
#include <system_error>

#include "AppConfig.h"
#include "DiskUtils.h"
#include "PathUtils.h"
#include "PH_Generic.h"
#include "PS2VM.h"
#include "PS2VM_Preferences.h"
#include "StdStream.h"
#include "ee/PS2OS.h"

namespace
{
	std::mutex g_dataMutex;
	std::string g_dataDirectory;

	std::string lower_extension(const std::string& path)
	{
		auto extension = fs::path(path).extension().string();
		std::transform(extension.begin(), extension.end(), extension.begin(),
		               [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
		return extension;
	}

	// A little-endian 32-bit ELF for MIPS, which is what PS2 executables are.
	bool is_ps2_elf(const std::string& path)
	{
		if(lower_extension(path) != ".elf") return false;
		FILE* file = std::fopen(path.c_str(), "rb");
		if(file == nullptr) return false;
		unsigned char header[20] = {};
		const size_t read = std::fread(header, 1, sizeof(header), file);
		std::fclose(file);
		if(read != sizeof(header)) return false;
		const bool magic = header[0] == 0x7F && header[1] == 'E' && header[2] == 'L' && header[3] == 'F';
		const bool elf32 = header[4] == 1;
		const bool little = header[5] == 1;
		const unsigned machine = header[18] | (header[19] << 8);
		return magic && elf32 && little && machine == 8; // EM_MIPS
	}
}

// Play! asks every host for this; ARMSX3 keeps PS2 data in its own folder.
fs::path CAppConfig::GetBasePath() const
{
	static const auto basePath = []() {
		fs::path result;
		{
			std::lock_guard lock(g_dataMutex);
			result = g_dataDirectory.empty() ? Framework::PathUtils::GetPersonalDataPath() / "ps2" / "data"
			                                 : fs::path(g_dataDirectory);
		}
		Framework::PathUtils::EnsurePathExists(result);
		return result;
	}();
	return basePath;
}

void ps2::set_data_directory(const std::string& path)
{
	std::lock_guard lock(g_dataMutex);
	g_dataDirectory = path;
}

std::string ps2::data_directory()
{
	return CAppConfig::GetInstance().GetBasePath().string();
}

bool ps2::is_supported_image(const std::string& path)
{
	const auto& extensions = DiskUtils::GetSupportedExtensions();
	return extensions.count(lower_extension(path)) != 0;
}

std::string ps2::disc_id(const std::string& path)
{
	if(!is_supported_image(path)) return {};
	try
	{
		std::string id;
		if(DiskUtils::TryGetDiskId(fs::path(path), &id)) return id;
	}
	catch(const std::exception&)
	{
	}
	return {};
}

bool ps2::is_bootable(const std::string& path)
{
	if(is_ps2_elf(path)) return true;
	// A PS3 or PS1 ISO has no BOOT2 line, so this also keeps the PS3 library's discs out.
	return !disc_id(path).empty();
}

ps2::Session& ps2::Session::shared()
{
	static Session session;
	return session;
}

ps2::BootResult ps2::Session::boot(const Options& options, std::string* error)
{
	std::lock_guard lock(m_mutex);
	if(m_vm) return BootResult::already_running;

	std::error_code ec;
	if(!fs::exists(fs::path(options.path), ec)) return BootResult::file_missing;
	const bool elf = is_ps2_elf(options.path);
	if(!elf && disc_id(options.path).empty()) return BootResult::not_bootable;

	try
	{
		m_vm = std::make_unique<CPS2VM>();
		m_vm->Initialize();
		m_vm->CreateGSHandler(options.gs);
		m_vm->CreatePadHandler(CPH_Generic::GetFactoryFunction());
		if(options.sound) m_vm->CreateSoundHandler(options.sound);

		m_frames = 0;
		m_frameConnection = m_vm->GetGSHandler()->OnNewFrame.Connect([this](uint32) { m_frames.fetch_add(1, std::memory_order_relaxed); });

		m_vm->Pause();
		m_vm->Reset();
		if(elf)
		{
			m_vm->m_ee->m_os->BootFromFile(fs::path(options.path));
		}
		else
		{
			CAppConfig::GetInstance().SetPreferencePath(PREF_PS2_CDROM0_PATH, fs::path(options.path));
			m_vm->Reset();
			m_vm->m_ee->m_os->BootFromCDROM();
		}
		m_path = options.path;
		m_vm->Resume();
		return BootResult::ok;
	}
	catch(const std::exception& exception)
	{
		if(error) *error = exception.what();
		destroy_locked();
		return BootResult::failed;
	}
}

void ps2::Session::destroy_locked()
{
	if(!m_vm) return;
	m_frameConnection.reset();
	m_vm->Pause();
	m_vm->Destroy();
	m_vm.reset();
	m_path.clear();
}

void ps2::Session::stop()
{
	std::lock_guard lock(m_mutex);
	destroy_locked();
}

void ps2::Session::pause()
{
	std::lock_guard lock(m_mutex);
	if(m_vm) m_vm->Pause();
}

void ps2::Session::resume()
{
	std::lock_guard lock(m_mutex);
	if(m_vm) m_vm->Resume();
}

bool ps2::Session::running() const
{
	std::lock_guard lock(m_mutex);
	return m_vm != nullptr;
}

bool ps2::Session::paused() const
{
	std::lock_guard lock(m_mutex);
	return m_vm && m_vm->GetStatus() == CVirtualMachine::PAUSED;
}

void ps2::Session::set_button(int button, bool pressed)
{
	std::lock_guard lock(m_mutex);
	auto vm = m_vm.get();
	if(!vm) return;
	if(button < 0 || button >= PS2::CControllerInfo::MAX_BUTTONS) return;
	if(auto pad = static_cast<CPH_Generic*>(vm->GetPadHandler()))
	{
		pad->SetButtonState(button, pressed);
	}
}

void ps2::Session::set_axis(int axis, float value)
{
	std::lock_guard lock(m_mutex);
	auto vm = m_vm.get();
	if(!vm) return;
	if(!PS2::CControllerInfo::IsAxis(static_cast<PS2::CControllerInfo::BUTTON>(axis))) return;
	if(auto pad = static_cast<CPH_Generic*>(vm->GetPadHandler()))
	{
		pad->SetAxisState(axis, std::clamp(value, -1.0f, 1.0f));
	}
}

bool ps2::Session::save_state(int slot)
{
	std::lock_guard lock(m_mutex);
	if(!m_vm || slot < 0) return false;
	try
	{
		auto path = m_vm->GenerateStatePath(static_cast<unsigned int>(slot));
		Framework::PathUtils::EnsurePathExists(path.parent_path());
		return m_vm->SaveState(path).get();
	}
	catch(const std::exception&)
	{
		return false;
	}
}

bool ps2::Session::load_state(int slot)
{
	std::lock_guard lock(m_mutex);
	if(!m_vm || slot < 0) return false;
	try
	{
		auto path = m_vm->GenerateStatePath(static_cast<unsigned int>(slot));
		std::error_code ec;
		if(!fs::exists(path, ec)) return false;
		return m_vm->LoadState(path).get();
	}
	catch(const std::exception&)
	{
		return false;
	}
}

bool ps2::Session::has_state(int slot) const
{
	std::lock_guard lock(m_mutex);
	if(!m_vm || slot < 0) return false;
	std::error_code ec;
	return fs::exists(m_vm->GenerateStatePath(static_cast<unsigned int>(slot)), ec);
}

uint32_t ps2::Session::take_frame_count()
{
	return m_frames.exchange(0, std::memory_order_relaxed);
}

std::string ps2::Session::current_path() const
{
	std::lock_guard lock(m_mutex);
	return m_path;
}
