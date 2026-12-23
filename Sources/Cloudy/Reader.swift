import AppKit
import SwiftUI

/// A big, readable card under the bar: answers, summaries, translations, "read this to me".
@MainActor @Observable
final class ReaderModel {
    var title = ""
    var text = ""
    var headline = ""
    var visible = false
}

@MainActor
final class ReaderController {
    static var shared: ReaderController?
    static let size = CGSize(width: 620, height: 600)

    private let panel = FloatingPanel(size: ReaderController.size)
    private let model = ReaderModel()
    private var cardFrame: CGRect = .zero
    private var timer: Timer?

    var isShowing: Bool { model.visible }

    init() {
        let view = ReaderView(model: model,
                              onClose: { [weak self] in self?.hide() },
                              onFrame: { [weak self] r in self?.cardFrame = r })
        let host = FirstClickHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: Self.size)
        panel.contentView = host
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
    }

    private var hideAt: Date?

    /// headline: one big line (a time, a temperature). autoHide: seconds, for quick facts.
    func show(title: String, text: String, headline: String = "", autoHide: Double? = nil) {
        hideAt = autoHide.map { Date().addingTimeInterval($0) }
        model.headline = headline
        model.title = title
        model.text = text
        place()
        withAnimation(Theme.spring) { model.visible = true }
        panel.orderFrontRegardless()
        // Only the card takes clicks; around it, clicks go to the app below.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMouse() }
        }
    }

    func hide() {
        withAnimation(Theme.spring) { model.visible = false }
        timer?.invalidate(); timer = nil
        panel.ignoresMouseEvents = true
    }

    /// Just under the bar, centred on the screen with the mouse.
    private func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let top = screen.visibleFrame.maxY - 56
        panel.setFrameOrigin(CGPoint(x: screen.frame.midX - Self.size.width / 2, y: top - Self.size.height))
    }

    private func updateMouse() {
        if let h = hideAt, Date() > h { hideAt = nil; hide(); return }
        let m = NSEvent.mouseLocation, f = panel.frame
        let local = CGPoint(x: m.x - f.minX, y: f.height - (m.y - f.minY))
        let inside = model.visible && cardFrame.contains(local)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
    }
}

private struct ReaderView: View {
    var model: ReaderModel
    var onClose: () -> Void
    var onFrame: (CGRect) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if model.visible {
                card.transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .frame(width: ReaderController.size.width, height: ReaderController.size.height, alignment: .top)
        .environment(\.colorScheme, .light)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CloudBadge(mood: .idle, size: 22)
                Text(model.title.isEmpty ? "Cloudy" : model.title)
                    .font(.outfit(19, .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.ink.opacity(0.65))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Theme.ink.opacity(0.07)))
                }
                .buttonStyle(.plain)
            }
            if !model.headline.isEmpty {
                Text(model.headline).font(.outfit(42, .semibold)).foregroundStyle(Theme.ink).minimumScaleFactor(0.6).lineLimit(1)
            }
            ScrollView {
                Text(Self.rich(model.text))
                    .font(.outfit(17))
                    .lineSpacing(5)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "mic.fill").font(.system(size: 10, weight: .semibold))
                Text("Say “close” or “got it” to dismiss")
            }
            .font(.outfit(12, .medium))
            .foregroundStyle(Theme.muted)
        }
        .padding(20)
        .frame(width: 560)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.97), Theme.sky50.opacity(0.95)], startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.ink.opacity(0.08), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .padding(.top, 4)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
    }

    /// Light markdown (bold, italics, links, lists) so answers read nicely.
    static func rich(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
