import AppKit
import AVFoundation
import ApplicationServices

/// The two permissions Undertone needs: the Microphone, to hear, and Accessibility, to hear fn in every app and to post ⌘V.
enum Permissions {
    static var microphone: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static var accessibility: Bool {
        AXIsProcessTrusted()
    }

    /// Shows macOS's prompt that sends the owner to System Settings (once per launch at most, macOS decides).
    static func promptAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    @MainActor static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    @MainActor static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    @MainActor static func openKeyboardSettings() {
        open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
    }

    /// What macOS does itself when fn (🌐) is pressed: 0 nothing, 1 change input source, 2 emoji, 3 start dictation.
    /// Anything but 0 fires alongside Undertone. nil when it cannot be read.
    static var fnUsage: Int? {
        UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int
    }

    @MainActor private static func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
