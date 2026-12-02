# Tiny Hsu candidate reranker

The keyboard has an optional Core ML hook for `HsuTinyRanker.mlmodel`.
It ranks dictionary-approved candidates only; it never generates arbitrary text.

Model contract:

- inputs: `context`, `code`, `candidate` — UTF-8 strings
- output: `score` — `Double`, with higher values ranked first

Train a 10–40M parameter Traditional-Chinese model on accepted-candidate data,
then convert it to `HsuTinyRanker.mlmodelc` and include it in the extension
bundle.  The keyboard falls back to its local n-gram model when it is absent
or its contract does not match.
