#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Builds the PS2 core (Play! plus ARMSX3's glue) for iPhone and merges it into ios/build/ps2/libarmsx3_ps2_core.a.
# Usage: bash ios/scripts/build-ps2-core-ios.sh            (from the ARMSX3 checkout root, on a Mac with Xcode)
# Environment: PS2_VULKAN=0 builds OpenGL ES only. JOBS sets the parallel jobs (default: all cores).
# Run it after the PS3 core (collect-ios-archives.sh), because the last step checks the two archives for clashing symbols.
set -euo pipefail

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_DIR="$(cd "${SCRIPTS_DIR}/.." && pwd)"
PS2_DIR="${IOS_DIR}/ps2"
PLAY_DIR="${PS2_DIR}/Play"
BUILD_DIR="${IOS_DIR}/build/ps2"
OUTPUT="${BUILD_DIR}/libarmsx3_ps2_core.a"
MOLTENVK_INCLUDE="${IOS_DIR}/3rdparty/MoltenVK/ios-pkg/MoltenVK/include"
JOBS="${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 8)}"

die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }

[[ "$(uname)" == "Darwin" ]] || die "this builds for iOS and needs a Mac with Xcode."
command -v cmake >/dev/null || die "cmake is missing (brew install cmake)."
[[ -f "${PLAY_DIR}/Source/PS2VM.h" ]] || die "Play! is not in ${PLAY_DIR}. Run the kit's install.sh first."
grep -q "codegen_external_jit_alloc" "${PLAY_DIR}/deps/CodeGen/src/MemoryFunction.cpp" \
	|| die "Play!'s CodeGen is not patched. Run the kit's install.sh again."

GENERATOR="Unix Makefiles"
if command -v ninja >/dev/null; then GENERATOR="Ninja"; fi

VULKAN_ARGS=(-DPS2_WITH_VULKAN=OFF)
if [[ "${PS2_VULKAN:-1}" != "0" ]]; then
	if [[ -f "${MOLTENVK_INCLUDE}/vulkan/vulkan.h" ]]; then
		VULKAN_ARGS=(-DPS2_WITH_VULKAN=ON "-DPS2_MOLTENVK_INCLUDE_DIR=${MOLTENVK_INCLUDE}")
	else
		say "MoltenVK headers not found (run ios/scripts/fetch-moltenvk.sh); building OpenGL ES only."
	fi
fi

say "Configuring the PS2 core"
cmake -S "${PS2_DIR}" -B "${BUILD_DIR}/cmake" -G "${GENERATOR}" \
	-DCMAKE_TOOLCHAIN_FILE="${PLAY_DIR}/deps/Dependencies/cmake-ios/ios.cmake" \
	-DTARGET_IOS=ON \
	-DCMAKE_BUILD_TYPE=Release \
	"${VULKAN_ARGS[@]}"

say "Building the PS2 core"
cmake --build "${BUILD_DIR}/cmake" --target armsx3_ps2 -- -j "${JOBS}"

say "Merging archives"
ARCHIVES=()
while IFS= read -r archive; do ARCHIVES+=("${archive}"); done < <(find "${BUILD_DIR}/cmake" -name "*.a" -type f | sort)
[[ ${#ARCHIVES[@]} -gt 0 ]] || die "the build produced no archives."
for archive in "${ARCHIVES[@]}"; do
	lipo -info "${archive}" 2>/dev/null | grep -q "arm64" || die "${archive} is not arm64."
done
rm -f "${OUTPUT}"
libtool -static -no_warning_for_no_symbols -o "${OUTPUT}" "${ARCHIVES[@]}" 2> "${BUILD_DIR}/libtool.log" || {
	cat "${BUILD_DIR}/libtool.log" >&2
	die "libtool could not merge the archives."
}
say "Wrote ${OUTPUT} from ${#ARCHIVES[@]} archives"

# Both cores carry some of the same libraries (zstd, xxHash, zlib wrappers). The PS3 archive is force-loaded, so a
# PS2 member is only pulled in for a symbol the PS3 side lacks; a clash only matters if such a member also brings
# a symbol the PS3 archive already has. This lists the overlap so a link error can be traced quickly.
PS3_ARCHIVE="$(ls "${IOS_DIR}"/build/ios-*/libarmsx3_ios_core.a 2>/dev/null | head -n1 || true)"
if [[ -n "${PS3_ARCHIVE}" ]]; then
	nm -gU "${OUTPUT}" 2>/dev/null | awk 'NF >= 3 && $2 ~ /[TDSB]/ { print $3 }' | sort -u > "${BUILD_DIR}/ps2-symbols.txt"
	nm -gU "${PS3_ARCHIVE}" 2>/dev/null | awk 'NF >= 3 && $2 ~ /[TDSB]/ { print $3 }' | sort -u > "${BUILD_DIR}/ps3-symbols.txt"
	comm -12 "${BUILD_DIR}/ps2-symbols.txt" "${BUILD_DIR}/ps3-symbols.txt" > "${BUILD_DIR}/shared-symbols.txt"
	COUNT="$(wc -l < "${BUILD_DIR}/shared-symbols.txt" | tr -d ' ')"
	if [[ "${COUNT}" != "0" ]]; then
		say "${COUNT} symbols are defined in both cores; see ${BUILD_DIR}/shared-symbols.txt if the app link reports duplicates."
	else
		say "No symbols overlap with the PS3 core."
	fi
else
	say "PS3 core archive not built yet; skipped the overlap check."
fi
