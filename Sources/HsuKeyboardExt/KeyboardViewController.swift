import UIKit

private final class KeyboardButton: UIButton {
    var inputKey = ""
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
    private var savedComposing = ""
    private var awaitingCandidateConfirmation = false
    private var pendingAutomaticCommit: (word: String, context: String?)?
    private var candidatePage = 0
    private var candidatePageCode = ""
    private var modeLongPressTriggered = false
    private var backspaceLongPressTriggered = false

    private let statusLabel = UILabel()
    private let candidateScrollView = UIScrollView()
    private let candidateStack = UIStackView()
    private let rowsStack = UIStackView()
    private var letterButtons: [Character: KeyboardButton] = [:]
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
        buildUI()
        refresh()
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

        statusLabel.textAlignment = .left
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabel
        statusLabel.heightAnchor.constraint(equalToConstant: 20).isActive = true
        root.addArrangedSubview(statusLabel)

        candidateScrollView.showsHorizontalScrollIndicator = false
        candidateScrollView.heightAnchor.constraint(equalToConstant: 40).isActive = true
        candidateScrollView.addSubview(candidateStack)
        candidateStack.axis = .horizontal
        candidateStack.spacing = 4
        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            candidateStack.leadingAnchor.constraint(equalTo: candidateScrollView.leadingAnchor),
            candidateStack.trailingAnchor.constraint(equalTo: candidateScrollView.trailingAnchor),
            candidateStack.topAnchor.constraint(equalTo: candidateScrollView.topAnchor),
            candidateStack.bottomAnchor.constraint(equalTo: candidateScrollView.bottomAnchor),
            candidateStack.heightAnchor.constraint(equalTo: candidateScrollView.heightAnchor),
        ])
        root.addArrangedSubview(candidateScrollView)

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
                  letterButtons[ch] = button
                rowStack.addArrangedSubview(button)
            }
            rowsStack.addArrangedSubview(rowStack)
        }

        let toolbar = UIStackView()
        toolbar.axis = .horizontal
        toolbar.spacing = 4
        toolbar.distribution = .fillEqually
        let mode = makeButton("中 / EN", inputKey: "__mode__")
        // Short press switches Chinese/English; long press reaches the globe
        // key without spending a toolbar slot.
        mode.addGestureRecognizer(UILongPressGestureRecognizer(
            target: self, action: #selector(modeLongPressed(_:))))
        toolbar.addArrangedSubview(mode)
        let space = makeButton("空格 / 一聲", inputKey: "__space__")
        firstToneButton = space
        toolbar.addArrangedSubview(space)
        let toneFree = makeButton("免調", inputKey: "__toneFree__")
        toneFreeButton = toneFree
        toolbar.addArrangedSubview(toneFree)
        let ret = makeButton("換行", inputKey: "__return__")
        toolbar.addArrangedSubview(ret)
        let backspace = makeButton("⌫", inputKey: "__backspace__")
        // Long press clears the whole composing code; a tap deletes one key.
        backspace.addGestureRecognizer(UILongPressGestureRecognizer(
            target: self, action: #selector(backspaceLongPressed(_:))))
        toolbar.addArrangedSubview(backspace)
        root.addArrangedSubview(toolbar)
    }

    private func makeButton(_ title: String, inputKey: String? = nil) -> KeyboardButton {
        let button = KeyboardButton(type: .system)
        button.inputKey = inputKey ?? title
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17)
        button.backgroundColor = UIColor.systemBackground
        button.layer.cornerRadius = 6
        button.heightAnchor.constraint(equalToConstant: 42).isActive = true
        button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        return button
    }

    private func rebuildCandidates() {
        for view in candidateStack.arrangedSubviews {
            candidateStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let pageSize = 8
        let pageCount = max(1, Int(ceil(Double(candidates.count) / Double(pageSize))))
        candidatePage = min(candidatePage, pageCount - 1)
        let start = candidatePage * pageSize
        let shown = Array(candidates.dropFirst(start).prefix(pageSize))
        if shown.isEmpty && !composing.isEmpty {
            let label = UILabel()
            label.text = "無候選字  \(composing)"
            label.textColor = .secondaryLabel
            label.font = .systemFont(ofSize: 14)
            candidateStack.addArrangedSubview(label)
            return
        }
        let context = textDocumentProxy.documentContextBeforeInput
        for (index, word) in shown.enumerated() {
            let button = makeButton(word, inputKey: "__candidate__\(word)")
            button.setTitleColor(.label, for: .normal)
            if start == 0 && index == 0 && languageModel.isSafeToAutoCommit(selection: word, context: context) {
                applyHabitBreathing(to: button)
            }
            candidateStack.addArrangedSubview(button)
        }
        if candidates.count > pageSize {
            let more = makeButton("更多", inputKey: "__nextCandidates__")
            more.setTitleColor(.systemBlue, for: .normal)
            candidateStack.addArrangedSubview(more)
        }
    }

    private func applyHabitBreathing(to button: UIButton) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        button.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.14)
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0
        pulse.toValue = 1.045
        pulse.duration = 1.1
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        button.layer.add(pulse, forKey: "habitBreathing")
    }

    private func updateToneKeyAppearance() {
        let nextCharacters = toneFreeMode
            ? engine.nextToneFreeCharacters(for: composing)
            : engine.nextCharacters(for: composing)
        let toneCharacters = Set(toneMarks.keys).union(["_"])
        let isChoosingTone = !toneFreeMode
            && !composing.isEmpty
            && candidates.isEmpty
            && !nextCharacters.isEmpty
            && nextCharacters.allSatisfy { toneCharacters.contains($0) }
        for key in toneMarks.keys {
            guard let button = letterButtons[key] else { continue }
            let available = isChoosingTone && nextCharacters.contains(key)
            // Hsu is learned by key position, so the keyboard always keeps
            // its English QWERTY legends. The composition line above is the
            // live phonetic feedback instead of replacing keycaps.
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
        for (key, button) in letterButtons {
            // Tone keys receive their styling above. Every key keeps its
            // English legend; the colour is only a next-key hint.
            if isChoosingTone && toneMarks.keys.contains(key) { continue }
            let available = canContinue && nextCharacters.contains(key)
            button.setTitle(String(key), for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 17)
            button.backgroundColor = available
                ? UIColor.systemBlue.withAlphaComponent(0.16)
                : UIColor.systemBackground
            button.setTitleColor(available ? .systemBlue : .label, for: .normal)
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

    private func updateSoundKeyAppearance() {
        let nextCharacters = toneFreeMode
            ? engine.nextToneFreeCharacters(for: composing)
            : engine.nextCharacters(for: composing)
        let toneCharacters = Set(toneMarks.keys).union(["_"])
        let isChoosingSound = chineseMode
            && !composing.isEmpty
            && candidates.isEmpty
            && !nextCharacters.isEmpty
            && !nextCharacters.allSatisfy { toneCharacters.contains($0) }

        for (key, button) in letterButtons {
            let isAvailable = nextCharacters.contains(key)
            button.setTitle(String(key), for: .normal)
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.textAlignment = .center
            button.titleLabel?.font = .systemFont(ofSize: 17)
            button.isEnabled = true
            button.setTitleColor(
                isChoosingSound && isAvailable ? .systemBlue : .label,
                for: .normal
            )
            button.backgroundColor = isChoosingSound && isAvailable
                ? UIColor.systemYellow.withAlphaComponent(0.15)
                : UIColor.systemBackground
        }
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
        guard !composing.isEmpty else { return }
        composing = ""
        refresh()
    }

    // MARK: - Input handling

    @objc private func keyTapped(_ sender: UIButton) {
        let key = (sender as? KeyboardButton)?.inputKey ?? ""
        if key.hasPrefix("__candidate__") {
            let word = String(key.dropFirst("__candidate__".count))
            pendingAutomaticCommit = nil
            awaitingCandidateConfirmation = false
            commit(word, learn: true)
            clearComposing()
            return
        }
        switch key {
        case "__nextCandidates__":
            let pageCount = max(1, Int(ceil(Double(candidates.count) / 8.0)))
            candidatePage = (candidatePage + 1) % pageCount
            rebuildCandidates()
        case "__toneFree__":
            toneFreeMode.toggle()
            UserDefaults.standard.set(toneFreeMode, forKey: "HsuKeyboard.toneFreeMode")
            pendingAutomaticCommit = nil
            clearComposing()
        case "__mode__":
            if modeLongPressTriggered {
                modeLongPressTriggered = false
                return
            }
            if chineseMode {
                pendingAutomaticCommit = nil
                // Never lose a completed candidate to an accidental mode tap.
                if !candidates.isEmpty {
                    commitFirst(learn: true)
                    composing = ""
                    candidates = []
                } else if !composing.isEmpty {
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
                if let pendingAutomaticCommit {
                    languageModel.rejectAutomaticCommit(
                        selection: pendingAutomaticCommit.word,
                        context: pendingAutomaticCommit.context
                    )
                    self.pendingAutomaticCommit = nil
                }
                textDocumentProxy.deleteBackward()
            }
        case "__space__":
            handleSpace()
        case "__return__":
            pendingAutomaticCommit = nil
            clearComposing()
            textDocumentProxy.insertText("\n")
        default:
            if chineseMode {
                handleChineseKey(key)
            } else {
                pendingAutomaticCommit = nil
                textDocumentProxy.insertText(key)
            }
        }
    }

    private func handleChineseKey(_ key: String) {
        guard key.count == 1 else { return }

        if toneFreeMode {
            handleToneFreeKey(key)
            return
        }

        // After the first key of the next sound shape has been accepted, the
        // prior automatic commit is no longer an immediate correction target.
        if !composing.isEmpty {
            pendingAutomaticCommit = nil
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
            guard automaticallyCommitFirstIfTrusted() else {
                awaitingCandidateConfirmation = true
                refresh()
                return
            }
            composing = ""
            candidates = []
        }

        let nextCode = composing + key
        if engine.hasPrefix(for: nextCode) {
            composing = nextCode
            refresh()
        } else if composing.isEmpty {
            textDocumentProxy.insertText(key)
        } else if engine.hasPrefix(for: key) {
            commitFirst()
            composing = key
            refresh()
        } else {
            commitFirst()
            textDocumentProxy.insertText(key)
            clearComposing()
        }
    }

    private func handleToneFreeKey(_ key: String) {
        // A tone-free stream has no explicit syllable boundary. Keep extending
        // whenever the dictionary's tone-free index permits it, then ask for a
        // manual choice only when the stream can no longer continue safely.
        if !composing.isEmpty {
            pendingAutomaticCommit = nil
        }

        // 免調 can still accept a familiar legacy tone tap when it completes
        // the current sound. For example, `be` already means 比／筆 here, but
        // a user with the old muscle memory may finish it as `bef`. Only
        // absorb the key when the tone-explicit lookup is an exact hit, so an
        // actual next syllable beginning with f/d/j/s remains available.
        if let toneKey = key.first,
           toneMarks[toneKey] != nil,
           !engine.candidates(for: composing + key).isEmpty {
            awaitingCandidateConfirmation = false
            refresh()
            return
        }

        let extended = composing + key
        if !candidates.isEmpty && engine.hasToneFreePrefix(for: extended) {
            composing = extended
            refresh()
            return
        }
        if !candidates.isEmpty {
            guard automaticallyCommitFirstIfTrusted() else {
                awaitingCandidateConfirmation = true
                refresh()
                return
            }
            composing = ""
            candidates = []
        }

        let nextCode = composing + key
        if engine.hasToneFreePrefix(for: nextCode) {
            composing = nextCode
            refresh()
        } else if composing.isEmpty {
            textDocumentProxy.insertText(key)
        } else if engine.hasToneFreePrefix(for: key) {
            commitFirst()
            composing = key
            refresh()
        } else {
            commitFirst()
            textDocumentProxy.insertText(key)
            clearComposing()
        }
    }

    private func handleSpace() {
        // Once candidates are visible, Space confirms the default candidate
        // rather than starting a new phrase code.
        if !candidates.isEmpty {
            pendingAutomaticCommit = nil
            awaitingCandidateConfirmation = false
            commitFirst(learn: true)
            clearComposing()
            return
        }

        if toneFreeMode {
            pendingAutomaticCommit = nil
            textDocumentProxy.insertText(" ")
            clearComposing()
            return
        }

        let extended = composing + "_"
        if !composing.isEmpty && engine.hasPrefix(for: extended) {
            composing = extended
            refresh()
        } else {
            pendingAutomaticCommit = nil
            commitFirst()
            textDocumentProxy.insertText(" ")
            clearComposing()
        }
    }

    private func commitFirst(learn: Bool = false) {
        if let first = candidates.first {
            commit(first, learn: learn)
        }
    }

    private func automaticallyCommitFirstIfTrusted() -> Bool {
        guard let first = candidates.first else { return true }
        let context = textDocumentProxy.documentContextBeforeInput
        guard languageModel.isSafeToAutoCommit(selection: first, context: context) else {
            return false
        }
        commit(first)
        pendingAutomaticCommit = (first, context)
        awaitingCandidateConfirmation = false
        return true
    }

    private func commit(_ word: String, learn: Bool = false) {
        if learn {
            languageModel.learn(selection: word, context: textDocumentProxy.documentContextBeforeInput)
        }
        textDocumentProxy.insertText(word)
    }

    private func clearComposing() {
        composing = ""
        candidatePage = 0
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
            candidatePage = 0
            candidatePageCode = composing
        }
        let exactCandidates = composing.isEmpty
            ? []
            : toneFreeMode
                ? engine.toneFreeCandidates(for: composing)
                : engine.candidates(for: composing)
        let phraseCandidates = exactCandidates.isEmpty
            ? []
            : toneFreeMode
                ? engine.toneFreePhraseCandidates(startingWith: composing)
                : engine.phraseCandidates(startingWith: composing)
        // A full phrase need not already exist in the static table.  In
        // tone-free mode, combine valid sound-shape segmentations as a small
        // fallback lattice, so `ewli` can still offer 要來.  These remain
        // candidates only; the keyboard never commits a model guess blindly.
        let composedCandidates = toneFreeMode
            ? engine.toneFreeComposedCandidates(for: composing)
            : []
        // Keep every exact same-sound character ahead of phrase shortcuts.
        // Otherwise a long phrase list can make a common lower-ranked
        // homophone impossible to discover in the candidate strip.
        let phraseOnly = (phraseCandidates + composedCandidates).reduce(into: [String]()) { results, candidate in
            guard !exactCandidates.contains(candidate), !results.contains(candidate) else { return }
            results.append(candidate)
        }
        let rawCandidates = exactCandidates + phraseOnly
        candidates = languageModel.rank(
            rawCandidates,
            code: composing,
            context: textDocumentProxy.documentContextBeforeInput,
            useNeuralReranker: toneFreeMode
        )
        toneFreeButton?.setTitle(toneFreeMode ? "免調 ✓" : "免調", for: .normal)
        let baseStatus = chineseMode
            ? composing.isEmpty
                ? toneFreeMode ? "許氏免調  ·  就緒" : "許氏注音  ·  就緒"
                : toneFreeMode
                    ? "許氏免調  ·  \(composing)  ·  \(candidates.count) 候選"
                    : "許氏注音  ·  \(phoneticComposition())  ·  \(composing)  ·  \(candidates.count) 候選"
            : "英文字母  ·  中 / EN 切回許氏"
        statusLabel.text = awaitingCandidateConfirmation
            ? "\(baseStatus)  ·  點候選或按空格確認"
            : baseStatus
        rebuildCandidates()
        updateSoundKeyAppearance()
        updateToneKeyAppearance()
    }
}
