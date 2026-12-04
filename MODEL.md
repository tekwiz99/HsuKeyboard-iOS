# Hsu candidate rerankers

## Bundled tone-free reranker

`免調` mode uses the bundled `sentence-model.safetensors` candidate-ranking
weight from [chinese-ime-lm](https://github.com/metasequoiaime/chinese-ime-lm).
It is a 4.5 MB, Apache-2.0-licensed Chinese IME language model with a small
6-layer / 192-dimension architecture. The iOS extension calls the project's
Apache-2.0 reference C FFI through `HsuNeuralReranker.swift`.

The model sees only the text already before the cursor and up to nine
candidates produced by Hsu's dictionary and sound-shape segmentation. It
returns per-candidate scores; it cannot generate text, accept network input,
or commit a candidate by itself. Explicit user selections remain the only
source of personal learning and automatic-commit trust.

Keep `ThirdPartyNotices/ChineseIMELM-Apache-2.0.txt` and
`ThirdPartyNotices/ChineseIMELM-NOTICE.txt` with any redistribution. The
weight's metadata declares its C4 Chinese (ODC-BY) and LCCC (MIT) attribution.

## Optional Core ML experiment

The keyboard has an optional Core ML hook for `HsuTinyRanker.mlmodel`.
It ranks dictionary-approved candidates only; it never generates arbitrary text.

Model contract:

- inputs: `context`, `code`, `candidate` — UTF-8 strings
- output: `score` — `Double`, with higher values ranked first

Train a 10–40M parameter Traditional-Chinese model on accepted-candidate data,
then convert it to `HsuTinyRanker.mlmodelc` and include it in the extension
bundle.  The keyboard falls back to its local n-gram model when it is absent
or its contract does not match.
