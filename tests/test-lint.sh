#!/usr/bin/env bash
# Lint for the repo's own scripts: shellcheck over every shell script and ruff over every Python one
# (the image's, the installer's, the build's; not tests/).
#
#   tests/test-lint.sh
#
# WHY THIS EXISTS. Both found nothing serious when first run (2026-12-11), so they are here to keep it
# that way, not to restyle anything:
#   - shellcheck at warning level. Left out: SC1090/SC1091 (a `.` of a path known only at run time),
#     SC2034/SC2154 (a variable set for, or by, a file that is sourced). Anything else deliberate is
#     disabled on its own line with the reason.
#   - ruff, only the rules that are bugs rather than style: pyflakes (F: undefined names, unused
#     imports and variables), E9 (syntax), PLE (pylint errors), B023 (a closure over a loop variable).
# A host without shellcheck or ruff skips that half (Debian: apt install shellcheck; pip install ruff).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0; SKIP=0; CASE=""
ok()   { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }
skip() { SKIP=$((SKIP+1)); printf '  skip %s -- %s\n' "$CASE" "$1"; }

# Tracked files by what they are: a shell or python shebang, or .py. Patches and tests/ are not ours to
# lint here.
SH=(); PY=()
while IFS= read -r -d '' f; do
  case "$f" in tests/*|*.patch|*.diff) continue ;; esac
  [ -f "$ROOT/$f" ] || continue
  case "$f" in *.py) PY+=("$f"); continue ;; esac
  first="$(head -c 80 "$ROOT/$f" 2>/dev/null | tr -d '\0' | head -1)"
  case "$first" in
    '#!'*python*) PY+=("$f") ;;
    '#!'*bash*|'#!'*/sh|'#!'*/sh\ *|'#!'*'env sh'*) SH+=("$f") ;;
  esac
done < <(git -C "$ROOT" ls-files -z)

# ================================================================================================
CASE="shellcheck"
if [ "${#SH[@]}" -lt 50 ]; then
  bad "found only ${#SH[@]} shell scripts: the file list is broken"
elif command -v shellcheck >/dev/null 2>&1; then
  out="$(cd "$ROOT" && shellcheck -S warning -e SC1090,SC1091,SC2034,SC2154 -f gcc "${SH[@]}" 2>&1)"
  if [ -z "$out" ]; then ok "${#SH[@]} shell scripts, no warnings"
  else bad "$(printf '%s\n' "$out" | wc -l) finding(s):"; printf '      %s\n' "$out" | head -40; fi
else
  skip "no shellcheck on this host (${#SH[@]} shell scripts unchecked)"
fi

# ================================================================================================
CASE="ruff"
if [ "${#PY[@]}" -lt 30 ]; then
  bad "found only ${#PY[@]} Python files: the file list is broken"
elif command -v ruff >/dev/null 2>&1; then
  out="$(cd "$ROOT" && ruff check --no-cache --quiet --select F,E9,PLE,B023 --output-format concise "${PY[@]}" 2>&1)"
  if [ -z "$out" ]; then ok "${#PY[@]} Python files, no findings"
  else bad "findings:"; printf '      %s\n' "$out" | head -40; fi
else
  skip "no ruff on this host (${#PY[@]} Python files unchecked)"
fi

echo
echo "$PASS passed, $FAIL failed, $SKIP skipped"
[ "$FAIL" -eq 0 ]
