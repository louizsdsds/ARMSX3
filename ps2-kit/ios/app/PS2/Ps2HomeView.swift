// SPDX-License-Identifier: GPL-2.0-only
// The PS2 side of the app: its library, its settings, and the way into a PS2 game. Opened from the Games screen's PS2 button.

import SwiftUI
import UniformTypeIdentifiers

struct Ps2HomeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var library = Ps2Library()
    @State private var playing: Ps2Game?
    @State private var importing = false
    @State private var showingSettings = false
    @State private var deleting: Ps2Game?
    @State private var blocked: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("PlayStation 2")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                            .accessibilityLabel("PS2 Settings")
                        Button { importing = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Add PS2 Games")
                    }
                }
                .refreshable { await library.refresh() }
        }
        .preferredColorScheme(.dark)
        .task { await library.refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.importTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await library.importFiles(urls) } }
        }
        .sheet(isPresented: $showingSettings) { Ps2SettingsView() }
        .fullScreenCover(item: $playing) { game in
            Ps2GameView(game: game) { playing = nil }
        }
        .alert("Delete this game?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { game in
            Button("Delete", role: .destructive) { Task { await library.delete(game) } }
            Button("Cancel", role: .cancel) {}
        } message: { game in
            Text("\(game.title) is removed from this device. Its memory card saves are kept.")
        }
        .alert("Can't start a PS2 game", isPresented: Binding(get: { blocked != nil }, set: { if !$0 { blocked = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blocked ?? "")
        }
        .alert("Import", isPresented: Binding(get: { library.importError != nil }, set: { if !$0 { library.importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.importError ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        if library.phase == .loading && library.games.isEmpty {
            ProgressView("Looking for PS2 games…")
        } else if library.games.isEmpty {
            ContentUnavailableView {
                Label("No PS2 games yet", systemImage: "opticaldisc")
            } description: {
                Text("Tap + to add your own PS2 disc images (.iso, .chd or .cso), or copy them in the Files app to ARMSX3 › ps2 › games. Play! needs no PS2 BIOS.")
            } actions: {
                Button("Add PS2 Games") { importing = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            List(library.games) { game in
                Button { start(game) } label: { row(game) }
                    .swipeActions {
                        Button("Delete", role: .destructive) { deleting = game }
                    }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func row(_ game: Ps2Game) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "opticaldisc.fill")
                .font(.title2)
                .foregroundStyle(.blue)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(game.title).foregroundStyle(.primary)
                HStack(spacing: 8) {
                    if !game.serial.isEmpty { Text(game.serial) }
                    Text(ByteCountFormatter.string(fromByteCount: game.bytes, countStyle: .file))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "play.fill").foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func start(_ game: Ps2Game) {
        let session = EmulatorSession.shared
        // Play! compiles PS2 code as it runs, so it needs JIT just as PS3 games do.
        guard session.jitAvailable == true, !session.browsing else {
            blocked = String(localized: "PS2 games need JIT too. Turn JIT on the same way as for PS3 games, then try again.")
            return
        }
        guard !session.isRunning else {
            blocked = String(localized: "A PS3 game is still running. Quit it first.")
            return
        }
        playing = game
    }

    static var importTypes: [UTType] {
        var types: [UTType] = [.diskImage, .data]
        for ext in Ps2Bridge.supportedExtensions() {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        return types
    }
}

struct Ps2SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Ps2Settings.rendererKey) private var renderer = Ps2Renderer.openGL.rawValue
    @AppStorage(Ps2Settings.audioKey) private var audio = true
    @AppStorage(Ps2Settings.padOpacityKey) private var padOpacity = 0.6
    @AppStorage(Ps2Settings.showFPSKey) private var showFPS = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Renderer", selection: $renderer) {
                        Text("OpenGL ES").tag(Ps2Renderer.openGL.rawValue)
                        if Ps2Bridge.vulkanAvailable() {
                            Text("Vulkan (MoltenVK)").tag(Ps2Renderer.vulkan.rawValue)
                        }
                    }
                } footer: {
                    Text("OpenGL ES is the most tested on iPhone. Try Vulkan if a game draws wrongly. The change applies to the next game you start.")
                }
                Section {
                    Toggle("Sound", isOn: $audio)
                    Toggle("Show FPS", isOn: $showFPS)
                }
                Section("Touch controls") {
                    Slider(value: $padOpacity, in: 0.15...1) { Text("Opacity") }
                }
                Section {
                    LabeledContent("Save data", value: "ARMSX3 › ps2 › data")
                    LabeledContent("JIT", value: Ps2Bridge.jitSummary())
                } footer: {
                    Text("PS2 emulation comes from Play! (purei.org), included under its BSD licence.")
                }
            }
            .navigationTitle("PS2 Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
