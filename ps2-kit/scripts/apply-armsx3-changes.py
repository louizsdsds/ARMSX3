#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Wires the PS2 side into an ARMSX3 checkout: project.yml, the Swift bridging header and the Games screen.

Usage: apply-armsx3-changes.py <ARMSX3 checkout>
Each change is made once; running it again finds the marker and leaves the file alone. It stops without
writing anything if a file no longer looks the way it expects, so a newer ARMSX3 is never half-patched.
"""

import sys
from pathlib import Path

MARK = "ARMSX3-PS2"


class Mismatch(Exception):
    pass


def insert_after(text, anchor, addition, what):
    if text.count(anchor) != 1:
        raise Mismatch(f"{what}: expected exactly one '{anchor.strip()[:60]}', found {text.count(anchor)}")
    return text.replace(anchor, anchor + addition, 1)


def insert_before(text, anchor, addition, what):
    if text.count(anchor) != 1:
        raise Mismatch(f"{what}: expected exactly one '{anchor.strip()[:60]}', found {text.count(anchor)}")
    return text.replace(anchor, addition + anchor, 1)


def patch_project(text):
    if MARK in text:
        return text
    text = insert_after(
        text,
        "      - path: ../android/armsx3-ui/app/src/main/res/raw/boot_intro.mp4\n        buildPhase: resources\n",
        "      # ARMSX3-PS2: Play!'s per-game fixes, which it reads from the bundle.\n"
        "      - path: ps2/Play/GameConfig.xml\n"
        "        buildPhase: resources\n",
        "project.yml resources",
    )
    text = insert_after(
        text,
        '          - "-Wl,-dead_strip"\n',
        "          # ARMSX3-PS2: the PS2 core from ios/scripts/build-ps2-core-ios.sh. Not force-loaded, so only what it uses comes in.\n"
        '          - "$(SRCROOT)/build/ps2/libarmsx3_ps2_core.a"\n'
        "          # Play!'s Vulkan renderer finds MoltenVK's entry points in the app with dlsym, so they must survive dead stripping.\n"
        '          - "-Wl,-u,_vkGetInstanceProcAddr"\n'
        '          - "-Wl,-u,_vkCreateInstance"\n'
        '          - "-Wl,-u,_vkEnumerateInstanceLayerProperties"\n'
        '          - "-Wl,-u,_vkEnumerateInstanceExtensionProperties"\n',
        "project.yml OTHER_LDFLAGS",
    )
    text = insert_after(
        text,
        "      - sdk: Accelerate.framework   # vImage permute and scale for recordings\n",
        "      # ARMSX3-PS2: Play!'s OpenGL ES renderer and its OpenAL sound output.\n"
        "      - sdk: OpenGLES.framework\n"
        "      - sdk: OpenAL.framework\n",
        "project.yml frameworks",
    )
    return text


def patch_bridging_header(text):
    if MARK in text:
        return text
    return text.rstrip("\n") + "\n\n// ARMSX3-PS2: Play!'s PS2 core.\n#import \"../PS2/Ps2Bridge.h\"\n"


def patch_game_list(text):
    if MARK in text:
        return text
    text = insert_after(
        text,
        "    @State private var gameCovered = false\n",
        "    // ARMSX3-PS2: the PS2 library, over the whole screen.\n"
        "    @State private var showingPs2 = false\n",
        "GameListView state",
    )
    text = insert_after(
        text,
        "    @ViewBuilder private var barButtons: some View {\n",
        "        // ARMSX3-PS2\n"
        "        Button { showingPs2 = true } label: { Text(\"PS2\").font(.headline) }\n"
        "            .accessibilityLabel(\"PlayStation 2 Games\")\n",
        "GameListView bar buttons",
    )
    text = insert_after(
        text,
        "        .preferredColorScheme(.dark)\n        .task { await model.start() }\n",
        "        // ARMSX3-PS2\n"
        "        .fullScreenCover(isPresented: $showingPs2) { Ps2HomeView() }\n",
        "GameListView cover",
    )
    return text


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    root = Path(sys.argv[1])
    jobs = [
        (root / "ios/project.yml", patch_project),
        (root / "ios/app/Bridge/Rpcs3-Bridging-Header.h", patch_bridging_header),
        (root / "ios/app/Library/GameListView.swift", patch_game_list),
    ]
    results = []
    try:
        for path, patch in jobs:
            if not path.exists():
                raise Mismatch(f"{path} is missing; is this an ARMSX3 checkout?")
            before = path.read_text()
            results.append((path, before, patch(before)))
    except Mismatch as problem:
        print(f"error: {problem}", file=sys.stderr)
        print("Nothing was changed. This ARMSX3 version differs from the one the kit was made for.", file=sys.stderr)
        return 1
    for path, before, after in results:
        if after != before:
            path.write_text(after)
            print(f"patched {path.relative_to(root)}")
        else:
            print(f"already done {path.relative_to(root)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
