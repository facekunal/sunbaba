import AppKit
import ApplicationServices
import AVFoundation

/// The macOS permissions Sunbaba needs.
///
/// A key-combination shortcut needs none: it is registered with Carbon's
/// `RegisterEventHotKey`. A modifier held on its own, such as `fn`, needs
/// Accessibility.
enum Permission: CaseIterable {
    /// To record while the shortcut is held.
    case microphone
    /// To notice `fn` in other apps, and to send Command-V when pasting.
    case accessibility

    enum Status {
        case granted
        /// Not asked yet (microphone only).
        case notDetermined
        case denied
    }

    var status: Status {
        switch self {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        }
    }

    var name: String {
        switch self {
        case .microphone: return "Microphone"
        case .accessibility: return "Accessibility"
        }
    }

    /// Why Sunbaba needs it, phrased to follow "Sunbaba needs … ".
    var reason: String {
        switch self {
        case .microphone: return "to hear you while you hold the shortcut"
        case .accessibility: return "to use the fn key and paste text at your cursor"
        }
    }

    /// The matching pane in System Settings > Privacy & Security.
    var settingsURL: URL {
        switch self {
        case .microphone:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        }
    }

    static var missing: [Permission] {
        allCases.filter { $0.status != .granted }
    }
}

/// Asks for a permission, or sends the user to the right place to grant it.
@MainActor
enum PermissionRequester {
    static func request(_ permission: Permission) async {
        switch permission {
        case .microphone:
            if permission.status == .notDetermined {
                // Shows macOS's own microphone prompt.
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                // Once denied, macOS won't ask again; only Settings can change it.
                NSWorkspace.shared.open(permission.settingsURL)
            }
        case .accessibility:
            // Adds Sunbaba to the Accessibility list (macOS may also show its
            // own prompt), then opens the pane so the switch is one click away.
            // The key is kAXTrustedCheckOptionPrompt, spelled out because its
            // Swift type differs between SDKs.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            NSWorkspace.shared.open(permission.settingsURL)
        }
    }

    /// Explains a missing permission in a dialog with a button to fix it.
    static func explain(_ permission: Permission) async {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Sunbaba needs \(permission.name) access"
        alert.informativeText = "Sunbaba needs \(permission.name) access \(permission.reason). "
            + "You can turn it on in System Settings > Privacy & Security > \(permission.name)."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")

        // A menu bar app has to come forward for its dialog to be seen.
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            await request(permission)
        }
    }
}
