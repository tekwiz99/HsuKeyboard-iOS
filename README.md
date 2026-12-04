# HsuKeyboard

An iOS prototype of the Hsu (許氏) Bopomofo keyboard.

這是一個 iOS 許氏注音鍵盤原型，保留 QWERTY／許氏鍵碼，同時針對手機輸入加入連打與詞組預測。

It keeps the familiar QWERTY/許氏 key codes while adding mobile-oriented input:

- **Safe continuous input** — completed tones delimit syllables. A candidate becomes eligible for automatic continuation only after explicit local confirmations; an immediate backspace revokes that trust until it is confirmed again.
- **One-syllable phrase suggestions** — completing a first syllable can suggest longer words, such as `自己` or `便宜`.
- **Findable candidates** — exact same-sound characters come before phrase shortcuts; eight candidates are shown at a time and **More** cycles through additional pages.
- **Adaptive ranking** — confirmed candidates are learned locally to improve future ordering.
- **Tone-free Hsu continuous typing** — tap **免調** to omit `s d f j` and Space tones. The keyboard segments valid Hsu sound shapes (for example, `ewli` can offer 「要來」) and uses a tiny local candidate reranker.
- **Habit breathing** — a safe automatic candidate can gently pulse as a local confidence cue; it respects Reduce Motion.
- **Instant phonetic feedback** — English QWERTY keycaps stay fixed while the composition line shows Bopomofo, Hsu code, tones, and valid next-key hints.

All candidate lookup and adaptive learning run on device. The learner stores only local selection and immediate-auto-correction counts; it does not upload typed text or require Full Access.

## Bundled candidate reranker / 內建候選排序模型

Tone-free mode bundles the 4.5 MB `sentence-model.safetensors` weight from [chinese-ime-lm](https://github.com/metasequoiaime/chinese-ime-lm), plus its Apache-2.0 reference FFI compiled into an iOS arm64 static library. It ranks at most nine dictionary/segmentation candidates already produced by the Hsu engine; it does not generate arbitrary text, send keystrokes over the network, or replace the keyboard's dictionary.

免調模式內建 [chinese-ime-lm](https://github.com/metasequoiaime/chinese-ime-lm) 的 4.5 MB `sentence-model.safetensors` 權重，以及其編譯為 iOS arm64 靜態函式庫的 Apache-2.0 參考 FFI。模型只會重排許氏引擎已產生的至多九個候選，不會自由生成文字、不會把按鍵傳上網，也不會取代許氏詞典。

The model's Apache-2.0 license and required corpus attribution are retained in `ThirdPartyNotices/`. The bundled weight declares C4 Chinese (ODC-BY) and LCCC (MIT) attribution in its safetensors metadata.

模型的 Apache-2.0 授權與必要語料署名保留在 `ThirdPartyNotices/`。隨附權重的 safetensors 中繼資料標示 C4 中文部分（ODC-BY）與 LCCC（MIT）的署名。

## Data source / 資料來源

`Sources/HsuKeyboardExt/hsu-dict.json` is generated from the Hsu (許氏) key-code tables derived from [libchewing](https://github.com/chewing/libchewing) and [libchewing-data](https://github.com/chewing/libchewing-data) (`dict/chewing/word.csv` and `tsi.csv`). libchewing is licensed under **LGPL-2.1-or-later**; see its `COPYING`. Only the generated data is bundled here (including the small subset embedded in the demo); no libchewing source code is included.

`Sources/HsuKeyboardExt/hsu-dict.json` 是從 [libchewing](https://github.com/chewing/libchewing) 與 [libchewing-data](https://github.com/chewing/libchewing-data) 的許氏鍵碼資料（`dict/chewing/word.csv`、`tsi.csv`）轉換產生。libchewing 採 **LGPL-2.1-or-later** 授權，詳見其 `COPYING`。本專案只內嵌產生的資料（包含 demo 的示範子集），不含 libchewing 原始碼。

## Demo / 輸入流程展示

The interactive browser demo reproduces the iOS keyboard flow: [demos/hsu-ios-flow-demo.html](demos/hsu-ios-flow-demo.html). Open the file in a browser; append `?demo=phrase`, `?demo=tone`, `?demo=space`, `?demo=jjlewd`, `?demo=keyi`, `?demo=yichang`, or `?demo=de` to auto-play a flow.

互動式網頁 demo 重現 iOS 鍵盤的輸入流程：[demos/hsu-ios-flow-demo.html](demos/hsu-ios-flow-demo.html)。用瀏覽器開啟即可操作；網址加上 `?demo=phrase`、`?demo=tone`、`?demo=space`、`?demo=jjlewd`、`?demo=keyi`、`?demo=yichang` 或 `?demo=de` 會自動播放對應流程。

Continuous input and one-syllable phrase suggestions (`zj → zjjef → 自己`). Keycaps remain English QWERTY; the live composition line shows both Bopomofo and the typed Hsu code, while highlighting valid next keys.
連續輸入與一音組詞（`zj → zjjef → 自己`）。鍵帽維持英文 QWERTY；上方即時顯示注音與已按的許氏鍵碼，並以底色提示可接續的按鍵。

![Continuous input demo](docs/demo-phrase.png)

Tone stage: when only tones remain, the English `s d f j` and Space key are highlighted; the composition line immediately shows `˙ ˊ ˇ ˋ ˉ`.
聲調階段：只剩聲調可選時，英文 `s d f j` 與空格鍵會反白；聲調 `˙ ˊ ˇ ˋ ˉ` 即時顯示於上方組字列。

![Tone stage demo](docs/demo-tone.png)

The live Bopomofo composition is context-aware: in `jjlewd` (治療), `e` after `jjl` is `ㄧ`; after the tone in `kgfef` (可以), `e` starts a new zero-initial `ㄧ`. A lone `e`/`x`/`u` is already a medial, so the next `e` is `ㄝ` (as in `eef` 也 and `uej` 月). `c`/`v` use the embedded reading table (`HsuReadings.swift`) to choose the most likely initial in the current syllable.
上方即時注音會依鍵碼上下文判斷：`jjlewd`（治療）中，`jjl` 後的 `e` 是 `ㄧ`；`kgfef`（可以）在聲調 `f` 後，`e` 重設為新音節的 `ㄧ`。單獨的 `e`/`x`/`u` 已是介音，後面的 `e` 才是 `ㄝ`（如 `eef` 也、`uej` 月）。`c/v` 透過內嵌字音對照表（`HsuReadings.swift`）選擇目前音節最可能的聲母。

![Context-aware key label demo: jjlewd](docs/demo-jjlewd.png)

![Context-aware key label demo: kgfef](docs/demo-keyi.png)

![Context-aware key label demo: e_vkf](docs/demo-yichang.png)

For example, `dgs` (的) displays `ㄉㄜ˙ · dgs` immediately, while the keys themselves stay as `d`, `g`, and `s`.
例如輸入 `dgs`（的）時，上方立即顯示 `ㄉㄜ˙ · dgs`；鍵帽本身仍是 `d`、`g`、`s`。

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
- `Sources/HsuKeyboardExt/HsuNeuralReranker.swift` — local Apache-2.0 IME reranker adapter used by 免調 mode.
- `Sources/HsuKeyboardExt/Resources/sentence-model.safetensors` — bundled 4.5 MB candidate-ranking weight.
- `Sources/CChineseIMELM/` — iOS arm64 static C ABI bridge for the bundled model.
- `Sources/HsuKeyboardExt/hsu-dict.json` — candidate dictionary.
- `Sources/HsuKeyboardExt/HsuReadings.swift` — compact character-to-initial table for ambiguous J/V/C labels.
- `MODEL.md` — optional Core ML reranker interface.
- `ThirdPartyNotices/` — Apache-2.0 license and model attribution notices.
- `demos/hsu-ios-flow-demo.html` — interactive browser demo of the iOS input flow.
- `docs/` — screenshots embedded in this README.

## Status

This is an experimental prototype. Tone-free mode includes a small local IME reranker; the separate optional Core ML hook remains available for future experiments. Standard tone-explicit Hsu input continues to use dictionary order plus the local learner.

## 中文說明

### 功能

- **安全連打**：聲調會界定音節；候選必須經本機明確確認後才取得自動連打資格。若自動送出後立刻退格，會降級並需要再次確認。
- **一音組詞**：完成第一個音後，即可顯示以該音開頭的詞組候選，例如「自己」或「便宜」。
- **找得到候選**：同音單字會先於詞組顯示；每頁八個候選，按「更多」可循環查看後續頁面。
- **本機學習**：點選候選或以空格確認後，會在手機本機記住選字偏好，改善後續排序。
- **免調連打**：按「免調」可省略 `s d f j` 與空格聲調；鍵盤會切分有效的許氏聲形（例如 `ewli` 可出現「要來」），並用小型本機模型重排候選。
- **選字呼吸**：取得安全自動送字資格的第一候選會以輕微呼吸提示本機信心；系統啟用「減少動態效果」時不播放動畫。
- **即時注音**：鍵帽固定為英文 QWERTY；上方同步顯示目前鍵碼的注音、原始鍵碼與候選數。
- **選音與聲調提示**：可接續的英文鍵會反白；聲調 `˙`、`ˊ`、`ˇ`、`ˋ`、`ˉ` 顯示於上方組字列。

候選查詢與學習皆在裝置本機執行；只儲存選字與立即修正的統計，不會上傳已輸入的文字，也不需要開啟「完整取用」。

### 建置與安裝

需要 Swift toolchain、`xtool`、可簽署 iOS app 的 Apple 開發環境，以及透過 USB 連接的 iPhone。

```bash
xtool dev run --usb
```

安裝完成後，前往 **設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤**，加入「許氏鍵盤」。若 iOS 要求信任開發者憑證，請至 **設定 → 一般 → VPN 與裝置管理** 完成信任。

### 目前狀態

這是實驗性原型。免調模式已內建小型本機輸入法候選重排模型；另保留可選的 Core ML 介面供日後實驗。保留聲調的標準許氏模式仍以詞典順序加上本機學習排序。
