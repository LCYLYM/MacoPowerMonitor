import SwiftUI

enum PowerMonitorTheme {
    static let accent = Color(red: 0.37, green: 0.76, blue: 1)
    static let green = Color(red: 0.39, green: 0.91, blue: 0.72)
    static let red = Color(red: 1, green: 0.53, blue: 0.52)
    static let orange = Color(red: 1, green: 0.72, blue: 0.39)
    static let cyan = Color(red: 0.46, green: 0.85, blue: 0.93)
    static let secondary = Color.white.opacity(0.90)
    static let tertiary = Color.white.opacity(0.72)
    static let muted = Color.white.opacity(0.65)
    static let cardBorder = Color.white.opacity(0.09)
    static let sectionBackground = Color.white.opacity(0.055)
    static let backgroundGradient = LinearGradient(
        colors: [Color(red: 0.085, green: 0.15, blue: 0.20), Color(red: 0.07, green: 0.085, blue: 0.12)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}
