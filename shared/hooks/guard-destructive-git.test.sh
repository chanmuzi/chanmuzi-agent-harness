#!/bin/bash
# Regression tests for shared/hooks/guard-destructive-git.sh.
#
# Runs the real hook against crafted PreToolUse JSON payloads inside a
# throwaway repo with uncommitted changes (the hook only blocks when the
# worktree is dirty) and asserts whether each command is blocked (exit 2)
# or allowed (exit 0). Covers the `git restore` rework:
#   - index-only restores (--staged/-S) must pass
#   - anything that can touch the worktree must stay blocked, including
#     abbreviated long options (--work) and stuck short values (-sSTABLE)
#
# Usage: bash shared/hooks/guard-destructive-git.test.sh
# Exit 0 = all pass, 1 = at least one failure.

set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HOOK="$SCRIPT_DIR/guard-destructive-git.sh"
D=$(printf '\x2d')   # a bare dash, kept out of literal tokens so THIS file's
                     # own destructive strings never trip the live hook

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 1
git init -q
echo a > f
git add f
git -c user.name=t -c user.email=t@t commit -q -m init
echo dirty >> f

PASS=0
FAIL=0

# assert <expected: block|allow> <description> <command>
assert() {
  local expected="$1" desc="$2" cmd="$3"
  printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(printf '%s' "$cmd" | jq -Rs .)" \
    | bash "$HOOK" >/dev/null 2>&1
  local code=$?
  local got=error
  [ "$code" = "0" ] && got=allow
  [ "$code" = "2" ] && got=block
  if [ "$got" = "$expected" ]; then
    PASS=$((PASS + 1))
    printf '  ok   %-58s (%s)\n' "$desc" "$got"
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL   %-58s expected=%s got=%s (exit=%s)\n' "$desc" "$expected" "$got" "$code"
  fi
}

R="git restore"

# --- index-only restores must pass ---
assert allow "${D}${D}staged ."                  "$R ${D}${D}staged ."
assert allow "${D}S ."                           "$R ${D}S ."
assert allow "${D}qS ."                          "$R ${D}qS ."
assert allow "${D}${D}staged ${D}${D} ."         "$R ${D}${D}staged ${D}${D} ."
assert allow "${D}${D}staged . then git add"     "$R ${D}${D}staged . && git add ${D}${D} a.py"
assert allow "single path without ."             "$R src/x.py"

# --- worktree-touching restores must stay blocked ---
assert block "bare ."                            "$R ."
assert block "${D}${D} ."                        "$R ${D}${D} ."
assert block "${D}${D}worktree ."                "$R ${D}${D}worktree ."
assert block "${D}${D}staged ${D}${D}worktree ." "$R ${D}${D}staged ${D}${D}worktree ."
assert block "${D}SW ."                          "$R ${D}SW ."
assert block "${D}S ${D}W ."                     "$R ${D}S ${D}W ."
assert block "abbreviated ${D}${D}work"          "$R ${D}${D}staged ${D}${D}work ."
assert block "abbreviated ${D}${D}w"             "$R ${D}${D}staged ${D}${D}w ."
assert block "${D}sSTABLE (stuck source value)"  "$R ${D}sSTABLE ."
assert block "${D}${D}source=HEAD ."             "$R ${D}${D}source=HEAD ."
assert block "${D}s HEAD ."                      "$R ${D}s HEAD ."
assert block "${D}p ."                           "$R ${D}p ."
assert block "${D}S after ${D}${D} is a path"    "$R . ${D}${D} ${D}S"
assert block "safe then unsafe in one line"      "$R ${D}${D}staged . ; $R ."
assert block "unsafe chained with &&"            "$R .&& echo hi"

# --- other guarded commands keep working ---
assert block "reset ${D}${D}hard"                "git reset ${D}${D}hard"
assert block "push ${D}${D}force"                "git push ${D}${D}force origin main"
assert allow "git status"                        "git status"

# --- a block must explain itself on stderr (exit 2 forwards only stderr) ---
BLOCK_ERR="$(printf '{"tool_name":"Bash","tool_input":{"command":"git reset %s%shard"}}' "$D" "$D" \
  | bash "$HOOK" 2>&1 >/dev/null)"
if printf '%s' "$BLOCK_ERR" | grep -q '^BLOCKED:'; then
  PASS=$((PASS + 1))
  printf '  ok   %-58s (%s)\n' "block reason is written to stderr" "stderr"
else
  FAIL=$((FAIL + 1))
  printf 'FAIL   %-58s stderr was: %s\n' "block reason is written to stderr" "${BLOCK_ERR:-<empty>}"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "All $PASS checks passed."
  exit 0
fi
echo "$FAIL failure(s), $PASS passed."
exit 1
