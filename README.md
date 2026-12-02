# HsuKeyboard

An iOS prototype of the Hsu (許氏) Bopomofo keyboard.

這是一個 iOS 許氏注音鍵盤原型，保留 QWERTY／許氏鍵碼，同時針對手機輸入加入連打與詞組預測。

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

## 中文說明

### 功能

- **連續輸入**：目前碼仍可延伸成較長詞碼時，鍵盤不會太早送出第一候選。
- **一音組詞**：完成第一個音後，即可顯示以該音開頭的詞組候選，例如「自己」或「便宜」。
- **本機學習**：點選候選或以空格確認後，會在手機本機記住選字偏好，改善後續排序。
- **聲調階段**：只剩聲調可選時，相關按鍵會顯示 `˙`、`ˊ`、`ˇ`、`ˋ` 與 `ˉ`。

候選查詢與學習皆在裝置本機執行；目前只儲存選字統計，不會上傳已輸入的文字，也不需要開啟「完整取用」。

### 建置與安裝

需要 Swift toolchain、`xtool`、可簽署 iOS app 的 Apple 開發環境，以及透過 USB 連接的 iPhone。

```bash
xtool dev run --usb
```

安裝完成後，前往 **設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤**，加入「許氏鍵盤」。若 iOS 要求信任開發者憑證，請至 **設定 → 一般 → VPN 與裝置管理** 完成信任。

### 目前狀態

這是實驗性原型。專案已預留 Core ML 候選排序模型的介面，但尚未內建已訓練的模型；目前以本機統計學習作為候選排序後備。
