---
name: qreview
description: QEMU single-commit regression review. Invoked as /qreview [commit|patch|range]. Optionally pass --staged for the staged A/B variant.
---

Read the prompt {{REVIEW_DIR}}/review-core.md

If a git range is provided, it's meant for false-positive verification in review-core.md (or Stage 9 in staged-review.md when `--staged` is used)

Using the prompt, do a deep dive regression analysis of the top commit, or the provided patch/commit
