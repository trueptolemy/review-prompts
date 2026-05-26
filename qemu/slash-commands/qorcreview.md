---
name: qorcreview
description: QEMU orchestrated staged review. Invoked as /qorcreview <commit> --staged. Supports --series for reviewing a full patch range in parallel.
---

Read the prompt {{REVIEW_DIR}}/agent/orc.md

This is the QEMU orchestrated review entry point.

If `--staged` is provided, also read the prompt
{{REVIEW_DIR}}/staged-review.md and run the QEMU orchestrated staged workflow.
This is the recommended mode for multi-agent sashiko-like QEMU review.

When running with `--staged`, use QEMU-specific CHANGE-N units, guide routing,
qemu-devel lore checks, Fixes/stable metadata checks, and QEMU mailing list
report formatting.

If `--staged` is not provided, do not run the staged workflow. Explain that the
current QEMU orchestrated flow is staged-only and ask the user to rerun with
`/qorcreview <commit> --staged`, or use `/qreview <commit>` for the baseline
single-agent QEMU review.

If a git range is provided, review the top commit unless the user explicitly
asks for every commit. Preserve the range for later-fix and false-positive
verification.

Using the orchestrator prompt and staged prompt, orchestrate a staged QEMU
regression review of the top commit, or the provided patch/commit. Write normal
review outputs and staged artifacts under ./review-context/staged/.
