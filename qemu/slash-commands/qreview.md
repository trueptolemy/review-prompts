---
name: qreview
description: QEMU single-commit regression review. Invoked as /qreview [commit|patch|range]. Optionally pass --staged for the staged A/B variant.
---

Read the prompt {{REVIEW_DIR}}/review-core.md

If a git range is provided, it's meant for false-positive verification in review-core.md (or Stage 9 in staged-review.md when `--staged` is used)

If `--staged` is provided, also read the prompt {{REVIEW_DIR}}/staged-review.md
and run the staged A/B variant. Follow the "Integration with review-core.md"
section in staged-review.md: run review-core.md Tasks 0-2 first, then switch
to staged flow where Stage 1 reachability runs before Stage 2/3 deep analysis
for each `CHANGE-N`. Keep the regular /qreview output contract, and also write
staged artifacts under ./review-context/staged/, including always creating
./review-context/staged/final-survivors.json in Stage 10 (write `[]` if empty).

Using the prompt, do a deep dive regression analysis of the top commit, or the provided patch/commit
