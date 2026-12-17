# HsuKeyboard

An iOS prototype of the Hsu (許氏) Bopomofo keyboard.

這是一個 iOS 許氏注音鍵盤原型，保留 QWERTY／許氏鍵碼，同時針對手機輸入加入連打與詞組預測。

It keeps the familiar QWERTY/許氏 key codes while adding mobile-oriented input:

- **Safe continuous input** — completed tones delimit syllables. The keyboard never inserts a candidate until the user taps it or confirms it with Space.
- **One-syllable phrase suggestions** — completing a first syllable can suggest longer words, such as `自己` or `便宜`.
- **Findable candidates** — same-sound characters and phrase predictions have separate rows, each with its own **More** page.
- **Adaptive ranking** — confirmed candidates are learned locally to improve future ordering.
- **Next-word suggestions (下文)** — after confirming a candidate, real phrase suffixes are offered in a separate row; for example, confirming `斤斤` offers `計較`.
- **Tone-free Hsu continuous typing** — tap **免調** to omit `s d f j` and Space tones. The keyboard segments valid Hsu sound shapes (for example, `ewli` can offer 「要來」); entering tones remains available to narrow the candidates.
- **Instant phonetic feedback** — English QWERTY keycaps stay fixed while the composition line shows Bopomofo, Hsu code, tones, and valid next-key hints.
- **Swipe to pick** — swipe a candidate row and lift on a word to select it; no precise tap needed.
- **Q homophone switch** — the reserved `Q` key cycles the first three same-sound characters of the character at the cursor, without moving to the candidate row.
- **Comfortable keys** — a wider Space key, long-press ⌫ to restore the last deletion (or clear composing), and long-press letter keys for `，。？！` punctuation.
- **Press feedback** — every key shrinks slightly while held, and plays a short click with a light haptic. The visual part needs no permission; iOS only allows key sounds and haptics in a keyboard extension that has Full Access. Long-press the status line (「就緒」) to open a five-step volume strip: 靜音 / 小 / 中 / 大 / 最大 (default 中).

All candidate lookup and adaptive learning run on device. The learner stores only local candidate selections; it does not upload typed text or require Full Access. Full Access is requested only so the keyboard may play its click and haptic; typing itself never uses the network or the shared container.

## Pretrained phrase ranking / 預訓練詞組排序

Tone-free mode includes a compact, local phrase-ranking table generated from
McBopomofo's MIT-licensed phrase occurrences and Bopomofo mappings. It ranks
real Traditional-Chinese phrases for a complete or mixed-tone Hsu stream; it
does not generate text or commit a choice automatically. Personal selections
continue to take precedence for the same Hsu code.

免調模式內建由 McBopomofo 的 MIT 授權詞組出現次數與注音對照產生的小型本機詞組排序表。它能為完整或混用聲調的許氏鍵碼排序真實正體詞組，不會自由生成文字，也不會自動送出候選；相同鍵碼下，使用者的手動選字習慣仍優先。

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

After installation, enable **許氏鍵盤** in **Settings → General → Keyboard → Keyboards → Add New Keyboard**. Trust the development certificate in **Settings → General → VPN & Device Management** if iOS requests it. To hear key clicks and feel the haptic, also turn on **Allow Full Access** for 許氏鍵盤; typing works without it.

## Project layout

- `Sources/HsuKeyboardExt/KeyboardViewController.swift` — keyboard UI and composition flow.
- `Sources/HsuKeyboardExt/HsuEngine.swift` — Hsu code lookup and phrase completion.
- `Sources/HsuKeyboardExt/HsuLanguageModel.swift` — local adaptive n-gram ranking.
- `Sources/HsuKeyboardExt/KeyFeedback.swift` — press animation, haptic and key click.
- `Sources/HsuKeyboardExt/HsuPhraseLanguageModel.swift` — local pretrained phrase scorer for tone-free Hsu.
- `Sources/HsuKeyboardExt/Resources/hsu-phrase-lm.json` — generated Traditional-Chinese phrase ranking table.
- `Sources/HsuKeyboardExt/hsu-dict.json` — candidate dictionary.
- `Sources/HsuKeyboardExt/HsuReadings.swift` — compact character-to-initial table for ambiguous J/V/C labels.
- `demos/hsu-ios-flow-demo.html` — interactive browser demo of the iOS input flow.
- `docs/` — screenshots embedded in this README.
- `Tools/build_hsu_phrase_language_model.swift` — reproducibly converts McBopomofo data into the compact phrase resource.
- `ThirdPartyNotices/McBopomofo-MIT.txt` — source-data license notice.

## Status

This is an experimental prototype. Standard Hsu uses dictionary candidates plus local selection learning. Tone-free Hsu additionally ranks real phrases with a compact local statistical phrase model; no neural model runs in the keyboard.

## 中文說明

### 功能

- **安全連打**：聲調會界定音節；候選只會在點選或按空格確認後送出，絕不自動上字。
- **一音組詞**：完成第一個音後，即可顯示以該音開頭的詞組候選，例如「自己」或「便宜」。
- **找得到候選**：同音單字與詞組預測分成兩列；每列可獨立按「更多」翻頁。
- **本機學習**：點選候選或以空格確認後，會在手機本機記住選字偏好，改善後續排序。
- **下文建議**：確認候選後，另一列會顯示詞庫中真實的後續詞；例如確認「斤斤」後可選「計較」。
- **預訓練詞組排序**：免調模式使用內建正體詞組頻率，讓完整或混用聲調的連打優先顯示自然詞組；只重排真實候選，絕不自動送字。
- **免調連打**：按「免調」可省略 `s d f j` 與空格聲調；鍵盤會切分有效的許氏聲形（例如 `ewli` 可出現「要來」），仍可補聲調縮小候選。
- **即時注音**：鍵帽固定為英文 QWERTY；上方同步顯示目前鍵碼的注音、原始鍵碼與候選數。
- **選音與聲調提示**：可接續的英文鍵會反白；聲調 `˙`、`ˊ`、`ˇ`、`ˋ`、`ˉ` 顯示於上方組字列。
- **滑動選字**：候選列可用手指左右滑，放開時選到手指下的字，不必精準點按。
- **Q 鍵換同音字**：保留許氏的 Q 鍵，可直接輪替游標前一個字的前三個同音候選，不用移手去候選列。
- **順手按鍵**：空格鍵加寬；長按 ⌫ 在沒有組字時復原上一次刪除、有組字時清空整段；長按字母鍵可直接輸入 `，。？！` 等標點。
- **按鍵回饋**：按下時按鍵會微微縮小，並播放短促的按鍵音與輕震動。縮小動畫不需任何權限；iOS 只允許已開啟「完整取用」的鍵盤擴充套件播放按鍵音與震動。長按狀態列（「就緒」）可開啟設定列：五段音量（靜音 / 小 / 中 / 大 / 最大，預設中）與四段按鍵高度（小 / 中 / 大 / 特大，預設中），高度會一併調整字級並記住設定。

候選查詢與學習皆在裝置本機執行；只儲存選字與立即修正的統計，不會上傳已輸入的文字。「完整取用」只用於播放按鍵音與震動，打字本身不會連網，也不會存取共享容器。

安裝後若聽不到按鍵音、也沒有震動，請到 **設定 → 一般 → 鍵盤 → 鍵盤 → 許氏鍵盤** 開啟 **允許完整取用**。

### 建置與安裝

需要 Swift toolchain、`xtool`、可簽署 iOS app 的 Apple 開發環境，以及透過 USB 連接的 iPhone。

```bash
xtool dev run --usb
```

安裝完成後，前往 **設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤**，加入「許氏鍵盤」。若 iOS 要求信任開發者憑證，請至 **設定 → 一般 → VPN 與裝置管理** 完成信任。

### 目前狀態

這是實驗性原型。標準許氏以詞典順序與本機選字學習排序；免調另加本機統計詞組排序。鍵盤不執行神經網路模型。
