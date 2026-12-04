# HsuKeyboard

An iOS prototype of the Hsu (許氏) Bopomofo keyboard.

這是一個 iOS 許氏注音鍵盤原型，保留 QWERTY／許氏鍵碼，同時針對手機輸入加入連打與詞組預測。

It keeps the familiar QWERTY/許氏 key codes while adding mobile-oriented input:

- **Continuous input** — completed tones delimit syllables; unfinished sound shapes continue composing instead of committing too early.
- **One-syllable phrase suggestions** — completing a first syllable can suggest longer words, such as `自己` or `便宜`.
- **Adaptive ranking** — confirmed candidates are learned locally to improve future ordering.
- **Habit breathing** — a frequently confirmed top candidate can gently pulse as a local confidence cue; it respects Reduce Motion.
- **Sound-selection stage** — after an initial, sound keys show their Bopomofo symbols (for example, `e` becomes `ㄧ`, `w` becomes `ㄠ`, and `i` becomes `ㄞ`); valid choices are highlighted.
- **Tone stage** — when only tones remain, the relevant keys show `˙`, `ˊ`, `ˇ`, `ˋ`, and `ˉ`.

All candidate lookup and adaptive learning run on device. The current learner stores only local selection counts; it does not upload typed text or require Full Access.

## Data source / 資料來源

`Sources/HsuKeyboardExt/hsu-dict.json` is generated from the Hsu (許氏) key-code tables derived from [libchewing](https://github.com/chewing/libchewing) and [libchewing-data](https://github.com/chewing/libchewing-data) (`dict/chewing/word.csv` and `tsi.csv`). libchewing is licensed under **LGPL-2.1-or-later**; see its `COPYING`. Only the generated data is bundled here (including the small subset embedded in the demo); no libchewing source code is included.

`Sources/HsuKeyboardExt/hsu-dict.json` 是從 [libchewing](https://github.com/chewing/libchewing) 與 [libchewing-data](https://github.com/chewing/libchewing-data) 的許氏鍵碼資料（`dict/chewing/word.csv`、`tsi.csv`）轉換產生。libchewing 採 **LGPL-2.1-or-later** 授權，詳見其 `COPYING`。本專案只內嵌產生的資料（包含 demo 的示範子集），不含 libchewing 原始碼。

## Demo / 輸入流程展示

The interactive browser demo reproduces the iOS keyboard flow: [demos/hsu-ios-flow-demo.html](demos/hsu-ios-flow-demo.html). Open the file in a browser; append `?demo=phrase`, `?demo=tone`, `?demo=space`, `?demo=jjlewd`, `?demo=keyi`, `?demo=yichang`, or `?demo=de` to auto-play a flow.

互動式網頁 demo 重現 iOS 鍵盤的輸入流程：[demos/hsu-ios-flow-demo.html](demos/hsu-ios-flow-demo.html)。用瀏覽器開啟即可操作；網址加上 `?demo=phrase`、`?demo=tone`、`?demo=space`、`?demo=jjlewd`、`?demo=keyi`、`?demo=yichang` 或 `?demo=de` 會自動播放對應流程。

Continuous input and one-syllable phrase suggestions (`zj → zjjef → 自己`). Highlighted keys show their primary Bopomofo label.
連續輸入與一音組詞（`zj → zjjef → 自己`）；亮起的鍵會顯示主要注音。

![Continuous input demo](docs/demo-phrase.png)

Tone stage: when only tones remain, `s d f j` and the space key show `˙ ˊ ˇ ˋ ˉ`.
聲調階段：只剩聲調可選時，`s d f j` 與空格顯示 `˙ ˊ ˇ ˋ ˉ`。

![Tone stage demo](docs/demo-tone.png)

Highlighted keys use context-aware Bopomofo labels: in `jjlewd` (治療) the `e` after `jjl` shows `ㄧ`, and in `kgfef` (可以) the `e` after the tone `f` is a new zero-initial `ㄧ`. A lone `e`/`x`/`u` is already a medial, so the next `e` is `ㄝ` (as in `eef` 也, `uej` 月). For `c`/`v` an embedded character-to-initial table (`HsuReadings.swift`) picks the most frequent candidate reading at the current syllable position: in `e_vkf` (一場), `出` (287 occurrences) makes `v` show `ㄔ`. Keys such as `a` (`ㄘ` / `ㄟ`) and `m` (`ㄇ` / `ㄢ`) follow the same structural rule.
亮起的鍵會依鍵碼上下文顯示注音：`jjlewd`（治療）走到 `jjl` 時，下一個 `e` 顯示 `ㄧ`；`kgfef`（可以）在聲調 `f` 後重置，下一個 `e` 也是新音節的 `ㄧ`。單獨的 `e`/`x`/`u` 已是介音，後面的 `e` 才是 `ㄝ`（如 `eef` 也、`uej` 月）。`c/v` 用內嵌的字音對照表（`HsuReadings.swift`）在目前音節位置挑最常見的候選讀音：`e_vkf`（一場）的第二字「出」出現 287 次，所以 `v` 顯示 `ㄔ`。`a`、`m` 等則依音節位置判斷。

![Context-aware key label demo: jjlewd](docs/demo-jjlewd.png)

![Context-aware key label demo: kgfef](docs/demo-keyi.png)

![Context-aware key label demo: e_vkf](docs/demo-yichang.png)

Keys already used in the current code keep the reading they produced: in `dgs` (的), `g` shows `ㄜ` and `s` shows `˙`, rather than reverting to the Latin letters.
已用在目前鍵碼上的按鍵會保留它實際產生的讀音：`dgs`（的）裡 `g` 顯示 `ㄜ`、`s` 顯示 `˙`，而不是變回英文字母。

![Used-key readings demo: dgs](docs/demo-de.png)

The demo embeds a 32-entry subset of the 25,000-entry dictionary and mirrors `KeyboardViewController.swift`; it is a visual aid, not a simulator.
Demo 內嵌正式詞庫（25,000 條）中的 32 條示範詞，流程與 `KeyboardViewController.swift` 一致；它是視覺輔助，不是模擬器。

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
- `Sources/HsuKeyboardExt/HsuReadings.swift` — compact character-to-initial table for ambiguous J/V/C labels.
- `MODEL.md` — optional Core ML reranker interface.
- `demos/hsu-ios-flow-demo.html` — interactive browser demo of the iOS input flow.
- `docs/` — screenshots embedded in this README.

## Status

This is an experimental prototype. The Core ML hook has no trained model bundled yet; the keyboard currently falls back to its local statistical learner.

## 中文說明

### 功能

- **連續輸入**：聲調會界定音節；未完成的聲形可繼續組碼，不會太早送出第一候選。
- **一音組詞**：完成第一個音後，即可顯示以該音開頭的詞組候選，例如「自己」或「便宜」。
- **本機學習**：點選候選或以空格確認後，會在手機本機記住選字偏好，改善後續排序。
- **選字呼吸**：經常確認的第一候選會以輕微呼吸提示本機信心；系統啟用「減少動態效果」時不播放動畫。
- **選音階段**：完成聲母後，音鍵會顯示注音符號，例如 `e` 顯示為 `ㄧ`、`w` 顯示為 `ㄠ`、`i` 顯示為 `ㄞ`；可接續的選項會反白。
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
