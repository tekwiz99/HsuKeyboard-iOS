# HsuKeyboard

An iOS prototype of the Hsu (許氏) Bopomofo keyboard.

It keeps the familiar QWERTY/許氏 key codes while adding mobile-oriented input:

- **Continuous input** — a valid longer code continues composing instead of committing too early.
- **One-syllable phrase suggestions** — completing a first syllable can suggest longer words, such as `自己` or `便宜`.
- **Adaptive ranking** — confirmed candidates are learned locally to improve future ordering.
- **Tone stage** — when only tones remain, the relevant keys show `˙`, `ˊ`, `ˇ`, `ˋ`, and `ˉ`.

All candidate lookup and adaptive learning run on device. The current learner stores only local selection counts; it does not upload typed text or require Full Access.

## Build and install

Requirements: Swift toolchain, `xtool`, a signing-capable Apple development setup, and an iPhone connected by USB.

```bash
xtool dev run --usb
```

After installation, enable **許氏鍵盤** in **Settings → General → Keyboard → Keyboards → Add New Keyboard**. Trust the development certificate in **Settings → General → VPN & Device Management** if iOS requests it.

## Project layout

- `Sources/HsuKeyboardExt/KeyboardViewController.swift` — keyboard UI and composition flow.
- `Sources/HsuKeyboardExt/HsuEngine.swift` — Hsu code lookup and phrase completion.
- `Sources/HsuKeyboardExt/HsuLanguageModel.swift` — local adaptive n-gram ranking.
- `Sources/HsuKeyboardExt/hsu-dict.json` — candidate dictionary.
- `MODEL.md` — optional Core ML reranker interface.

## Status

This is an experimental prototype. The Core ML hook has no trained model bundled yet; the keyboard currently falls back to its local statistical learner.
