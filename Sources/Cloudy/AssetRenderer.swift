import AppKit
import SwiftUI

/// `Cloudy --render-assets <dir>`: draws the app icon and DMG background from the same vectors as the app.
@MainActor
enum AssetRenderer {
    static func run(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let iconset = dir.appendingPathComponent("AppIcon.iconset")
        try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = base * scale
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                write(AppIconView().frame(width: 1024, height: 1024), size: CGSize(width: 1024, height: 1024),
                      scale: CGFloat(px) / 1024, to: iconset.appendingPathComponent(name))
            }
        }
        write(DMGBackground(), size: CGSize(width: 660, height: 460), scale: 1, to: dir.appendingPathComponent("dmg-background.png"))
        write(DMGBackground(), size: CGSize(width: 660, height: 460), scale: 2, to: dir.appendingPathComponent("dmg-background@2x.png"))
        print("rendered to \(dir.path)")
    }

    static func write<V: View>(_ view: V, size: CGSize, scale: CGFloat, to url: URL) {
        let r = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .light))
        r.scale = scale
        guard let cg = r.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Sky squircle with Cloudy front and centre.
struct AppIconView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x8ECBFF), Color(hex: 0x4FAAF8), Color(hex: 0x2F8FEA)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .fill(RadialGradient(colors: [.white.opacity(0.45), .clear], center: UnitPoint(x: 0.3, y: 0.15), startRadius: 10, endRadius: 520))
                )
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 3))
                .frame(width: 824, height: 824)
                .shadow(color: Color(hex: 0x1C6FC0, alpha: 0.35), radius: 24, y: 14)

            // The same white cloud as the menu bar, with its two little eyes.
            MenuCloudShape()
                .fill(.white)
                .frame(width: 600, height: 405)
                .shadow(color: Color(hex: 0x1C6FC0, alpha: 0.30), radius: 22, y: 12)
                .offset(y: 16)
        }
        .frame(width: 1024, height: 1024)
    }
}

/// The menu-bar cloud (40×27 units): three puffs on a rounded base, eyes cut out.
struct MenuCloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width / 40, rect.height / 27)
        let ox = rect.midX - 20 * k, oy = rect.midY - 13.5 * k
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: ox + (x - r) * k, y: oy + (y - r) * k, width: 2 * r * k, height: 2 * r * k))
        }
        var cloud = Path(roundedRect: CGRect(x: ox, y: oy + 14 * k, width: 40 * k, height: 13 * k), cornerRadius: 6.5 * k)
        cloud = cloud.union(circle(8, 17, 8)).union(circle(20, 11, 10.5)).union(circle(32.5, 16.5, 7.5))
        // Smooth the sides where the puffs meet the base.
        cloud = cloud.union(Path(CGRect(x: ox, y: oy + 17 * k, width: 8 * k, height: 3.5 * k)))
            .union(Path(CGRect(x: ox + 32.5 * k, y: oy + 16.5 * k, width: 7.5 * k, height: 4 * k)))
        let eyeW = 3.4 * k, eyeH = 6 * k
        for ex in [15.2, 24.8] as [CGFloat] {
            cloud = cloud.subtracting(Path(roundedRect: CGRect(x: ox + ex * k, y: oy + 16.4 * k, width: eyeW, height: eyeH), cornerRadius: eyeW / 2))
        }
        return cloud
    }
}

/// The installer window (660×460): step 1 drag to Applications, step 2 the one-time "Open Anyway".
/// Finder places the icons on top: Cloudy (170,180), Applications (490,180), Allow Cloudy (548,372).
struct DMGBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x9FD3FF), Color(hex: 0xD6ECFF), Color(hex: 0xF4FAFF)], startPoint: .top, endPoint: .bottom)
            Ellipse().fill(.white.opacity(0.7)).frame(width: 320, height: 100).blur(radius: 36).offset(x: 260, y: -190)
            Ellipse().fill(.white.opacity(0.6)).frame(width: 300, height: 90).blur(radius: 34).offset(x: -250, y: -40)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    StepDot(n: 1)
                    Text("Drag Cloudy into Applications").font(.outfit(17, .semibold)).foregroundStyle(Theme.ink)
                }
                .padding(.top, 26)
                Spacer()
            }
            // Dotted flight path between the icons
            Path { p in
                p.move(to: CGPoint(x: 250, y: 178))
                p.addQuadCurve(to: CGPoint(x: 402, y: 178), control: CGPoint(x: 326, y: 134))
            }
            .stroke(Theme.sky500.opacity(0.85), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [0.1, 11]))
            Image(systemName: "chevron.right").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.sky500)
                .position(x: 410, y: 178)

            // Step 2 card
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.white.opacity(0.82))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white, lineWidth: 1))
                .shadow(color: Theme.sky700.opacity(0.12), radius: 16, y: 6)
                .frame(width: 600, height: 150)
                .position(x: 330, y: 372)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    StepDot(n: 2)
                    Text("macOS says it can't open Cloudy?").font(.outfit(16, .semibold)).foregroundStyle(Theme.ink)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Line(text: "Click **Done** on the warning.")
                    Line(text: "Double-click **Allow Cloudy** →")
                    Line(text: "Click **Open Anyway**. Only needed once.")
                }
                .padding(.leading, 34)
            }
            .frame(width: 400, alignment: .leading)
            .position(x: 248, y: 372)
        }
        .frame(width: 660, height: 460)
    }

    private struct StepDot: View {
        let n: Int
        var body: some View {
            Text("\(n)").font(.outfit(13, .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Circle().fill(Theme.skyButton))
        }
    }
    private struct Line: View {
        let text: String
        var body: some View {
            Text(LocalizedStringKey(text)).font(.outfit(14)).foregroundStyle(Theme.inkSoft)
        }
    }
}

/// `Cloudy --render-ui <dir>`: snapshots of each screen for design review.
@MainActor
enum UIRenderer {
    static func run(to dir: URL, controller: Controller, state: AppState) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let phases: [(String, AppState.Phase, String)] = [
            ("idle", .idle, ""), ("hearing", .hearing, "open a new tab"), ("working", .working, "Clicking “Search flights”"),
            ("done", .done, "New tab"), ("confirm", .confirm, "Send this email to Dana?"), ("problem", .problem, "No app called “spotfy”"),
            ("typing", .typing, ""), ("muted", .muted, ""),
        ]
        for (name, phase, text) in phases {
            let s = AppState()
            s.phase = phase; s.transcript = text; s.step = text; s.result = text; s.confirmQuestion = text
            s.micLevel = 0.5; s.taskStart = Date().addingTimeInterval(-12)
            let v = ZStack(alignment: .top) {
                Theme.wallpaper
                IslandView(state: s, onSubmit: { _ in }, onStop: {}, onTap: {}, onCancelTyping: {})
            }
            AssetRenderer.write(v, size: CGSize(width: 640, height: 132), scale: 2, to: dir.appendingPathComponent("island-\(name).png"))
        }
        for step in 0..<4 {
            AssetRenderer.write(OnboardingView(state: state, controller: controller, finish: {}, initialStep: step),
                                size: CGSize(width: 880, height: 660), scale: 1, to: dir.appendingPathComponent("onboarding-\(step).png"))
        }
        // Forms only draw in a real window, so this one is kept off the screen.
        for pg in SettingsWindow.pages {
            let size = SettingsWindow.size
            let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: SettingsWindow.preview(pg.id, state: state, controller: controller).frame(width: size.width, height: size.height))
            w.contentView = host
            w.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(pg.id == "brain" ? 3 : 0.7))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("settings-\(pg.id).png"))
            }
        }
        print("rendered UI to \(dir.path)")
    }
}
