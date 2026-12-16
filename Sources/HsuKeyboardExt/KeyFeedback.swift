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

    /// Stored preference so a future settings screen can turn feedback off.
    /// Missing means on, which is what this keyboard ships with.
    private let defaults = UserDefaults.standard
    private let enabledKey = "HsuKeyboard.keyFeedback"

    private let impact = UIImpactFeedbackGenerator(style: .light)
    private var clickSound: SystemSoundID = 0
    private var isPrepared = false

    var isEnabled: Bool {
        get { defaults.object(forKey: enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: enabledKey) }
    }

    /// Loads the click and warms the taptic engine. Call once when the
    /// keyboard appears; it is cheap and idempotent.
    func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        guard isEnabled else { return }
        impact.prepare()
        guard let url = Bundle.module.url(forResource: "key-click", withExtension: "wav") else {
            return
        }
        var soundID: SystemSoundID = 0
        if AudioServicesCreateSystemSoundID(url as CFURL, &soundID) == kAudioServicesNoError {
            clickSound = soundID
        }
    }

    /// Called on touch down, not on commit, so the feedback feels immediate.
    func keyDown() {
        guard isEnabled else { return }
        if clickSound != 0 {
            AudioServicesPlaySystemSound(clickSound)
        }
        impact.impactOccurred(intensity: 0.8)
        impact.prepare()
    }
}
