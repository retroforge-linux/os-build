# CLAUDE.md

Working notes for Claude Code in this repository.

## Before every commit: check the locks

Run this before each `git commit`, and do not commit while it fails:

```sh
bash packages/verify-lock-rows.sh
```

It is offline and takes about a second. It hashes the package sources as they are in the working
tree, so it checks what you are about to commit.

- A `retroforge` row in `rootfs/manifest.lock` carries `packages/inputhash.sh packages/<pkg>`, a
  hash of that package's `source.pin` (comments included), the patches it lists, its local
  PKGBUILD with the `*.install` scriptlets and `local_sources:` files beside it, and the sha256 in
  `build/builder.pin`. Any change to one of those files moves it, including a revert or a
  comment-only edit.
- Fix a failing row in the same commit: set every row of that pkgbase to the `inputhash.sh`
  output. A split package (mesa) owns several rows, and they all move together. Never write a
  built `.pkg.tar.zst`'s sha256 into a row.
- `make relock` re-resolves the whole base and drifts unrelated rows. Use it only to adopt a new
  base, not to fix one row.
- A `kernel/SOURCE.pin` bump also moves the kernel row of `mirror/sources.lock`: run
  `python3 tools/source-mirror/lock.py` and keep only the rows you meant to change.
  `tests/test-source-mirror.sh` checks it.
