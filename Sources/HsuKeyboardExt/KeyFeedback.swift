import AudioToolbox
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

    /// The click is rendered at four amplitudes rather than routed through an
    /// audio session. `AudioServicesPlaySystemSound` cannot change its own
    /// volume, and pre-rendered levels stay instant, overlap cleanly on fast
    /// typing, and never interrupt music that is already playing.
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

        /// Amplitude step used by the bundled click files.
        var soundIndex: Int? {
            self == .muted ? nil : rawValue - 1
        }
    }

    private static let soundNames = ["soft", "medium", "loud", "maximum"]

    private let defaults = UserDefaults.standard
    private let enabledKey = "HsuKeyboard.keyFeedback"
    private let volumeKey = "HsuKeyboard.keyClickVolume"

    private let impact = UIImpactFeedbackGenerator(style: .light)
    private var clickSounds: [SystemSoundID] = []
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

    /// Loads the clicks and warms the taptic engine. Call once when the
    /// keyboard appears; it is cheap and idempotent.
    func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        guard isEnabled else { return }
        impact.prepare()
        clickSounds = Self.soundNames.map { name in
            guard let url = Bundle.module.url(forResource: "key-click-\(name)", withExtension: "wav")
            else { return 0 }
            var soundID: SystemSoundID = 0
            guard AudioServicesCreateSystemSoundID(url as CFURL, &soundID) == kAudioServicesNoError
            else { return 0 }
            return soundID
        }
    }

    /// Called on touch down, not on commit, so the feedback feels immediate.
    func keyDown() {
        guard isEnabled else { return }
        if let index = volume.soundIndex,
           clickSounds.indices.contains(index),
           clickSounds[index] != 0 {
            AudioServicesPlaySystemSound(clickSounds[index])
        }
        impact.impactOccurred(intensity: 0.8)
        impact.prepare()
    }

    /// Plays the current click once so a volume change can be heard. The
    /// haptic is left out on purpose; it does not change with volume.
    func previewClick() {
        guard isEnabled, let index = volume.soundIndex,
              clickSounds.indices.contains(index),
              clickSounds[index] != 0 else { return }
        AudioServicesPlaySystemSound(clickSounds[index])
    }

    /// Haptic without a click, for the volume picker, which previews its own
    /// sound on release.
    func hapticOnly() {
        guard isEnabled else { return }
        impact.impactOccurred(intensity: 0.8)
        impact.prepare()
    }
}
