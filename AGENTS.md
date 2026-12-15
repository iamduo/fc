# Film Computer

## Feature delivery

For each completed feature change, run the relevant checks, review the diff, and commit the files belonging to that feature. Push the commit to `origin` at [iamduo/fc](https://github.com/iamduo/fc) on `main` unless the user specifies another branch. Verify the remote branch contains the commit and share its link.

Keep unrelated work, local photos, private study data, credentials and generated builds out of commits. Preserve existing remote history. If a push fails, report what remains unpublished.

## Film stock changes

Keep the released look stable until a candidate has supporting evidence. Preserve prior entries in `filmcomputer/stock_versions.json`. For each changed stock, record the new revision, date, change, evidence and uncertainty, profile hashes and renderer hashes. Check the impact of shared renderer changes on every stock. Keep earlier recipes intact. Follow the [rollback procedure](README.md#stock-history-and-rollback) to preserve and test the previous version before replacing a default. Keep physical photographic validation and Adaptive detail preservation deferred under Nice to have in the [master strategy](Film-Computer-Strategy.md#nice-to-have).

For every stock calibration change, including experimental candidates, append a [private visual log](README.md#private-visual-log) run with the pinned photograph. Keep the initial baseline and all intermediate runs, including rejected ones. Verify the log and compare the affected stocks with both the baseline and last accepted version. Additional samples complement the pinned photograph. If it is unavailable, flag the missing comparison and preserve the baseline. Never commit the original, proofs, private manifests, or identifying details. Keep visual review separate from [physical validation](research/Physical-validation.md).
