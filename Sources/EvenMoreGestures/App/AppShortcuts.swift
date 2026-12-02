import AppIntents
import AppKit

// Spotlight matches apps only by name, so someone who types "trackpad" never finds
// Even More Gestures. App Shortcuts are the supported way to be found by other words:
// macOS lists them in Spotlight (and Shortcuts/Siri) under the phrases and short title below.
//
// The system only learns about these from the bundle's Metadata.appintents, which Xcode
// normally generates. This app is built with SwiftPM, so Scripts/build-app.sh runs
// appintentsmetadataprocessor itself. Without that step this file compiles but does nothing.

struct OpenGestureSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Trackpad Gesture Settings"
    static let description = IntentDescription(
        "Opens Even More Gestures, where you set up trackpad gestures, swipes and taps for each app.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        // The intent runs inside the app process, after the app has launched.
        (NSApp.delegate as? AppDelegate)?.openSettings()
        return .result()
    }
}

struct EvenMoreGesturesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenGestureSettingsIntent(),
            phrases: [
                "Open \(.applicationName)",
                "Open trackpad gestures in \(.applicationName)",
                "Open trackpad settings in \(.applicationName)",
                "Set up trackpad gestures with \(.applicationName)",
                "Edit gestures in \(.applicationName)",
                "Change swipe gestures in \(.applicationName)",
                "Configure multi-touch gestures in \(.applicationName)",
            ],
            shortTitle: "Trackpad Gestures",
            systemImageName: "hand.draw"
        )
    }
}
