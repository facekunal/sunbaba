import Foundation

/// The clips in a folder for the audio eval. Each is an audio file with a
/// `.txt` of the same name beside it holding what should be pasted, and
/// the subfolder it's in is its category: `quiet/note-1.wav` with
/// `quiet/note-1.txt`. A `dictionary.txt` at the top holds the personal
/// dictionary, one entry per line.
struct ClipFolder {
    struct Clip: Equatable {
        let audio: URL
        /// The path inside the folder, such as "quiet/note-1.wav".
        let name: String
        /// The first subfolder, or "-" for a clip at the top.
        let category: String
        /// What should be pasted.
        let reference: String
    }

    static let audioExtensions: Set<String> = ["wav", "m4a", "caf", "aif", "aiff", "mp3", "flac"]
    static let dictionaryFile = "dictionary.txt"

    let clips: [Clip]
    let dictionary: [String]
    /// Clips that were skipped, as messages.
    let problems: [String]

    init(_ folder: URL) throws {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AudioEvalOptions.UsageError(description: "There's no folder at \(folder.path).")
        }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        var clips: [Clip] = []
        var problems: [String] = []
        let enumerator = fileManager.enumerator(
            at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )
        while let url = enumerator?.nextObject() as? URL {
            guard Self.audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let name = Self.relativePath(of: url, in: base)
            let textURL = url.deletingPathExtension().appendingPathExtension("txt")
            guard let reference = try? String(contentsOf: textURL, encoding: .utf8) else {
                problems.append("Skipped \(name): no \(textURL.lastPathComponent) beside it with what was said.")
                continue
            }
            let parts = name.split(separator: "/")
            clips.append(Clip(
                audio: url,
                name: name,
                category: parts.count > 1 ? String(parts[0]) : "-",
                reference: reference.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        self.clips = clips.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.problems = problems

        let dictionaryURL = base.appendingPathComponent(Self.dictionaryFile)
        dictionary = ((try? String(contentsOf: dictionaryURL, encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// Categories in the order their first clip comes.
    var categories: [String] {
        var result: [String] = []
        for clip in clips where !result.contains(clip.category) {
            result.append(clip.category)
        }
        return result
    }

    private static func relativePath(of url: URL, in base: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : url.lastPathComponent
    }
}
