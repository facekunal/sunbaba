import Foundation

/// One word or phrase, written the way the user wants it pasted.
struct DictionaryEntry: Codable, Equatable, Identifiable {
    var id: UUID
    var text: String
    /// Off keeps the entry in the list without applying it.
    var isEnabled: Bool

    init(id: UUID = UUID(), text: String, isEnabled: Bool = true) {
        self.id = id
        self.text = text
        self.isEnabled = isEnabled
    }
}

/// The user's personal dictionary: a plain list of words and phrases, each
/// with an on/off switch. `DictionaryCorrector` applies the ones that are
/// on. The words stay on this Mac and are never logged.
struct PersonalDictionary: Equatable {
    enum EditError: Error, Equatable {
        /// Nothing to match: blank, or only punctuation.
        case empty
        /// Longer than `maximumLength` characters.
        case tooLong
        /// Already in the list, written as the associated text.
        case duplicate(String)

        var message: String {
            switch self {
            case .empty:
                return "Type a word or phrase."
            case .tooLong:
                return "Keep it under \(PersonalDictionary.maximumLength) characters."
            case .duplicate(let existing):
                return "“\(existing)” is already in your dictionary. Edit it there to change how it’s written."
            }
        }
    }

    static let maximumLength = 80

    private(set) var entries: [DictionaryEntry]

    init(entries: [DictionaryEntry] = []) {
        self.entries = entries
    }

    /// The words that are switched on, in list order.
    var enabledWords: [String] {
        entries.filter(\.isEnabled).map(\.text)
    }

    /// Adds `text` to the end of the list, switched on.
    @discardableResult
    mutating func add(_ text: String) throws -> DictionaryEntry {
        let form = try validated(text, replacing: nil)
        let entry = DictionaryEntry(text: form)
        entries.append(entry)
        return entry
    }

    /// Changes how an entry is written. A change of case only ("Github" to
    /// "GitHub") is allowed.
    mutating func rename(_ id: UUID, to text: String) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].text = try validated(text, replacing: id)
    }

    mutating func setEnabled(_ id: UUID, _ isEnabled: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isEnabled = isEnabled
    }

    mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    /// Entries containing `query`, ignoring case. All of them for a blank
    /// query.
    func entries(matching query: String) -> [DictionaryEntry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return entries }
        return entries.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    /// `text` as it would be stored, or why it can't be.
    private func validated(_ text: String, replacing id: UUID?) throws -> String {
        let form = DictionaryCorrector.normalizedForm(text)
        guard form.contains(where: \.isWordCharacter) else { throw EditError.empty }
        guard form.count <= Self.maximumLength else { throw EditError.tooLong }
        let lowered = form.lowercased()
        if let existing = entries.first(where: { $0.id != id && $0.text.lowercased() == lowered }) {
            throw EditError.duplicate(existing.text)
        }
        return form
    }
}

/// Keeps the personal dictionary in a JSON file in Application Support.
struct PersonalDictionaryStore {
    /// The file's layout, versioned so it can change later.
    private struct File: Codable {
        var version = 1
        var entries: [DictionaryEntry]
    }

    let url: URL

    static var defaultURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sunbaba/Dictionary.json", isDirectory: false)
    }

    init(url: URL = Self.defaultURL) {
        self.url = url
    }

    /// The saved dictionary. Empty if there's no file yet; throws if the
    /// file is there but can't be read, so it isn't overwritten.
    func load() throws -> PersonalDictionary {
        guard FileManager.default.fileExists(atPath: url.path) else { return PersonalDictionary() }
        let data = try Data(contentsOf: url)
        let file = try JSONDecoder().decode(File.self, from: data)
        return PersonalDictionary(entries: file.entries)
    }

    func save(_ dictionary: PersonalDictionary) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(File(entries: dictionary.entries))
        try data.write(to: url, options: .atomic)
    }
}
