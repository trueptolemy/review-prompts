---
name: qseries
description: QEMU patch series regression review. Invoked as /qseries <base>..<head>. Reviews each commit in the range with cross-commit interaction analysis.
---

Read the prompt {{REVIEW_DIR}}/review-core.md

Review all commits in the provided git range as a series.  For each commit,
do a deep dive regression analysis.  Consider cross-commit interactions:
a fix in a later commit may resolve a regression introduced by an earlier one.
