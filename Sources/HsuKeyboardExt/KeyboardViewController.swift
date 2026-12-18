import UIKit

private final class KeyboardButton: UIButton {
    var inputKey = ""
    /// Last appearance that was applied to this key. Setting a title, font or
    /// colour again invalidates layout, so a keystroke that changes nothing
    /// about a key skips all of it.
    var appearanceSignature: String?
    /// The volume picker wants its own click, not the outgoing one.
    var soundFeedbackEnabled = true

    /// Visual press feedback plus the haptic/click. Only transform and alpha
    /// are touched here, so the highlighted key never conflicts with the
    /// cached background colours set by the appearance pass.
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            if isHighlighted {
                if soundFeedbackEnabled {
                    KeyFeedback.shared.keyDown()
                } else {
                    KeyFeedback.shared.hapticOnly()
                }
            }
            UIView.animate(
                withDuration: isHighlighted ? 0.05 : 0.12,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.94, y: 0.94)
                    : .identity
                self.alpha = self.isHighlighted ? 0.8 : 1
            }
        }
    }
}

/// A Custom Keyboard implementing the Hsu (許氏) Bopomofo layout.
///
/// Typing letters builds a keystroke code; the code is looked up in the
/// generated libchewing-derived table. Tone keys are space (1st), d (2nd),
/// f (3rd), j (4th) and s (neutral). The 中/EN button switches to a plain
/// Latin mode; long-pressing it reaches the system keyboard switch.
final class KeyboardViewController: UIInputViewController {

    private let engine = HsuEngine()
    private let languageModel = HsuLanguageModel()
    private var composing = ""
    private var candidates: [String] = []
    private var chineseMode = true
    private var toneFreeMode = UserDefaults.standard.bool(forKey: "HsuKeyboard.toneFreeMode")
    private var practiceMode = UserDefaults.standard.bool(forKey: "HsuKeyboard.practiceMode")
    private var savedComposing = ""
    private var awaitingCandidateConfirmation = false
    private var characterCandidates: [String] = []
    private var phraseCandidates: [String] = []
    private var followingCandidates: [String] = []
    private var pendingHint = ""
    private var pendingFull = ""
    private var lastCommittedCode = ""
    private var lastCommittedText = ""
    private var characterCandidatePage = 0
    private var phraseCandidatePage = 0
    private var candidatePageCode = ""
    private var modeLongPressTriggered = false
    private var backspaceLongPressTriggered = false
    private var letterLongPressTriggered = false
    private var suppressCandidateTap = false
    private var lastDeletedText = ""
    /// Cache for `documentContextBeforeInput`. Every read crosses into the
    /// host app, so reading it on each keystroke added a visible pause.
    private var documentContextCache: (value: String?, date: Date)?
    /// Signature of the candidate rows currently on screen. Rebuilding them
    /// for an unchanged list only churns UIKit views.
    private var candidateRowSignature = ""
    /// Compact settings strip (click volume and key height), opened by
    /// long-pressing the status line.
    private let keyVolumePanel = UIStackView()
    private var keyVolumeButtons: [KeyboardButton] = []
    private var keyHeightButtons: [KeyboardButton] = []
    /// Height constraints and buttons of the main keys (letters and toolbar),
    /// kept so the key-height picker can resize them in place.
    private var keyHeightConstraints: [NSLayoutConstraint] = []
    private var mainKeyButtons: [KeyboardButton] = []

    /// Key heights offered by the picker, in points.
    private enum KeyHeight: Int, CaseIterable {
        case compact = 38
        case standard = 42
        case large = 46
        case extraLarge = 50

        var title: String {
            switch self {
            case .compact: return "小"
            case .standard: return "中"
            case .large: return "大"
            case .extraLarge: return "特大"
            }
        }
    }

    private let keyHeightKey = "HsuKeyboard.keyHeight"

    private let longPressPunctuation: [Character: String] = [
        "s": "，", "d": "。", "f": "？", "j": "！", "k": "、", "l": "；",
        "a": "：", "e": "「", "u": "」", "i": "（", "o": "）",
    ]

    private let statusLabel = UILabel()
    private let firstCandidateRow = UIStackView()
    private let characterCandidateScrollView = UIScrollView()
    private let characterCandidateStack = UIStackView()
    private let phraseCandidateScrollView = UIScrollView()
    private let phraseCandidateStack = UIStackView()
    private let followingCandidateScrollView = UIScrollView()
    private let followingCandidateStack = UIStackView()
    private let continuationButton: KeyboardButton = {
        let button = KeyboardButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: 14)
        button.setTitleColor(.systemBlue, for: .normal)
        button.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.10)
        button.layer.cornerRadius = 5
        button.contentHorizontalAlignment = .left
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }()
    private let rowsStack = UIStackView()
    private var letterButtons: [Character: KeyboardButton] = [:]
    private var modeButton: KeyboardButton?
    private var firstToneButton: KeyboardButton?
    private var toneFreeButton: KeyboardButton?

    private let letterRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private let toneMarks: [Character: String] = [
        "s": "˙", "d": "ˊ", "f": "ˇ", "j": "ˋ",
    ]
    /// Primary Bopomofo label for each Hsu key, from the public Hsu layout.
    /// A few keys have context-dependent readings (j = ㄐ/ㄓ/ˋ, e = ㄧ/ㄝ,
    /// m = ㄇ/ㄢ, a = ㄟ/ㄘ); the primary reading keeps the highlighted key
    /// compact while the tone stage still shows its exact tone symbol.
    private let bopomofoLabels: [Character: String] = [
        "b": "ㄅ", "p": "ㄆ", "m": "ㄇ", "f": "ㄈ", "d": "ㄉ", "t": "ㄊ",
        "n": "ㄋ", "l": "ㄌ", "g": "ㄍ", "k": "ㄎ", "h": "ㄏ", "j": "ㄐ",
        "c": "ㄒ", "r": "ㄖ", "z": "ㄗ", "s": "ㄙ", "e": "ㄝ", "i": "ㄞ",
        "a": "ㄟ", "o": "ㄡ", "w": "ㄠ", "y": "ㄚ", "v": "ㄑ", "x": "ㄨ",
        "u": "ㄩ",
    ]

    private enum SyllablePosition {
        case initial, afterInitial, afterMedial, afterFinal
    }

    /// Where the next key sits in the current Hsu syllable. Tone keys reset
    /// the syllable, so `jjlewd` (治療) reads its `e` after the ㄌ initial and
    /// labels it ㄧ; `kgfef` (可以) resets at the tone `f`, so its next `e` is
    /// a new zero-initial ㄧ. A lone `e`/`x`/`u` is already a medial, so the
    /// following `e` is ㄝ (as in `eef` 也 or `uej` 月). For `c`/`v`, a
    /// dictionary look-ahead distinguishes ㄒ/ㄑ from ㄕ/ㄔ (`e_vkf` 一場).
    private func syllablePosition(in code: String) -> SyllablePosition {
        let tones: Set<Character> = ["s", "d", "f", "j", "_"]
        let medials: Set<Character> = ["e", "x", "u"]
        var hasInitial = false
        var hasMedial = false
        var hasFinal = false
        for ch in code {
            if !hasInitial {
                // s/d/f/j are initials at the start of a syllable; only later
                // do they act as tones.
                hasInitial = true
                if medials.contains(ch) { hasMedial = true }
                continue
            }
            if tones.contains(ch) {
                hasInitial = false
                hasMedial = false
                hasFinal = false
                continue
            }
            if medials.contains(ch) && !hasMedial {
                hasMedial = true
            } else {
                hasFinal = true
            }
        }
        guard hasInitial else { return .initial }
        if hasFinal { return .afterFinal }
        if hasMedial { return .afterMedial }
        return .afterInitial
    }

    private func bopomofoLabel(for key: Character, code: String, next: Character? = nil) -> String {
        let position = syllablePosition(in: code)
        switch key {
        case "e": return position == .afterMedial || position == .afterFinal ? "ㄝ" : "ㄧ"
        case "a": return position == .initial ? "ㄘ" : "ㄟ"
        case "m": return position == .initial ? "ㄇ" : "ㄢ"
        case "g": return position == .initial ? "ㄍ" : "ㄜ"
        case "k": return position == .initial ? "ㄎ" : "ㄤ"
        case "h": return position == .initial ? "ㄏ" : "ㄛ"
        case "l": return position == .initial ? "ㄌ" : "ㄥ"
        case "n": return position == .initial ? "ㄋ" : "ㄣ"
        case "i": return "ㄞ"
        case "s": return position == .initial ? "ㄙ" : "˙"
        case "d": return position == .initial ? "ㄉ" : "ˊ"
        case "f": return position == .initial ? "ㄈ" : "ˇ"
        case "j": return position == .initial ? "ㄐ" : "ˋ"
        case "c", "v":
            // ㄒ/ㄑ and ㄕ/ㄔ share the same keys. Pick the reading of the most
            // frequent candidate character at this syllable position, then
            // fall back to a phonotactic look-ahead (ㄐㄑㄒ take ㄧ/ㄩ).
            let prefix = composing + String(key)
            let tones: Set<Character> = ["s", "d", "f", "j", "_"]
            let syllableIndex = composing.reduce(0) { $0 + (tones.contains($1) ? 1 : 0) }
                + (composing.isEmpty || tones.contains(composing.last!) ? 0 : 1)
            let words = engine.candidates(for: prefix) + engine.phraseCandidates(startingWith: prefix)
            if let likely = HsuReadings.likelyInitial(in: words, at: syllableIndex) {
                return likely
            }
            let following = next.map { Set([$0]) } ?? engine.nextCharacters(for: prefix)
            let palatal = following.contains("e") || following.contains("u")
            if palatal { return bopomofoLabels[key] ?? String(key) }
            return key == "c" ? "ㄕ" : "ㄔ"
        default: return bopomofoLabels[key] ?? String(key)
        }
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        // Let the input view follow the key-height setting instead of using
        // the system's fixed extension height.
        (view as? UIInputView)?.allowsSelfSizing = true
        buildUI()
        applyKeyHeight(keyHeight, animated: false)
        KeyFeedback.shared.prepare()
        refresh()
        // Parse the dictionary off the main thread; the keyboard can appear
        // and show its keys at once. Keys typed during the load are kept in
        // `composing` and resolved as soon as the tables are installed.
        engine.load { [weak self] in
            guard let self else { return }
            self.refresh()
            // Start the phrase model only after the dictionary is installed:
            // overlapping the two large background loads pushed the keyboard
            // extension over its memory limit and let iOS fall back to the
            // system keyboard.
            self.engine.prepareToneFreePhraseLanguageModel()
            if self.toneFreeMode {
                self.engine.prepareToneFreeAuxiliary { [weak self] in
                    self?.refresh()
                }
            }
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        engine.clearTransientCaches()
        if !toneFreeMode {
            engine.releaseToneFreeAuxiliary()
        }
    }

    // MARK: - UI

    private func buildUI() {
        view.backgroundColor = UIColor.systemGray5

        let root = UIStackView()
        root.axis = .vertical
        root.spacing = 6
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
        ])

        statusLabel.textAlignment = .right
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabel
        statusLabel.adjustsFontSizeToFitWidth = true
        statusLabel.minimumScaleFactor = 0.75
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel.widthAnchor.constraint(equalToConstant: 160).isActive = true
        // Double-tap the status line to toggle practice labels without
        // spending a toolbar slot.
        statusLabel.isUserInteractionEnabled = true
        let practiceTap = UITapGestureRecognizer(target: self, action: #selector(togglePracticeMode))
        practiceTap.numberOfTapsRequired = 2
        statusLabel.addGestureRecognizer(practiceTap)
        // Long-press the same status line for the key-volume picker.
        statusLabel.addGestureRecognizer(UILongPressGestureRecognizer(
            target: self, action: #selector(toggleKeyVolumePanel(_:))))

        configureCandidateRow(characterCandidateScrollView, stack: characterCandidateStack)
        configureCandidateRow(phraseCandidateScrollView, stack: phraseCandidateStack)
        configureCandidateRow(followingCandidateScrollView, stack: followingCandidateStack)
        followingCandidateScrollView.isHidden = true
        firstCandidateRow.axis = .horizontal
        firstCandidateRow.spacing = 6
        firstCandidateRow.alignment = .center
        firstCandidateRow.addArrangedSubview(characterCandidateScrollView)
        firstCandidateRow.addArrangedSubview(statusLabel)
        // 免調 lives at the top right, replacing the old 許氏免調 status text.
        let toneFree = KeyboardButton(type: .system)
        toneFree.inputKey = "__toneFree__"
        toneFree.setTitle("免調", for: .normal)
        toneFree.titleLabel?.font = .systemFont(ofSize: 12)
        toneFree.backgroundColor = UIColor.systemGray4
        toneFree.layer.cornerRadius = 5
        toneFree.widthAnchor.constraint(equalToConstant: 52).isActive = true
        toneFree.heightAnchor.constraint(equalToConstant: 28).isActive = true
        toneFree.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        toneFreeButton = toneFree
        firstCandidateRow.addArrangedSubview(toneFree)
        root.addArrangedSubview(firstCandidateRow)
        continuationButton.isHidden = true
        continuationButton.addTarget(self, action: #selector(pendingContinuationTapped), for: .touchUpInside)
        root.addArrangedSubview(continuationButton)
        root.addArrangedSubview(phraseCandidateScrollView)
        root.addArrangedSubview(followingCandidateScrollView)

        rowsStack.axis = .vertical
        rowsStack.spacing = 6
        root.addArrangedSubview(rowsStack)
        for row in letterRows {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 4
            rowStack.distribution = .fillEqually
            for ch in row {
                let button = makeButton(String(ch))
                button.addGestureRecognizer(UILongPressGestureRecognizer(
                    target: self, action: #selector(letterLongPressed(_:))))
                  letterButtons[ch] = button
                rowStack.addArrangedSubview(button)
            }
            rowsStack.addArrangedSubview(rowStack)
        }

        let toolbar = UIStackView()
        toolbar.axis = .horizontal
        toolbar.spacing = 4
        toolbar.distribution = .fill
        let mode = makeButton("中", inputKey: "__mode__")
        modeButton = mode
        // Short press switches Chinese/English; long press reaches the globe
        // key without spending a toolbar slot.
        mode.addGestureRecognizer(UILongPressGestureRecognizer(
            target: self, action: #selector(modeLongPressed(_:))))
        toolbar.addArrangedSubview(mode)
        let space = makeButton("空格 / 一聲", inputKey: "__space__")
        firstToneButton = space
        toolbar.addArrangedSubview(space)
        let ret = makeButton("換行", inputKey: "__return__")
        toolbar.addArrangedSubview(ret)
        let backspace = makeButton("⌫", inputKey: "__backspace__")
        // Long press clears the whole composing code; a tap deletes one key.
        backspace.addGestureRecognizer(UILongPressGestureRecognizer(
            target: self, action: #selector(backspaceLongPressed(_:))))
        toolbar.addArrangedSubview(backspace)
        // Space is the most-used key on a phone; give it a wider target.
        NSLayoutConstraint.activate([
            mode.widthAnchor.constraint(equalTo: ret.widthAnchor),
            mode.widthAnchor.constraint(equalTo: backspace.widthAnchor),
            space.widthAnchor.constraint(equalTo: mode.widthAnchor, multiplier: 1.8),
        ])
        root.addArrangedSubview(toolbar)
        buildKeyVolumePanel()
    }

    /// Floating settings strip over the toolbar: click volume and key height.
    /// Keeping it out of the stack means opening it never changes the keyboard
    /// height or the key sizes by itself.
    private func buildKeyVolumePanel() {
        keyVolumePanel.axis = .vertical
        keyVolumePanel.spacing = 4
        keyVolumePanel.distribution = .fillEqually
        keyVolumePanel.isLayoutMarginsRelativeArrangement = true
        keyVolumePanel.layoutMargins = UIEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        keyVolumePanel.backgroundColor = UIColor.systemGray5
        keyVolumePanel.layer.cornerRadius = 6
        keyVolumePanel.layer.borderWidth = 0.5
        keyVolumePanel.layer.borderColor = UIColor.systemGray3.cgColor
        keyVolumePanel.translatesAutoresizingMaskIntoConstraints = false
        keyVolumePanel.isHidden = true
        view.addSubview(keyVolumePanel)
        NSLayoutConstraint.activate([
            keyVolumePanel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            keyVolumePanel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            keyVolumePanel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
            keyVolumePanel.heightAnchor.constraint(equalToConstant: 76),
        ])

        let (volumeRow, volumeButtons) = makePanelRow(
            title: "音量",
            items: KeyFeedback.ClickVolume.allCases.map { ($0.title, "__keyVolume\($0.rawValue)__") }
        )
        // The picker previews its own level on release instead of playing
        // the outgoing click on touch down.
        for button in volumeButtons {
            button.soundFeedbackEnabled = false
        }
        keyVolumeButtons = volumeButtons
        let done = KeyboardButton(type: .system)
        done.inputKey = "__keyVolumeDone__"
        done.setTitle("完成", for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 14)
        done.titleLabel?.adjustsFontSizeToFitWidth = true
        done.titleLabel?.minimumScaleFactor = 0.7
        done.backgroundColor = UIColor.systemBackground
        done.layer.cornerRadius = 5
        done.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        volumeRow.addArrangedSubview(done)
        keyVolumePanel.addArrangedSubview(volumeRow)

        let (heightRow, heightButtons) = makePanelRow(
            title: "高度",
            items: KeyHeight.allCases.map { ($0.title, "__keyHeight\($0.rawValue)__") }
        )
        keyHeightButtons = heightButtons
        keyVolumePanel.addArrangedSubview(heightRow)

        refreshKeyVolumeButtons()
        refreshKeyHeightButtons()
    }

    /// One row of the settings strip: a small caption plus equal-width keys.
    private func makePanelRow(
        title: String,
        items: [(title: String, key: String)]
    ) -> (UIStackView, [KeyboardButton]) {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 4
        row.distribution = .fillEqually

        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        row.addArrangedSubview(label)

        var buttons: [KeyboardButton] = []
        for item in items {
            let button = KeyboardButton(type: .system)
            button.inputKey = item.key
            button.setTitle(item.title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 14)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.7
            button.backgroundColor = UIColor.systemBackground
            button.layer.cornerRadius = 5
            button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
            row.addArrangedSubview(button)
            buttons.append(button)
        }
        return (row, buttons)
    }

    private func refreshKeyVolumeButtons() {
        let current = KeyFeedback.shared.volume
        for (index, button) in keyVolumeButtons.enumerated() {
            guard let level = KeyFeedback.ClickVolume(rawValue: index) else { continue }
            let isSelected = level == current
            button.backgroundColor = isSelected
                ? UIColor.systemBlue.withAlphaComponent(0.18)
                : UIColor.systemBackground
            button.setTitleColor(isSelected ? .systemBlue : .label, for: .normal)
        }
    }

    private func refreshKeyHeightButtons() {
        let current = keyHeight
        for button in keyHeightButtons {
            guard let value = Int(
                button.inputKey.dropFirst("__keyHeight".count).dropLast(2)
            ), let option = KeyHeight(rawValue: value) else { continue }
            let isSelected = option == current
            button.backgroundColor = isSelected
                ? UIColor.systemBlue.withAlphaComponent(0.18)
                : UIColor.systemBackground
            button.setTitleColor(isSelected ? .systemBlue : .label, for: .normal)
        }
    }

    @objc private func toggleKeyVolumePanel(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        keyVolumePanel.isHidden.toggle()
        if !keyVolumePanel.isHidden {
            refreshKeyVolumeButtons()
            refreshKeyHeightButtons()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keyVolumePanel.isHidden = true
    }

    private var keyHeight: KeyHeight {
        get {
            guard let stored = UserDefaults.standard.object(forKey: keyHeightKey) as? Int,
                  let height = KeyHeight(rawValue: stored) else {
                return .standard
            }
            return height
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: keyHeightKey) }
    }

    /// Resizes the letter and toolbar keys. The keyboard extension is allowed
    /// to self-size, so the whole keyboard grows or shrinks with them.
    private func applyKeyHeight(_ height: KeyHeight, animated: Bool) {
        keyHeight = height
        let constant = CGFloat(height.rawValue)
        let fontSize = (17 * constant / 42).rounded()
        for constraint in keyHeightConstraints {
            constraint.constant = constant
        }
        for button in mainKeyButtons {
            button.titleLabel?.font = .systemFont(ofSize: fontSize)
        }
        view.setNeedsUpdateConstraints()
        (view as? UIInputView)?.invalidateIntrinsicContentSize()
        let changes = { self.view.layoutIfNeeded() }
        if animated {
            UIView.animate(withDuration: 0.16, animations: changes)
        } else {
            changes()
        }
    }

    private func makeButton(_ title: String, inputKey: String? = nil) -> KeyboardButton {
        let button = KeyboardButton(type: .system)
        button.inputKey = inputKey ?? title
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17)
        button.backgroundColor = UIColor.systemBackground
        button.layer.cornerRadius = 6
        let height = button.heightAnchor.constraint(equalToConstant: 42)
        height.isActive = true
        keyHeightConstraints.append(height)
        mainKeyButtons.append(button)
        button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        return button
    }

    private func configureCandidateRow(_ scrollView: UIScrollView, stack: UIStackView) {
        // Swiping the row scrolls it; lifting on a candidate selects it.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(candidateRowPanned(_:)))
        pan.delegate = self
        scrollView.addGestureRecognizer(pan)
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.heightAnchor.constraint(equalToConstant: 34).isActive = true
        scrollView.addSubview(stack)
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
        ])
    }

    private func makeCandidateButton(_ title: String, inputKey: String) -> KeyboardButton {
        let button = KeyboardButton(type: .system)
        button.inputKey = inputKey
        button.setTitle(title, for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17)
        button.backgroundColor = UIColor.systemBackground
        button.layer.cornerRadius = 6
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        return button
    }

    private func rebuildCandidates() {
        let signature = candidateRowSignature(for: composing)
        guard signature != candidateRowSignature else { return }
        candidateRowSignature = signature
        rebuildCandidateRow(
            stack: characterCandidateStack,
            words: characterCandidates,
            page: &characterCandidatePage,
            pageSize: 6,
            nextKey: "__nextCharacters__",
            emptyText: composing.isEmpty || !phraseCandidates.isEmpty ? nil : "無候選  \(composing)"
        )
        rebuildCandidateRow(
            stack: phraseCandidateStack,
            words: phraseCandidates,
            page: &phraseCandidatePage,
            pageSize: 4,
            nextKey: "__nextPhrases__",
            emptyText: nil
        )
        // `rebuildCandidateRow` clamps an out-of-range page, so store the
        // signature of what is actually on screen.
        candidateRowSignature = candidateRowSignature(for: composing)
    }

    /// Everything that determines the two candidate rows. The empty-state text
    /// depends on the composition and on whether a phrase row exists.
    private func candidateRowSignature(for code: String) -> String {
        let emptyText = code.isEmpty || !phraseCandidates.isEmpty ? "" : "無候選  \(code)"
        return [
            String(characterCandidatePage),
            characterCandidates.joined(separator: "\u{1F}"),
            String(phraseCandidatePage),
            phraseCandidates.joined(separator: "\u{1F}"),
            emptyText,
        ].joined(separator: "\u{1E}")
    }

    private func rebuildFollowingRow() {
        for view in followingCandidateStack.arrangedSubviews {
            followingCandidateStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard !followingCandidates.isEmpty else { return }
        for word in followingCandidates {
            let button = makeCandidateButton(word, inputKey: "__following__\(word)")
            button.setTitleColor(.systemBlue, for: .normal)
            followingCandidateStack.addArrangedSubview(button)
        }
    }

    private func rebuildCandidateRow(
        stack: UIStackView,
        words: [String],
        page: inout Int,
        pageSize: Int,
        nextKey: String,
        emptyText: String?
    ) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let pageCount = max(1, Int(ceil(Double(words.count) / Double(pageSize))))
        page = min(page, pageCount - 1)
        let start = page * pageSize
        let shown = Array(words.dropFirst(start).prefix(pageSize))
        if shown.isEmpty, let emptyText {
            let label = UILabel()
            label.text = emptyText
            label.textColor = .secondaryLabel
            label.font = .systemFont(ofSize: 14)
            stack.addArrangedSubview(label)
            return
        }
        for word in shown {
            let button = makeCandidateButton(word, inputKey: "__candidate__\(word)")
            if languageModel.isPreferred(selection: word, code: composing) {
                button.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.14)
                button.setTitleColor(.systemBlue, for: .normal)
                button.accessibilityValue = "常用候選"
            }
            stack.addArrangedSubview(button)
        }
        if words.count > pageSize {
            let more = makeCandidateButton("更多", inputKey: nextKey)
            more.setTitleColor(.systemBlue, for: .normal)
            stack.addArrangedSubview(more)
        }
    }

    private func updateToneKeyAppearance(nextCharacters: Set<Character>) {
        let toneCharacters = Set(toneMarks.keys).union(["_"])
        let isChoosingTone = !toneFreeMode
            && !composing.isEmpty
            && candidates.isEmpty
            && !nextCharacters.isEmpty
            && nextCharacters.allSatisfy { toneCharacters.contains($0) }
        for key in toneMarks.keys {
            guard let button = letterButtons[key] else { continue }
            let available = isChoosingTone && nextCharacters.contains(key)
            let signature = "tone|\(isChoosingTone ? 1 : 0)|\(available ? 1 : 0)"
            guard button.appearanceSignature != signature else { continue }
            button.appearanceSignature = signature
            // Hsu is learned by key position, so the keyboard always keeps
            // its English QWERTY legends. The composition line above is the
            // live phonetic feedback instead of replacing keycaps.
            button.setAttributedTitle(nil, for: .normal)
            button.setTitle(String(key), for: .normal)
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.textAlignment = .center
            button.titleLabel?.font = .systemFont(ofSize: 17)
            button.isEnabled = true
            button.setTitleColor(
                isChoosingTone ? (available ? .systemBlue : .secondaryLabel) : .label,
                for: .normal
            )
            button.backgroundColor = available ? UIColor.systemYellow.withAlphaComponent(0.25) : UIColor.systemBackground
        }

        // Outside the tone stage, highlight every key that can extend the
        // current code.  Mobile users then see whether to keep typing before
        // committing a candidate instead of guessing from the status label.
        let canContinue = !composing.isEmpty && !isChoosingTone
        let chars = Array(composing)
        for (key, button) in letterButtons {
            // Tone keys receive their styling above. English stays the primary
            // legend; practice mode adds the Bopomofo as a small subtitle.
            if isChoosingTone && toneMarks.keys.contains(key) { continue }
            let available = canContinue && nextCharacters.contains(key)
            var usedReading: String?
            for (index, ch) in chars.enumerated() where ch == key {
                let prefix = String(chars[..<index])
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                usedReading = bopomofoLabel(for: ch, code: prefix, next: next)
            }
            let reading = available ? bopomofoLabel(for: key, code: composing) : usedReading
            let color: UIColor = available ? .systemBlue : (usedReading != nil ? .secondaryLabel : .label)
            let signature = "letter|\(isChoosingTone ? 1 : 0)|\(available ? 1 : 0)"
                + "|\(usedReading == nil ? 0 : 1)|\(practiceMode ? reading ?? "-" : "-")"
            guard button.appearanceSignature != signature else { continue }
            button.appearanceSignature = signature
            button.backgroundColor = available
                ? UIColor.systemBlue.withAlphaComponent(0.16)
                : UIColor.systemBackground
            if practiceMode, let reading, reading != String(key) {
                let title = NSMutableAttributedString(
                    string: String(key),
                    attributes: [.font: UIFont.systemFont(ofSize: 16), .foregroundColor: color]
                )
                title.append(NSAttributedString(
                    string: "\n\(reading)",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 10),
                        .foregroundColor: color.withAlphaComponent(0.75),
                    ]
                ))
                button.setTitle(nil, for: .normal)
                button.setAttributedTitle(title, for: .normal)
                button.titleLabel?.numberOfLines = 2
                button.titleLabel?.textAlignment = .center
            } else {
                button.setAttributedTitle(nil, for: .normal)
                button.setTitle(String(key), for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 17)
                button.titleLabel?.numberOfLines = 1
                button.titleLabel?.textAlignment = .center
                button.setTitleColor(color, for: .normal)
            }
        }

        let firstToneAvailable = isChoosingTone && nextCharacters.contains("_")
        firstToneButton?.isEnabled = true
        firstToneButton?.setTitle(toneFreeMode ? "空格" : "空格 / 一聲", for: .normal)
        firstToneButton?.titleLabel?.font = .systemFont(ofSize: 17)
        firstToneButton?.setTitleColor(
            isChoosingTone ? (firstToneAvailable ? .systemBlue : .secondaryLabel) : .label,
            for: .normal
        )
        firstToneButton?.backgroundColor = firstToneAvailable
            ? UIColor.systemYellow.withAlphaComponent(0.25)
            : UIColor.systemBackground
    }

    private func updateSoundKeyAppearance(nextCharacters: Set<Character>) {
        let toneCharacters = Set(toneMarks.keys).union(["_"])
        let isChoosingSound = chineseMode
            && !composing.isEmpty
            && candidates.isEmpty
            && !nextCharacters.isEmpty
            && !nextCharacters.allSatisfy { toneCharacters.contains($0) }

        for (key, button) in letterButtons {
            let isAvailable = nextCharacters.contains(key)
            let active = isChoosingSound && isAvailable
            let signature = "sound|\(active ? 1 : 0)|\(practiceMode ? 1 : 0)"
            guard button.appearanceSignature != signature else { continue }
            button.appearanceSignature = signature
            button.setAttributedTitle(nil, for: .normal)
            button.setTitle(String(key), for: .normal)
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.textAlignment = .center
            button.titleLabel?.font = .systemFont(ofSize: 17)
            button.isEnabled = true
            button.setTitleColor(active ? .systemBlue : .label, for: .normal)
            button.backgroundColor = active
                ? UIColor.systemYellow.withAlphaComponent(0.15)
                : UIColor.systemBackground
        }
    }

    private func updateModeAppearance() {
        guard let modeButton else { return }
        if chineseMode {
            modeButton.setTitle("中", for: .normal)
            modeButton.setTitleColor(.systemBlue, for: .normal)
            modeButton.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.18)
            modeButton.accessibilityLabel = "目前是許氏中文；點一下切換英文"
        } else {
            modeButton.setTitle("EN", for: .normal)
            modeButton.setTitleColor(.systemOrange, for: .normal)
            modeButton.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.20)
            modeButton.accessibilityLabel = "目前是英文；點一下切換許氏中文"
        }
    }

    @objc private func pendingContinuationTapped() {
        guard !pendingFull.isEmpty else { return }
        lastDeletedText = ""
        insertTextIntoDocument(pendingFull)
        clearComposing()
    }

    @objc private func togglePracticeMode() {
        practiceMode.toggle()
        UserDefaults.standard.set(practiceMode, forKey: "HsuKeyboard.practiceMode")
        refresh()
    }

    @objc private func modeLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        modeLongPressTriggered = true
        guard needsInputModeSwitchKey else { return }
        advanceToNextInputMode()
    }

    @objc private func backspaceLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        backspaceLongPressTriggered = true
        if !composing.isEmpty {
            composing = ""
            refresh()
        } else if !lastDeletedText.isEmpty {
            // A small undo: long-press ⌫ with no composing restores the
            // character deleted by the previous tap.
            insertTextIntoDocument(lastDeletedText)
            lastDeletedText = ""
        }
    }

    @objc private func letterLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        guard let button = recognizer.view as? KeyboardButton,
              let key = button.inputKey.first,
              let symbol = longPressPunctuation[key] else { return }
        letterLongPressTriggered = true
        clearComposing()
        insertTextIntoDocument(symbol)
    }

    @objc private func candidateRowPanned(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended, let scrollView = pan.view as? UIScrollView else { return }
        let point = pan.location(in: scrollView)
        guard let button = scrollView.hitTest(point, with: nil) as? KeyboardButton else { return }
        let key = button.inputKey
        guard key.hasPrefix("__candidate__") || key.hasPrefix("__following__") else { return }
        handleInputKey(key)
        suppressCandidateTap = true
    }

    // MARK: - Input handling

    @objc private func keyTapped(_ sender: UIButton) {
        handleInputKey((sender as? KeyboardButton)?.inputKey ?? "")
    }

    private func handleInputKey(_ key: String) {
        if letterLongPressTriggered && key.count == 1 {
            letterLongPressTriggered = false
            return
        }
        if suppressCandidateTap
            && (key.hasPrefix("__candidate__") || key.hasPrefix("__following__")) {
            suppressCandidateTap = false
            return
        }
        if key.hasPrefix("__keyVolume") {
            handleKeyVolumeKey(key)
            return
        }
        if key.hasPrefix("__keyHeight") {
            handleKeyHeightKey(key)
            return
        }
        // Q is reserved in the Hsu layout: cycle the first few homophones of
        // the character at the cursor instead of typing a Latin q.
        if key == "q", chineseMode, cycleHomophone() { return }
        if key.hasPrefix("__candidate__") {
            let word = String(key.dropFirst("__candidate__".count))
            awaitingCandidateConfirmation = false
            commit(word, learn: true)
            clearComposing()
            return
        }
        if key.hasPrefix("__following__") {
            let word = String(key.dropFirst("__following__".count))
            lastDeletedText = ""
            insertTextIntoDocument(word)
            lastCommittedText = ""
            lastCommittedCode = ""
            followingCandidates = []
            refresh()
            return
        }
        switch key {
        case "__nextCharacters__":
            let pageCount = max(1, Int(ceil(Double(characterCandidates.count) / 6.0)))
            characterCandidatePage = (characterCandidatePage + 1) % pageCount
            rebuildCandidates()
        case "__nextPhrases__":
            let pageCount = max(1, Int(ceil(Double(phraseCandidates.count) / 4.0)))
            phraseCandidatePage = (phraseCandidatePage + 1) % pageCount
            rebuildCandidates()
        case "__toneFree__":
            toneFreeMode.toggle()
            UserDefaults.standard.set(toneFreeMode, forKey: "HsuKeyboard.toneFreeMode")
            clearComposing()
            if toneFreeMode {
                engine.prepareToneFreeAuxiliary { [weak self] in
                    self?.refresh()
                }
            }
        case "__mode__":
            if modeLongPressTriggered {
                modeLongPressTriggered = false
                return
            }
            if chineseMode {
                // Switching modes is never an implicit confirmation. Preserve
                // the code so the user can resume it after returning to 許氏.
                if !composing.isEmpty {
                    savedComposing = composing
                    composing = ""
                    candidates = []
                }
                chineseMode = false
            } else {
                chineseMode = true
                composing = savedComposing
                savedComposing = ""
            }
            refresh()
        case "__backspace__":
            if backspaceLongPressTriggered {
                backspaceLongPressTriggered = false
                return
            }
            if !composing.isEmpty {
                composing.removeLast()
                awaitingCandidateConfirmation = false
                refresh()
            } else {
                lastDeletedText = textDocumentProxy.documentContextBeforeInput?.last.map(String.init) ?? ""
                deleteBackwardInDocument()
                lastCommittedText = ""
                lastCommittedCode = ""
            }
        case "__space__":
            handleSpace()
        case "__return__":
            clearComposing()
            lastDeletedText = ""
            insertTextIntoDocument("\n")
        default:
            if chineseMode {
                handleChineseKey(key)
            } else {
                insertTextIntoDocument(key)
            }
        }
    }

    private func handleKeyVolumeKey(_ key: String) {
        if key == "__keyVolumeDone__" {
            keyVolumePanel.isHidden = true
            return
        }
        let raw = key.dropFirst("__keyVolume".count).dropLast(2)
        guard let value = Int(raw), let level = KeyFeedback.ClickVolume(rawValue: value) else {
            return
        }
        KeyFeedback.shared.volume = level
        refreshKeyVolumeButtons()
        // Hear the chosen level immediately; the strip stays open so the
        // neighbouring levels can be compared.
        KeyFeedback.shared.previewClick()
    }

    private func handleKeyHeightKey(_ key: String) {
        let raw = key.dropFirst("__keyHeight".count).dropLast(2)
        guard let value = Int(raw), let height = KeyHeight(rawValue: value) else {
            return
        }
        applyKeyHeight(height, animated: true)
        refreshKeyHeightButtons()
    }

    private func handleChineseKey(_ key: String) {
        guard key.count == 1 else { return }
        lastDeletedText = ""

        // The dictionary is parsed in the background at appearance. Keep keys
        // in the composing buffer until it is ready instead of typing Latin or
        // committing an empty candidate.
        if !engine.isLoaded {
            composing += key
            refresh()
            return
        }

        if toneFreeMode {
            handleToneFreeKey(key)
            return
        }

        let extended = composing + key

        // A tone completes a Hsu syllable.  The next letter must begin the
        // next sound shape even if an unrelated multi-word dictionary entry
        // happens to share the raw prefix (for example, ewj + lid → 要來).
        let endsWithTone = composing.last == "_" || composing.last.flatMap { toneMarks[$0] } != nil
        if !candidates.isEmpty && !endsWithTone && engine.hasPrefix(for: extended) {
            composing = extended
            refresh()
            return
        }
        if !candidates.isEmpty {
            awaitingCandidateConfirmation = true
            refresh()
            return
        }

        let nextCode = composing + key
        if engine.hasPrefix(for: nextCode) {
            composing = nextCode
            refresh()
        } else if composing.isEmpty {
            insertTextIntoDocument(key)
        } else if engine.hasPrefix(for: key) {
            commitFirst()
            composing = key
            refresh()
        } else {
            commitFirst()
            insertTextIntoDocument(key)
            clearComposing()
        }
    }

    private func handleToneFreeKey(_ key: String) {
        // The 免調-only indices are built on demand the first time the mode is
        // used. Buffer keys until they are ready, like the initial dictionary
        // load, rather than treating the stream as invalid.
        if !engine.isToneFreeAuxiliaryReady {
            composing += key
            refresh()
            engine.prepareToneFreeAuxiliary { [weak self] in
                self?.refresh()
            }
            return
        }
        // A tone-free stream has no explicit syllable boundary. Keep extending
        // whenever the dictionary's tone-free index permits it, then ask for a
        // manual choice only when the stream can no longer continue safely.
        let extended = composing + key
        if !candidates.isEmpty && engine.hasToneFreePrefix(for: extended) {
            composing = extended
            refresh()
            return
        }
        if !candidates.isEmpty {
            awaitingCandidateConfirmation = true
            refresh()
            return
        }

        let nextCode = composing + key
        if engine.hasToneFreePrefix(for: nextCode) {
            composing = nextCode
            refresh()
        } else if composing.isEmpty {
            insertTextIntoDocument(key)
        } else if engine.hasToneFreePrefix(for: key) {
            commitFirst()
            composing = key
            refresh()
        } else {
            commitFirst()
            insertTextIntoDocument(key)
            clearComposing()
        }
    }

    private func handleSpace() {
        lastDeletedText = ""
        if !engine.isLoaded {
            if composing.isEmpty {
                insertTextIntoDocument(" ")
            } else {
                composing += "_"
                refresh()
            }
            return
        }
        // Once candidates are visible, Space confirms the default candidate
        // rather than starting a new phrase code.
        if !candidates.isEmpty {
            awaitingCandidateConfirmation = false
            commitFirst(learn: true)
            clearComposing()
            return
        }

        if toneFreeMode {
            if !engine.isToneFreeAuxiliaryReady && !composing.isEmpty {
                refresh()
                return
            }
            insertTextIntoDocument(" ")
            clearComposing()
            return
        }

        let extended = composing + "_"
        if !composing.isEmpty && engine.hasPrefix(for: extended) {
            composing = extended
            refresh()
        } else {
            commitFirst()
            insertTextIntoDocument(" ")
            clearComposing()
        }
    }

    private func commitFirst(learn: Bool = false) {
        if let first = candidates.first {
            commit(first, learn: learn)
        }
    }

    /// Cycles the first three same-sound candidates for the character at the
    /// cursor. Requires that character to be the one this keyboard just
    /// committed, so the Hsu code that produced it is known.
    private func cycleHomophone() -> Bool {
        guard composing.isEmpty,
              engine.isLoaded,
              lastCommittedText.count == 1,
              let before = textDocumentProxy.documentContextBeforeInput,
              before.last == lastCommittedText.first,
              !lastCommittedCode.isEmpty else { return false }
        let code = lastCommittedCode
        let choices = toneFreeMode
            ? engine.toneFreeCandidates(for: code)
            : engine.candidates(for: code)
        let firstThree = Array(choices.prefix(3))
        guard firstThree.count > 1,
              let index = firstThree.firstIndex(of: lastCommittedText) else { return false }
        let next = firstThree[(index + 1) % firstThree.count]
        let context = String(before.dropLast())
        deleteBackwardInDocument()
        languageModel.learn(selection: next, code: code, context: context)
        insertTextIntoDocument(next)
        lastCommittedText = next
        lastDeletedText = ""
        refresh()
        return true
    }

    /// Sends text to the host app and forgets the cached document context,
    /// which is now stale.
    private func insertTextIntoDocument(_ text: String) {
        textDocumentProxy.insertText(text)
        documentContextCache = nil
    }

    private func deleteBackwardInDocument() {
        textDocumentProxy.deleteBackward()
        documentContextCache = nil
    }

    /// Host-document text before the cursor.
    ///
    /// `documentContextBeforeInput` is an inter-process call; reading it on
    /// every keystroke made typing feel laggy. The value only changes when the
    /// document changes, so it is cached and dropped by our own edits. It is
    /// also re-read after two seconds, which covers cursor moves made in the
    /// host app without the keyboard being told.
    private func documentContext() -> String? {
        if let cache = documentContextCache,
           Date().timeIntervalSince(cache.date) < 2 {
            return cache.value
        }
        let value = textDocumentProxy.documentContextBeforeInput
        documentContextCache = (value, Date())
        return value
    }

    private func commit(_ word: String, learn: Bool = false) {
        lastCommittedCode = composing
        lastCommittedText = word
        if learn {
            languageModel.learn(
                selection: word,
                code: composing,
                context: documentContext()
            )
        }
        insertTextIntoDocument(word)
    }

    private func clearComposing() {
        composing = ""
        characterCandidatePage = 0
        phraseCandidatePage = 0
        candidatePageCode = ""
        awaitingCandidateConfirmation = false
        refresh()
    }

    private func phoneticComposition() -> String {
        let chars = Array(composing)
        return chars.enumerated().map { index, ch in
            if ch == "_" { return "ˉ" }
            let prefix = String(chars[..<index])
            let next = index + 1 < chars.count ? chars[index + 1] : nil
            return bopomofoLabel(for: ch, code: prefix, next: next)
        }.joined()
    }

    private func refresh() {
        if candidatePageCode != composing {
            characterCandidatePage = 0
            phraseCandidatePage = 0
            candidatePageCode = composing
        }
        let exactCandidates = composing.isEmpty
            ? []
            : toneFreeMode
                ? engine.toneFreeCandidates(for: composing)
                : engine.candidates(for: composing)
        // A one-key prefix is both expensive and too broad for useful phrase
        // prediction. Start word prediction after the second key, while
        // keeping same-sound character lookup immediate.
        let shouldPredictPhrases = composing.count >= 2
        let mobilePhraseCandidates = toneFreeMode && shouldPredictPhrases
            ? engine.mobileToneFreePhraseCandidates(startingWith: composing)
            : []
        let pretrainedPhraseCandidates = toneFreeMode && shouldPredictPhrases
            ? engine.pretrainedToneFreePhraseCandidates(for: composing)
            : []
        let dictionaryPhraseCandidates = exactCandidates.isEmpty || !shouldPredictPhrases
            ? []
            : engine.meaningfulPhraseCandidates(startingWith: exactCandidates)
        // Keep exact candidates separate from meaningful, dictionary-backed
        // phrase suggestions. Do not synthesize arbitrary character chains.
        let phraseOnly = (mobilePhraseCandidates + pretrainedPhraseCandidates + dictionaryPhraseCandidates).reduce(into: [String]()) { results, candidate in
            guard !exactCandidates.contains(candidate), !results.contains(candidate) else { return }
            results.append(candidate)
        }
        let context = documentContext()
        characterCandidates = languageModel.rank(
            exactCandidates,
            code: composing,
            context: context
        )
        phraseCandidates = languageModel.rank(
            phraseOnly,
            code: composing,
            context: context
        )
        // Space confirms the first character candidate when available. A
        // phrase is never inserted merely because it ranked highly.
        candidates = characterCandidates + phraseCandidates
        pendingHint = ""
        pendingFull = ""
        if chineseMode && !composing.isEmpty {
            // In 注音 mode the exact code usually has no phrase entry, so also
            // try the tone-free surface (jen_jen_ -> jenjen -> 斤斤 -> 計較).
            // Both indexes are built in the background at appearance, so this
            // does not stall a keystroke.
            var hintSources = characterCandidates + phraseCandidates
            if !toneFreeMode {
                hintSources += engine.mobileToneFreePhraseCandidates(startingWith: composing)
                hintSources += engine.toneFreeCandidates(for: composing)
            }
            var seen: Set<String> = []
            let hintCandidates = hintSources
                .filter { $0.count > 1 && seen.insert($0).inserted }
                .prefix(8)
            if let hint = engine.firstFollowingHint(
                after: composing,
                candidates: Array(hintCandidates)
            ) {
                pendingHint = "\(hint.candidate) → \(hint.next)"
                pendingFull = hint.candidate + hint.next
            }
        }
        continuationButton.setTitle(pendingHint, for: .normal)
        continuationButton.isHidden = pendingHint.isEmpty
        // Do not reserve empty candidate rows. At rest the keyboard starts
        // directly with its compact status/keys; rows appear only while a
        // code has real choices to show.
        characterCandidateScrollView.isHidden = characterCandidates.isEmpty
        phraseCandidateScrollView.isHidden = phraseCandidates.isEmpty
        toneFreeButton?.setTitle(toneFreeMode ? "免調 ✓" : "免調", for: .normal)
        toneFreeButton?.backgroundColor = toneFreeMode
            ? UIColor.systemBlue.withAlphaComponent(0.18)
            : UIColor.systemGray4
        toneFreeButton?.setTitleColor(toneFreeMode ? .systemBlue : .label, for: .normal)
        let baseStatus = chineseMode
            ? composing.isEmpty
                ? "就緒"
                : toneFreeMode
                    ? "\(composing)  ·  \(candidates.count) 候選"
                    : "\(phoneticComposition())  ·  \(composing)  ·  \(candidates.count) 候選"
            : "EN"
        statusLabel.text = awaitingCandidateConfirmation
            ? "\(baseStatus)  ·  點候選或按空格確認"
            : baseStatus
        if practiceMode { statusLabel.text = (statusLabel.text ?? "") + "  ·  練習" }
        if composing.isEmpty && !lastCommittedText.isEmpty {
            followingCandidates = engine.followingWords(
                after: lastCommittedCode, text: lastCommittedText
            )
        } else {
            followingCandidates = []
        }
        followingCandidateScrollView.isHidden = followingCandidates.isEmpty
        rebuildFollowingRow()
        rebuildCandidates()
        let nextCharacters: Set<Character>
        if chineseMode {
            nextCharacters = toneFreeMode
                ? engine.nextToneFreeCharacters(for: composing)
                : engine.nextCharacters(for: composing)
        } else {
            nextCharacters = []
        }
        updateSoundKeyAppearance(nextCharacters: nextCharacters)
        updateToneKeyAppearance(nextCharacters: nextCharacters)
        updateModeAppearance()
    }
}

extension KeyboardViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Let the candidate scroll view keep scrolling while the pan recognizer
        // also watches for a lift on a candidate.
        return true
    }
}
