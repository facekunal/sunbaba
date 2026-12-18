import SwiftUI

/// Per-app dictation settings. Each app's override shows the global value
/// it inherits; anything not set here follows the global settings.
struct ApplicationsSection: View {
    @ObservedObject var model: SettingsModel
    @State private var isConfirmingResetAll = false

    var body: some View {
        Section("Applications") {
            if let app = model.dictationApp, !model.appRows.contains(where: { $0.bundleID == app.bundleID }) {
                LabeledContent {
                    Button("Add Override") { model.onAddAppOverride?(app) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add settings for \(app.name)")
                        Text("The last app you dictated into before opening Settings. Until you change anything, it uses the global settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if model.appRows.isEmpty {
                Text("No app has its own settings. Every app uses the global settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.appRows) { row in
                AppOverrideEditor(model: model, row: row)
            }
            if !model.appRows.isEmpty {
                Button("Reset All Apps…", role: .destructive) { isConfirmingResetAll = true }
                    .confirmationDialog("Remove every app's own settings?", isPresented: $isConfirmingResetAll) {
                        Button("Reset All Apps", role: .destructive) { model.onResetAllAppOverrides?() }
                    } message: {
                        Text("Every app goes back to the global settings.")
                    }
            }
        }
    }
}

private struct AppOverrideEditor: View {
    @ObservedObject var model: SettingsModel
    let row: AppOverrideRow

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Clean up speech", selection: binding(\.cleanup)) {
                    Text("Global: \(model.cleanup.title)").tag(CleanupLevel?.none)
                    ForEach(CleanupLevel.allCases) { level in
                        Text(level.title).tag(CleanupLevel?.some(level))
                    }
                }
                languagesEditor
                Picker("Speed", selection: binding(\.speed)) {
                    Text("Global: \(model.speed.title)").tag(Speed?.none)
                    ForEach(Speed.allCases) { speed in
                        Text(speed.title).tag(Speed?.some(speed))
                    }
                }
                Text("A different speed loads its own model the next time this app is used, if that model is downloaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                flagPicker("Hands-free", \.isHandsFreeEnabled, global: model.isHandsFreeEnabled)
                flagPicker("Voice productivity commands", \.areProductivityCommandsEnabled, global: model.areProductivityCommandsEnabled)
                flagPicker("Fix near misses in the dictionary", \.fixesNearMisses, global: model.fixesNearMisses)
                flagPicker("Ask about sound-alikes", \.asksAboutSoundAlikes, global: model.asksAboutSoundAlikes)
                flagPicker("Give dictionary words to the model", \.givesWhisperHints, global: model.givesWhisperHints)
                HStack {
                    Spacer()
                    Button("Reset This App") { model.onResetAppOverride?(row.bundleID) }
                }
            }
            .padding(.vertical, 4)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var caption: String {
        if !row.isInstalled {
            return "Not installed. These settings apply again if it comes back."
        }
        let count = overriddenCount
        return count == 0 ? "Uses the global settings" : "Overrides \(count) setting\(count == 1 ? "" : "s")"
    }

    private var overriddenCount: Int {
        let o = row.override
        let values: [Bool] = [
            o.cleanup != nil, o.languages != nil, o.speed != nil, o.isHandsFreeEnabled != nil,
            o.fixesNearMisses != nil, o.asksAboutSoundAlikes != nil, o.givesWhisperHints != nil,
            o.areProductivityCommandsEnabled != nil,
        ]
        return values.filter { $0 }.count
    }

    /// Each field's value in this app's override. Nil means it follows the
    /// global setting.
    private func binding<T>(_ keyPath: WritableKeyPath<AppOverride, T?>) -> Binding<T?> {
        Binding(
            get: { row.override[keyPath: keyPath] },
            set: { value in update { $0[keyPath: keyPath] = value } }
        )
    }

    private func flagPicker(_ title: String, _ keyPath: WritableKeyPath<AppOverride, Bool?>, global: Bool) -> some View {
        Picker(title, selection: binding(keyPath)) {
            Text("Global: \(global ? "On" : "Off")").tag(Bool?.none)
            Text("On").tag(Bool?.some(true))
            Text("Off").tag(Bool?.some(false))
        }
    }

    private var languagesEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Own languages", isOn: Binding(
                get: { row.override.languages != nil },
                set: { on in update { $0.languages = on ? [] : nil } }
            ))
            if let languages = row.override.languages {
                Menu(languageSummary(languages)) {
                    ForEach(model.languageOptions) { option in
                        Toggle(option.name, isOn: Binding(
                            get: { languages.contains(option.code) },
                            set: { on in
                                update {
                                    $0.languages = on
                                        ? languages + [option.code]
                                        : languages.filter { $0 != option.code }
                                }
                            }
                        ))
                    }
                }
                Text("Nothing checked means Auto. The first checked language is the fallback.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func languageSummary(_ codes: [String]) -> String {
        if codes.isEmpty { return "Auto" }
        return codes
            .map { code in model.languageOptions.first { $0.code == code }?.name ?? code }
            .joined(separator: ", ")
    }

    /// Saves this app's override with one change made to it. The change
    /// never touches the global settings.
    private func update(_ change: (inout AppOverride) -> Void) {
        var updated = row.override
        change(&updated)
        model.onSetAppOverride?(row.bundleID, updated)
    }
}
