// SPDX-License-Identifier: GPL-2.0-only
// The PS2 library: disc images and ELFs in Files › ARMSX3 › ps2 › games, plus PS2 discs left in Files › ARMSX3 › games.

import Foundation
import Observation

struct Ps2Game: Identifiable, Hashable, Sendable {
    let path: String
    let title: String
    /// SLUS-20062 and the like; empty for an ELF.
    let serial: String
    let bytes: Int64
    var id: String { path }
}

enum Ps2Paths {
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    /// Shown in Files, so players can copy games in.
    static var games: URL { documents.appendingPathComponent("ps2/games", isDirectory: true) }
    /// The PS3 library's folder; PS2 discs put there by mistake show up here too.
    static var sharedGames: URL { documents.appendingPathComponent("games", isDirectory: true) }
    /// Play!'s config, memory cards and save states.
    static var data: URL { documents.appendingPathComponent("ps2/data", isDirectory: true) }
}

enum Ps2Settings {
    static let rendererKey = "armsx3.ps2.renderer"
    static let audioKey = "armsx3.ps2.audio"
    static let padOpacityKey = "armsx3.ps2.padOpacity"
    static let showFPSKey = "armsx3.ps2.showFPS"

    static var renderer: Ps2Renderer {
        let raw = UserDefaults.standard.integer(forKey: rendererKey)
        let value = Ps2Renderer(rawValue: raw) ?? .openGL
        return value == .vulkan && !Ps2Bridge.vulkanAvailable() ? .openGL : value
    }
}

@MainActor @Observable final class Ps2Library {
    enum Phase: Equatable { case loading, ready }

    private(set) var games: [Ps2Game] = []
    private(set) var phase: Phase = .loading
    var importError: String?

    private static var configured = false

    /// Points Play! at ARMSX3's folder; safe to call more than once.
    static func configureCore() {
        guard !configured else { return }
        configured = true
        try? FileManager.default.createDirectory(at: Ps2Paths.games, withIntermediateDirectories: true)
        Ps2Bridge.setDataDirectory(Ps2Paths.data.path)
    }

    func refresh() async {
        Self.configureCore()
        phase = .loading
        let folders = [Ps2Paths.games, Ps2Paths.sharedGames]
        // Reading SYSTEM.CNF opens each image, so the scan stays off the main thread.
        let found = await Task.detached(priority: .userInitiated) { Self.scan(folders) }.value
        games = found
        phase = .ready
    }

    nonisolated static func scan(_ folders: [URL]) -> [Ps2Game] {
        let extensions = Set(Ps2Bridge.supportedExtensions())
        let manager = FileManager.default
        var seen = Set<String>()
        var result: [Ps2Game] = []
        for folder in folders {
            guard let walker = manager.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                // A PS3 game folder holds thousands of files; none of them is a PS2 image.
                if url.lastPathComponent == "PS3_GAME" || url.lastPathComponent == "USRDIR" {
                    walker.skipDescendants()
                    continue
                }
                guard extensions.contains(url.pathExtension.lowercased()) else { continue }
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                // .cue and .mds sit beside their data file, which is listed already.
                if ["cue", "mds"].contains(url.pathExtension.lowercased()) { continue }
                let serial = Ps2Bridge.discId(atPath: path) ?? ""
                if serial.isEmpty && url.pathExtension.lowercased() != "elf" { continue }
                if url.pathExtension.lowercased() == "elf" && !Ps2Bridge.isBootable(atPath: path) { continue }
                result.append(Ps2Game(path: path, title: title(for: url), serial: serial,
                                      bytes: Int64(values?.fileSize ?? 0)))
            }
        }
        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// "God of War (USA) [SCUS-97399].iso" reads as "God of War (USA)".
    nonisolated static func title(for url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        if let bracket = name.range(of: " [", options: .backwards), name.hasSuffix("]") {
            name = String(name[..<bracket.lowerBound])
        }
        name = name.replacingOccurrences(of: "_", with: " ")
        return name.isEmpty ? url.lastPathComponent : name
    }

    /// Copies picked files into ps2/games, since a picked file's access ends with the picker.
    func importFiles(_ urls: [URL]) async {
        Self.configureCore()
        let destination = Ps2Paths.games
        let failures = await Task.detached(priority: .userInitiated) { () -> [String] in
            var failed: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let target = destination.appendingPathComponent(url.lastPathComponent)
                do {
                    if FileManager.default.fileExists(atPath: target.path) { continue }
                    try FileManager.default.copyItem(at: url, to: target)
                } catch {
                    failed.append(url.lastPathComponent)
                }
            }
            return failed
        }.value
        importError = failures.isEmpty ? nil :
            String(localized: "These could not be copied: \(failures.joined(separator: ", ")). Check that there is enough free space.")
        await refresh()
    }

    func delete(_ game: Ps2Game) async {
        try? FileManager.default.removeItem(atPath: game.path)
        await refresh()
    }
}
