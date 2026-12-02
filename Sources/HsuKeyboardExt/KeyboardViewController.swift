import UIKit

private final class KeyboardButton: UIButton {
    var inputKey = ""
}

/// A Custom Keyboard implementing the Hsu (許氏) Bopomofo layout.
///
/// Typing letters builds a keystroke code; the code is looked up in the
/// generated libchewing-derived table. Tone keys are space (1st), d (2nd),
/// f (3rd), j (4th) and s (neutral). Q or the 中/EN button switches to a
/// plain Latin mode.
final class KeyboardViewController: UIInputViewController {

    private let engine = HsuEngine()
    private let languageModel = HsuLanguageModel()
    private var composing = ""
    private var candidates: [String] = []
    private var chineseMode = true

    private let statusLabel = UILabel()
    private let candidateScrollView = UIScrollView()
    private let candidateStack = UIStackView()
    private let rowsStack = UIStackView()
    private var letterButtons: [Character: KeyboardButton] = [:]
    private var firstToneButton: KeyboardButton?

    private let letterRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private let toneMarks: [Character: String] = [
        "s": "˙", "d": "ˊ", "f": "ˇ", "j": "ˋ",
    ]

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
        toolbar.addArrangedSubview(mode)
        let backspace = makeButton("⌫", inputKey: "__backspace__")
        toolbar.addArrangedSubview(backspace)
        let space = makeButton("空格 / 一聲", inputKey: "__space__")
        firstToneButton = space
        toolbar.addArrangedSubview(space)
        let ret = makeButton("換行", inputKey: "__return__")
        toolbar.addArrangedSubview(ret)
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
        let shown = Array(candidates.prefix(60))
        if shown.isEmpty && !composing.isEmpty {
            let label = UILabel()
            label.text = "無候選字  \(composing)"
            label.textColor = .secondaryLabel
            label.font = .systemFont(ofSize: 14)
            candidateStack.addArrangedSubview(label)
            return
        }
        for word in shown {
            let button = makeButton(word, inputKey: "__candidate__\(word)")
            button.setTitleColor(.label, for: .normal)
            candidateStack.addArrangedSubview(button)
        }
    }

    private func updateToneKeyAppearance() {
        let nextCharacters = engine.nextCharacters(for: composing)
        let toneCharacters = Set(toneMarks.keys).union(["_"])
        let isChoosingTone = !composing.isEmpty
            && candidates.isEmpty
            && !nextCharacters.isEmpty
            && nextCharacters.allSatisfy { toneCharacters.contains($0) }
        for (key, mark) in toneMarks {
            guard let button = letterButtons[key] else { continue }
            let available = isChoosingTone && nextCharacters.contains(key)
            button.setTitle(isChoosingTone ? mark : String(key), for: .normal)
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.textAlignment = .center
            button.titleLabel?.font = .systemFont(ofSize: isChoosingTone ? 22 : 17)
            button.isEnabled = !isChoosingTone || available
            button.setTitleColor(
                isChoosingTone ? (available ? .systemBlue : .secondaryLabel) : .label,
                for: .normal
            )
            button.backgroundColor = available ? UIColor.systemYellow.withAlphaComponent(0.25) : UIColor.systemBackground
        }

        let firstToneAvailable = isChoosingTone && nextCharacters.contains("_")
        firstToneButton?.isEnabled = !isChoosingTone || firstToneAvailable
        firstToneButton?.setTitle(isChoosingTone ? "ˉ" : "空格 / 一聲", for: .normal)
        firstToneButton?.titleLabel?.font = .systemFont(ofSize: isChoosingTone ? 22 : 17)
        firstToneButton?.setTitleColor(
            isChoosingTone ? (firstToneAvailable ? .systemBlue : .secondaryLabel) : .label,
            for: .normal
        )
        firstToneButton?.backgroundColor = firstToneAvailable
            ? UIColor.systemYellow.withAlphaComponent(0.25)
            : UIColor.systemBackground
    }

    // MARK: - Input handling

    @objc private func keyTapped(_ sender: UIButton) {
        let key = (sender as? KeyboardButton)?.inputKey ?? ""
        if key.hasPrefix("__candidate__") {
            let word = String(key.dropFirst("__candidate__".count))
            commit(word, learn: true)
            clearComposing()
            return
        }
        switch key {
        case "__mode__":
            chineseMode.toggle()
            clearComposing()
            refresh()
        case "__backspace__":
            if !composing.isEmpty {
                composing.removeLast()
                refresh()
            } else {
                textDocumentProxy.deleteBackward()
            }
        case "__space__":
            handleSpace()
        case "__return__":
            clearComposing()
            textDocumentProxy.insertText("\n")
        default:
            if chineseMode {
                handleChineseKey(key)
            } else {
                textDocumentProxy.insertText(key)
            }
        }
    }

    private func handleChineseKey(_ key: String) {
        guard key.count == 1 else { return }

        let extended = composing + key

        // A visible candidate may also be the first part of a longer word.
        // Prefer continuing a valid dictionary code (for example, zj → zjjef
        // for 自己).  If it cannot continue, accept the default and begin the
        // next sound shape instead.
        if !candidates.isEmpty && engine.hasPrefix(for: extended) {
            composing = extended
            refresh()
            return
        }
        if !candidates.isEmpty {
            commitFirst()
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

    private func handleSpace() {
        // Once candidates are visible, Space confirms the default candidate
        // rather than starting a new phrase code.
        if !candidates.isEmpty {
            commitFirst(learn: true)
            clearComposing()
            return
        }

        let extended = composing + "_"
        if !composing.isEmpty && engine.hasPrefix(for: extended) {
            composing = extended
            refresh()
        } else {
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

    private func commit(_ word: String, learn: Bool = false) {
        if learn {
            languageModel.learn(selection: word, context: textDocumentProxy.documentContextBeforeInput)
        }
        textDocumentProxy.insertText(word)
    }

    private func clearComposing() {
        composing = ""
        refresh()
    }

    private func refresh() {
        let exactCandidates = composing.isEmpty ? [] : engine.candidates(for: composing)
        let phraseCandidates = exactCandidates.isEmpty
            ? []
            : engine.phraseCandidates(startingWith: composing)
        // Keep the direct first character first, then surface phrase
        // completions before the remaining same-sound characters.
        let firstExact = Array(exactCandidates.prefix(1))
        let phraseOnly = phraseCandidates.filter { !exactCandidates.contains($0) }
        let remainingExact = exactCandidates.dropFirst().filter { !phraseOnly.contains($0) }
        let rawCandidates = firstExact + phraseOnly + remainingExact
        candidates = languageModel.rank(
            rawCandidates,
            code: composing,
            context: textDocumentProxy.documentContextBeforeInput
        )
        statusLabel.text = chineseMode
            ? "許氏注音  ·  \(composing)  ·  \(candidates.count) 候選"
            : "英文字母  ·  Q 切回許氏"
        rebuildCandidates()
        updateToneKeyAppearance()
    }
}
