import AppKit
import SwiftUI
import Observation

/// Everything the UI shows. Updated on the main thread only.
@MainActor
@Observable
final class AppState {
    enum Phase: Equatable {
        case idle            // listening quietly in the background
        case hearing         // user is speaking; live transcript shown
        case typing          // text field open (⌃Space or click)
        case working         // a task is running
        case confirm         // waiting for the user's OK
        case done            // short success flash
        case problem         // one-line problem / question
        case muted           // microphone off
    }

    enum Mood: String { case idle, listen, think, happy, worried, wide, focus }

    var phase: Phase = .idle
    var transcript: String = ""
    var step: String = ""
    var result: String = ""
    var confirmQuestion: String = ""
    var micLevel: Double = 0
    var taskStart: Date? = nil
    var listeningEnabled: Bool = true
    var typed: String = ""

    // Cursor overlay
    var cursorVisible = false
    var cursorPoint: CGPoint = .zero      // global, top-left origin (AX coordinates)
    var cursorAnimate = true              // false = jump without flying
    var cursorAtHome = true               // resting beside your mouse
    var cursorLabel = ""                  // what Cloudy is doing, shown beside its pointer

    /// Cloudy's resting spot: just under the Island, top centre of the main screen.
    static var homePoint: CGPoint {
        guard let s = NSScreen.screens.first else { return CGPoint(x: 700, y: 80) }
        let menuBar = s.frame.maxY - s.visibleFrame.maxY
        return CGPoint(x: s.frame.midX - 28, y: menuBar + 84)
    }

    /// Glide back beside your mouse (Cloudy never disappears).
    func cursorGoHome() {
        cursorAnimate = true
        cursorAtHome = true
        cursorLabel = ""
        cursorMood = .idle
    }
    var cursorMood: Mood = .idle
    var clickPulse = 0                    // increments on each click to trigger the ripple

    // Brain
    var signedIn = false
    /// Your ChatGPT plan has quicker answers to switch on.
    var hasFastAnswers = false
    var accountLabel = ""
    var brainStatus = "Checking…"

    var confirmHandler: ((Bool) -> Void)? = nil

    func flashDone(_ text: String, for seconds: Double = 2.2) {
        // A question is waiting for a yes/no: an older result must not replace it.
        guard phase != .confirm else { return }
        result = text
        phase = .done
        cursorMood = .happy
        let stamp = Date()
        lastFlash = stamp
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.lastFlash == stamp, self.phase == .done else { return }
            self.phase = self.listeningEnabled ? .idle : .muted
            self.cursorGoHome()
        }
    }

    func showProblem(_ text: String) {
        // A question is waiting for a yes/no: an older result must not replace it.
        guard phase != .confirm else { return }
        result = text
        phase = .problem
        cursorMood = .worried
        let stamp = Date()
        lastFlash = stamp
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.lastFlash == stamp, self.phase == .problem else { return }
            self.phase = self.listeningEnabled ? .idle : .muted
            self.cursorGoHome()
        }
    }

    @ObservationIgnored private var lastFlash = Date.distantPast
}
