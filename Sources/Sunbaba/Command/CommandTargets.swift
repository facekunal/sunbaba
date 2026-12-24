import Foundation

/// The apps in the usual folders.
enum AppCatalog {
    static var folders: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        ]
    }

    /// Apps that sit outside those folders.
    static let extras = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)]

    /// Every app in `folders` and their subfolders one level down (such as
    /// Utilities). Of two copies of an app, the one in the earlier folder.
    static func scan(folders: [URL] = AppCatalog.folders, extras: [URL] = AppCatalog.extras) -> [InstalledApp] {
        var urls: [URL] = []
        for folder in folders {
            for url in contents(of: folder) {
                if url.pathExtension == "app" {
                    urls.append(url)
                } else {
                    urls += contents(of: url).filter { $0.pathExtension == "app" }
                }
            }
        }
        urls += extras.filter { FileManager.default.fileExists(atPath: $0.path) }

        var apps: [InstalledApp] = []
        var seen: Set<String> = []
        for url in urls {
            let id = Bundle(url: url)?.bundleIdentifier ?? url.path
            let fileName = url.deletingPathExtension().lastPathComponent
            // A second copy of an app isn't a second app. The file name
            // counts too: Xcode and Xcode-beta share an identifier.
            guard seen.insert("\(id)\n\(CommandMatcher.key(fileName))").inserted else { continue }
            var shown = FileManager.default.displayName(atPath: url.path)
            if shown.hasSuffix(".app") { shown.removeLast(4) }
            apps.append(InstalledApp(id: id, url: url, names: [shown, fileName]))
        }
        return apps
    }

    private static func contents(of folder: URL) -> [URL] {
        // Not `.skipsHiddenFiles`: macOS flags Safari's link in
        // /Applications as hidden.
        let found = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return (found ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.path < $1.path }
    }
}

/// The user's Shortcuts, through the `shortcuts` command that comes with
/// macOS. Arguments are passed as they are, with no shell. What a Shortcut
/// prints is thrown away, so it can't reach a log.
enum ShortcutsCLI {
    enum Failure: Error {
        case exited(Int32)
    }

    private static let url = URL(fileURLWithPath: "/usr/bin/shortcuts")

    /// Lines of `shortcuts list --show-identifiers`, "Name (identifier)".
    static func parse(_ output: String) -> [VoiceShortcut] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else { return nil }
            let id = String(line[open.upperBound...].dropLast())
            let name = String(line[..<open.lowerBound])
            guard UUID(uuidString: id) != nil, !name.isEmpty else { return nil }
            return VoiceShortcut(id: id, name: name)
        }
    }

    static func list() async throws -> [VoiceShortcut] {
        let output = try await run(["list", "--show-identifiers"], capturesOutput: true)
        return parse(String(decoding: output, as: UTF8.self))
    }

    /// Returns once the Shortcut has finished, however long that takes.
    static func run(_ shortcut: VoiceShortcut) async throws {
        _ = try await run(["run", shortcut.id], capturesOutput: false)
    }

    private static func run(_ arguments: [String], capturesOutput: Bool) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            // Its own thread: waiting would hold up Swift's shared ones.
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = url
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                let pipe = capturesOutput ? Pipe() : nil
                if let pipe {
                    process.standardOutput = pipe
                } else {
                    process.standardOutput = FileHandle.nullDevice
                }
                do {
                    try process.run()
                    // Read before waiting, or a long list fills the pipe.
                    let data = pipe?.fileHandleForReading.readDataToEndOfFile() ?? Data()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: Failure.exited(process.terminationStatus))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
