#!/usr/bin/env bash
# Nothing private goes public: no tracked file may hold, in its text or in its
# own name, a name from the maintainer's private names lists (her machine, her
# home folder, her private apps). The lists are not in this repo: a list inside
# a public repo would publish the names it guards, however they are spelled.
#
#   check-public-names.sh [folder]     the checkout to check (default: this one)
#   PUBLIC_GATE_DIR=/path/to/lists     the lists' folder (default: ~/.config/public-gate)
#
# Four lists apply: names.txt and mcpock.txt (case ignored), names-cs.txt and
# mcpock-cs.txt (exact case, for names that are ordinary words in lower case).
# One `grep -E` pattern per line; empty lines and lines that start with "#"
# are skipped. names.txt must be there; the other three may be missing.
# No lists: on CI (CI set) it says so and passes; anywhere else it fails, so a
# release from the maintainer's Mac never goes out unchecked.
# No answer is not a clean answer: it also fails when the folder is no git
# checkout or when a search itself errors (a broken pattern).
# Run by scripts/ci.sh; `mcpockTests/PublicNamesCheckTests` runs it with
# made-up words and lists of its own.
set -u
own="$(cd "$(dirname "$0")/.." && pwd)"
root="${1:-$own}"
dir="${PUBLIC_GATE_DIR:-$HOME/.config/public-gate}"

if [ ! -r "$dir/names.txt" ]; then
  if [ -n "${CI:-}" ]; then echo "check-public-names: lists not here, skipped"; exit 0; fi
  echo "FAIL: the private names list is missing ($dir/names.txt): nothing was checked"; exit 1
fi
if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 || ! files="$(git -C "$root" ls-files)"; then
  echo "FAIL: $root is not a git checkout: its tracked files can't be listed, so nothing was checked"; exit 1
fi

fail=0
names=0
bad() { echo "FAIL: $*"; fail=1; }

# One list. $1 = its file name, $2 = "-i" (case ignored) or "" (exact case).
# A list's own words are never printed: only its line number and where it hit.
check_list() {
  local name="$1" fold="$2" at=0 pattern hits status
  [ -r "$dir/$name" ] || return 0
  while IFS= read -r pattern || [ -n "$pattern" ]; do
    at=$((at + 1))
    case "$pattern" in ''|'#'*) continue ;; esac
    names=$((names + 1))
    hits="$(git -C "$root" grep -I $fold -n -E -e "$pattern" -- . 2>&1)"; status=$?
    if [ $status -gt 1 ]; then bad "the search for line $at of $name failed, so nothing was checked for it"; continue; fi
    [ -z "$hits" ] || bad "a tracked file holds a private name (line $at of $name):
$(printf '%s\n' "$hits" | cut -c1-160)"
    hits="$(printf '%s\n' "$files" | grep $fold -E -e "$pattern")"; status=$?
    if [ $status -gt 1 ]; then bad "the search of the file names for line $at of $name failed"; continue; fi
    [ -z "$hits" ] || bad "a tracked file's own name holds a private name (line $at of $name):
$hits"
  done < "$dir/$name"
}
check_list names.txt -i
check_list names-cs.txt ""
check_list mcpock.txt -i
check_list mcpock-cs.txt ""
[ $names -gt 0 ] || bad "the private names lists are empty ($dir): nothing was checked"

# Private working notes stay out of this repo.
if [ "$root" = "$own" ]; then
  git -C "$root" check-ignore -q .superpowers/HANDOFF.md || bad ".superpowers/ is not git-ignored"
fi

[ $fail = 0 ] && echo "check-public-names: nothing private in the tracked files or their names ($names names checked)"
exit $fail
