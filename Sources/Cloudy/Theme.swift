import SwiftUI
import AppKit
import CoreText

enum Theme {
    static let sky50 = Color(hex: 0xF2F9FF)
    static let sky100 = Color(hex: 0xE3F2FF)
    static let sky200 = Color(hex: 0xC7E5FF)
    static let sky300 = Color(hex: 0x9FD3FF)
    static let sky400 = Color(hex: 0x6CBBFF)
    static let sky500 = Color(hex: 0x3FA2F7)
    static let sky700 = Color(hex: 0x1C6FC0)
    static let skyText = Color(hex: 0x135A9E)
    static let ink = Color(hex: 0x0E1B2A)
    static let inkSoft = Color(hex: 0x3D4B5C)
    static let muted = Color(hex: 0x4A5868)
    static let success = Color(hex: 0x34C759)
    static let warning = Color(hex: 0xFF9F0A)
    static let danger = Color(hex: 0xFF383C)
    static let blush = Color(hex: 0xFFB3C7)

    static let skyButton = LinearGradient(colors: [Color(hex: 0x62BCFF), Color(hex: 0x2F95F0)], startPoint: .top, endPoint: .bottom)
    static let wallpaper = LinearGradient(colors: [Color(hex: 0x8ECBFF), Color(hex: 0xC7E5FF), Color(hex: 0xEEF7FF)], startPoint: .top, endPoint: .bottom)

    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.85)
    static let page = Animation.spring(response: 0.34, dampingFraction: 0.88)
    static let glide = Animation.spring(response: 0.45, dampingFraction: 0.8)

    /// Registers the bundled Outfit font once.
    static func registerFonts() {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Fonts/Outfit.ttf"),
            Bundle.main.resourceURL?.appendingPathComponent("Outfit.ttf"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/Outfit.ttf"),
        ].compactMap { $0 }
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return
        }
    }
}

extension Font {
    static func outfit(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Outfit", size: size).weight(weight)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

/// The sky-blue primary button used across the app.
struct SkyButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.outfit(17, .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Capsule().fill(Theme.skyButton))
            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.5).blendMode(.plusLighter))
            .shadow(color: Color(hex: 0x2F95F0, alpha: 0.35), radius: 12, y: 8)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// White glass secondary button.
struct SoftButtonStyle: ButtonStyle {
    var height: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.outfit(15, .medium))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.6 : 0.85)))
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.08), lineWidth: 1))
            .shadow(color: Theme.ink.opacity(0.05), radius: 4, y: 2)
    }
}

/// Small tinted pill button ("Manage", "Allow").
struct TintButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.outfit(14, .medium))
            .foregroundStyle(Theme.skyText)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(Capsule().fill(Theme.sky500.opacity(configuration.isPressed ? 0.24 : 0.14)))
    }
}
