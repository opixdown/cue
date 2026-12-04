import SwiftUI

/// Colors for the notch prompter only. The main window uses standard system colors,
/// so it follows light and dark mode and the user's accent color.
enum Notch {
    static let read = Color.white.opacity(0.3)
    static let current = Color.white
    static let upcoming = Color.white.opacity(0.8)
    static let later = Color.white.opacity(0.55)
    static let secondary = Color.white.opacity(0.5)
}
