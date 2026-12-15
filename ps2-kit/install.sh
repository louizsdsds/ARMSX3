#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Adds PS2 games to an ARMSX3 checkout, using Play! as the PS2 emulator.
# Usage: bash install.sh /path/to/ARMSX3
# It copies the PS2 sources in, fetches Play! at the version this kit was tested with, patches Play!, and wires the
# PS2 screen into the app. Safe to run again. Nothing outside the ARMSX3 folder is touched.
set -euo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The versions the kit was written and tested against.
PLAY_URL="https://github.com/jpd002/Play-.git"
PLAY_COMMIT="c15873b58aeaa6ae6dd0e2886b6d4804afa9c76d"
ARMSX3_TESTED="6e2d86b9efcfe60fbea345ced7c42441883f01c8"

die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }

[[ $# -eq 1 ]] || die "usage: bash install.sh /path/to/ARMSX3"
ARMSX3="$(cd "$1" && pwd)"
[[ -f "${ARMSX3}/ios/project.yml" && -d "${ARMSX3}/rpcs3" ]] || die "${ARMSX3} is not an ARMSX3 checkout."
command -v git >/dev/null || die "git is missing."
command -v python3 >/dev/null || die "python3 is missing."

ARMSX3_HEAD="$(git -C "${ARMSX3}" rev-parse HEAD 2>/dev/null || echo unknown)"
if [[ "${ARMSX3_HEAD}" != "${ARMSX3_TESTED}" ]]; then
	say "Note: this ARMSX3 is ${ARMSX3_HEAD:0:12}; the kit was tested with ${ARMSX3_TESTED:0:12}. The patcher stops if anything it touches has changed."
fi

say "Wiring the PS2 screen into the app"
python3 "${KIT_DIR}/scripts/apply-armsx3-changes.py" "${ARMSX3}"

say "Copying the PS2 sources"
mkdir -p "${ARMSX3}/ios/ps2/core" "${ARMSX3}/ios/app/PS2" "${ARMSX3}/ios/scripts"
cp "${KIT_DIR}/ios/ps2/CMakeLists.txt" "${ARMSX3}/ios/ps2/"
cp "${KIT_DIR}"/ios/ps2/core/* "${ARMSX3}/ios/ps2/core/"
cp "${KIT_DIR}"/ios/app/PS2/* "${ARMSX3}/ios/app/PS2/"
cp "${KIT_DIR}/scripts/build-ps2-core-ios.sh" "${ARMSX3}/ios/scripts/"
mkdir -p "${ARMSX3}/ios/ps2/tests"
cp "${KIT_DIR}"/tests/* "${ARMSX3}/ios/ps2/tests/"

PLAY_DIR="${ARMSX3}/ios/ps2/Play"
if [[ ! -d "${PLAY_DIR}/.git" ]]; then
	say "Fetching Play! ${PLAY_COMMIT:0:12}"
	git clone --filter=blob:none "${PLAY_URL}" "${PLAY_DIR}"
fi
git -C "${PLAY_DIR}" fetch --quiet origin "${PLAY_COMMIT}" 2>/dev/null || true
git -C "${PLAY_DIR}" checkout --quiet "${PLAY_COMMIT}"

say "Fetching the parts of Play! the PS2 core needs"
git -C "${PLAY_DIR}" submodule update --init deps/CodeGen deps/Framework deps/Dependencies deps/Nuanceur deps/libchdr
git -C "${PLAY_DIR}/deps/Dependencies" submodule update --init zstd xxHash

apply_patch()
{
	local repo="$1" patch="$2"
	if git -C "${repo}" apply --reverse --check "${patch}" 2>/dev/null; then
		echo "    already applied: $(basename "${patch}")"
	else
		git -C "${repo}" apply "${patch}" || die "$(basename "${patch}") does not apply to ${repo}."
		echo "    applied: $(basename "${patch}")"
	fi
}

say "Patching Play!"
apply_patch "${PLAY_DIR}/deps/CodeGen" "${KIT_DIR}/patches/play/0001-codegen-external-jit-allocator.patch"
apply_patch "${PLAY_DIR}" "${KIT_DIR}/patches/play/0002-basicblock-write-through-alias.patch"
apply_patch "${PLAY_DIR}/deps/Framework" "${KIT_DIR}/patches/play/0003-framework-vulkan-static-moltenvk.patch"

# The build tree and Play! stay out of ARMSX3's git status.
if ! grep -qx "ios/ps2/Play/" "${ARMSX3}/.gitignore" 2>/dev/null; then
	printf '\n# ARMSX3-PS2\nios/ps2/Play/\n' >> "${ARMSX3}/.gitignore"
fi

cat <<EOF

Done. Next, from ${ARMSX3}, on a Mac with Xcode:

  1. Build the PS3 core as ios/BUILDING.md describes, up to collect-ios-archives.sh.
  2. bash ios/scripts/build-ps2-core-ios.sh
  3. SIGN=0 bash ios/scripts/build-ios-ipa.sh

The app then has a PS2 button on the Games screen.
EOF
