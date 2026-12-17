import AudioToolbox
import AVFoundation
import UIKit

/// Key-press feedback: haptic plus a short click.
///
/// The visual part lives in `KeyboardButton`, which scales down while pressed;
/// that works without any permission. Haptics and key sounds are silenced by
/// iOS for keyboard extensions that do not have Full Access, so these calls
/// simply do nothing until the user turns it on. Nothing here is required for
/// typing, and no text or code leaves the device.
@MainActor
final class KeyFeedback {
    static let shared = KeyFeedback()

    /// Volume steps. The click is one full-amplitude file played by
    /// `AVAudioPlayer`, whose `volume` gives the level, so the steps can be
    /// changed without shipping another file.
    enum ClickVolume: Int, CaseIterable {
        case muted = 0
        case soft
        case medium
        case loud
        case maximum

        var title: String {
            switch self {
            case .muted: return "靜音"
            case .soft: return "小"
            case .medium: return "中"
            case .loud: return "大"
            case .maximum: return "最大"
            }
        }

        /// Level index used by the bundled fallback files.
        var soundIndex: Int? {
            self == .muted ? nil : rawValue - 1
        }

        /// Player volume for this step.
        var amplitude: Float {
            switch self {
            case .muted: return 0
            case .soft: return 0.3
            case .medium: return 0.6
            case .loud: return 0.85
            case .maximum: return 1
            }
        }
    }

    private static let fallbackSoundNames = ["soft", "medium", "loud", "maximum"]
    /// Fast same-key typing used to restart the previous system sound, which
    /// truncated the click. Several prepared players let consecutive presses
    /// overlap instead.
    private static let playerCount = 4

    private let defaults = UserDefaults.standard
    private let enabledKey = "HsuKeyboard.keyFeedback"
    private let volumeKey = "HsuKeyboard.keyClickVolume"

    private let impact = UIImpactFeedbackGenerator(style: .light)
    private var players: [AVAudioPlayer] = []
    private var nextPlayer = 0
    private var fallbackSounds: [SystemSoundID] = []
    private var isPrepared = false

    var isEnabled: Bool {
        get { defaults.object(forKey: enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: enabledKey) }
    }

    /// Missing or out-of-range values fall back to the default, medium.
    var volume: ClickVolume {
        get {
            guard let stored = defaults.object(forKey: volumeKey) as? Int,
                  let level = ClickVolume(rawValue: stored) else {
                return .medium
            }
            return level
        }
        set { defaults.set(newValue.rawValue, forKey: volumeKey) }
    }

    /// Loads the click and warms the taptic engine. Call once when the
    /// keyboard appears; it is cheap and idempotent.
    func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        guard isEnabled else { return }
        impact.prepare()
        activateSession()
        players = Self.makePlayers()
        // Fallback for a device or session that refuses to play through
        // AVAudioPlayer. Without it the keyboard would simply be silent.
        if players.isEmpty {
            fallbackSounds = Self.fallbackSoundNames.map { name in
                guard let url = Bundle.module.url(
                    forResource: "key-click-\(name)", withExtension: "wav"
                ) else { return 0 }
                var soundID: SystemSoundID = 0
                guard AudioServicesCreateSystemSoundID(url as CFURL, &soundID)
                    == kAudioServicesNoError else { return 0 }
                return soundID
            }
        }
    }

    /// Called on touch down, not on commit, so the feedback feels immediate.
    func keyDown() {
        guard isEnabled else { return }
        playClick()
        impact.impactOccurred(intensity: 0.8)
        impact.prepare()
    }

    /// Plays the current click once so a volume change can be heard. The
    /// haptic is left out on purpose; it does not change with volume.
    func previewClick() {
        guard isEnabled else { return }
        playClick()
    }

    /// Haptic without a click, for the volume picker, which previews its own
    /// sound on release.
    func hapticOnly() {
        guard isEnabled else { return }
        impact.impactOccurred(intensity: 0.8)
        impact.prepare()
    }

    // MARK: - Audio

    /// `.ambient` mixes with whatever the user is already listening to and
    /// obeys the ring/silent switch, like the system keyboard's own clicks.
    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true, options: [])
    }

    private static func makePlayers() -> [AVAudioPlayer] {
        guard let url = Bundle.module.url(
            forResource: "key-click-maximum", withExtension: "wav"
        ) else { return [] }
        return (0..<playerCount).compactMap { _ in
            guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
            player.numberOfLoops = 0
            player.prepareToPlay()
            return player
        }
    }

    private func playClick() {
        let level = volume
        guard let index = level.soundIndex else { return }

        if players.isEmpty {
            if fallbackSounds.indices.contains(index), fallbackSounds[index] != 0 {
                AudioServicesPlaySystemSound(fallbackSounds[index])
            }
            return
        }

        let player = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        player.volume = level.amplitude
        player.currentTime = 0
        if !player.play() {
            // The session can be deactivated while another app holds audio;
            // reactivate once and retry rather than dropping the click.
            activateSession()
            player.currentTime = 0
            player.play()
        }
    }
}
