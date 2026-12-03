import CoreSpotlight
import UniformTypeIdentifiers

// Spotlight matches apps only by name, and the App Shortcut (AppShortcuts.swift) didn't make
// "trackpad" find the app on macOS 27. A Core Spotlight item is the documented way to show up
// for other words: Spotlight lists it under Even More Gestures, and choosing it opens Settings
// (AppDelegate handles CSSearchableItemActionType).
enum SpotlightIndex {
    static let settingsItemID = "app.evenmoregestures.settings"

    static func indexSettings() {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.title = "Trackpad Gestures"
        attributes.displayName = "Trackpad Gestures"
        attributes.contentDescription = "Even More Gestures settings: rotate, pinch, swipe and click gestures for tabs and sidebars."
        attributes.keywords = ["trackpad", "gestures", "gesture", "multi-touch", "multitouch", "swipe", "pinch", "rotate",
                               "three finger", "four finger", "tabs", "sidebar", "touchpad", "Even More Gestures"]
        let item = CSSearchableItem(uniqueIdentifier: settingsItemID, domainIdentifier: "settings", attributeSet: attributes)
        item.expirationDate = .distantFuture
        // Static, public text only: nothing about the person's apps or settings is indexed.
        CSSearchableIndex.default().indexSearchableItems([item]) { _ in }
    }
}
