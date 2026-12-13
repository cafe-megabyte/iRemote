#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
#
# Merges upstream Marionette into the current branch. This copy differs from upstream in its name and
# in what lets it build with Xcode alone: the C libraries and BigInt are in the repository rather than
# fetched, and iRemote.xcodeproj is kept in Xcode rather than generated from project.yml. The script
# carries those differences through the merge:
#
# - a file upstream added to a folder renamed here goes to the renamed folder; upstream's name in
#   lines the merge brought in is listed, to be changed by hand;
# - a file deleted here and changed upstream (project.yml, the CI workflow, the bootstrap and OpenSSL
#   scripts) stays deleted; upstream's change to it is saved in .git/sync-upstream/ for review;
# - a C library whose submodule upstream moved to another commit gets the same change, applied to the
#   copy here as a three-way merge, so changes made here survive or show up as conflicts;
# - BigInt, when upstream moved to another release, is replaced by that release.
#
# The merge is left uncommitted. Read what the script prints, port the project.yml change, if any,
# to the project in Xcode, resolve what git reports as conflicting, build, test, then commit.
#
#   Scripts/sync-upstream.sh [branch]      merges upstream/<branch>, main by default
#
# Needs a clean working tree, a remote named "upstream" and a network connection.
set -euo pipefail
cd "$(dirname "$0")/.."

branch="${1:-main}"
upstream="upstream/$branch"
notes=".git/sync-upstream"
fail() { echo "error: $*" >&2; exit 1; }

git remote get-url upstream >/dev/null 2>&1 \
    || fail 'no remote "upstream"; add it: git remote add upstream https://github.com/TuringSoftware/Marionette.git'
[[ -z "$(git status --porcelain)" ]] || fail "the working tree has changes; commit or stash them first."
[[ ! -f .git/MERGE_HEAD ]] || fail "a merge is in progress; finish or abort it first."

echo "==> Fetching $upstream"
git fetch --quiet upstream "$branch"
base="$(git merge-base HEAD "$upstream")"
if [[ "$base" == "$(git rev-parse "$upstream")" ]]; then
    echo "Already up to date with $upstream."
    exit 0
fi
rm -rf "$notes"
mkdir -p "$notes"

# The commit a submodule pointed to in a commit of upstream's, or nothing.
gitlink() { git ls-tree "$1" -- "$2" | awk '$2 == "commit" { print $3 }'; }

# Upstream's submodules, as "path url" lines, read before the merge drops .gitmodules again.
git show "$upstream:.gitmodules" > "$notes/gitmodules" 2>/dev/null || : > "$notes/gitmodules"
submodules="$(git config -f "$notes/gitmodules" --get-regexp '^submodule\..*\.path$' 2>/dev/null | while read -r key path; do
    name="${key%.path}"
    echo "$path $(git config -f "$notes/gitmodules" --get "$name.url")"
done)"

echo "==> Merging $upstream"
git -c merge.directoryRenames=true merge --no-commit --no-ff "$upstream" >"$notes/merge.log" 2>&1 || true
# With --no-commit a merge that went through, conflicts or not, leaves MERGE_HEAD behind.
[[ -f .git/MERGE_HEAD ]] || { cat "$notes/merge.log" >&2; fail "git could not start the merge."; }

# Paths git could not merge, each once.
unmerged() { git diff --name-only --diff-filter=U | sort -u; }

# Whether a path is one of upstream's submodules, which are folders here.
is_submodule() { awk -v p="$1" '$1 == p { found = 1 } END { exit !found }' <<< "$submodules"; }

kept_deleted=()
conflicts="$(unmerged)"
while read -r path; do
    [[ -n "$path" ]] || continue
    is_submodule "$path" && continue
    # Where a folder stands here, git puts upstream's moved submodule at <path>~<branch>.
    if [[ "$path" == *"~"* ]] && is_submodule "${path%%~*}"; then
        git update-index --force-remove -- "$path"
        rm -rf -- "$path"
        continue
    fi
    # Deleted here: no version of ours in the index.
    if ! git ls-files --stage -- "$path" | awk '{ print $3 }' | grep -qx 2; then
        mkdir -p "$notes/deleted/$(dirname "$path")"
        git diff "$base" "$upstream" -- "$path" > "$notes/deleted/$path.diff" || true
        git update-index --force-remove -- "$path"
        rm -rf -- "$path"
        rmdir -p "$(dirname "$path")" 2>/dev/null || true
        kept_deleted+=("$path")
    fi
done <<< "$conflicts"

# A submodule's path, once a gitlink, is a folder of files here; whatever the merge left at it as a
# gitlink goes, and the folder is brought up to date below.
while read -r path url; do
    [[ -n "$path" ]] || continue
    if git ls-files --stage -- "$path" | awk -v p="$path" '$1 == "160000" && $4 == p' | grep -q .; then
        git update-index --force-remove -- "$path"
    fi
done <<< "$submodules"

echo "==> Bringing the copied C libraries up to date"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
git init --quiet --bare "$scratch/fetch.git"
updated=()
conflicted_libraries=()
while read -r path url; do
    [[ -n "$path" ]] || continue
    old="$(gitlink "$base" "$path")"
    new="$(gitlink "$upstream" "$path")"
    [[ -n "$new" && "$old" != "$new" ]] || continue
    echo "    $path: ${old:0:12} → ${new:0:12}"
    git -C "$scratch/fetch.git" fetch --quiet --depth 1 "$url" "$new" ${old:+"$old"}
    if [[ -z "$old" || ! -d "$path" ]]; then
        # New upstream: copied whole.
        mkdir -p "$path"
        git -C "$scratch/fetch.git" archive "$new" | tar -x -C "$path"
        git add -f -- "$path"
    else
        # The old commit's blobs, so git apply can merge three ways.
        git -C "$scratch/fetch.git" diff --raw --no-abbrev --ignore-submodules=all "$old" "$new" \
            | awk '$3 !~ /^0+$/ { print $3 }' | while read -r blob; do
                git -C "$scratch/fetch.git" cat-file blob "$blob" | git hash-object -w --stdin >/dev/null
            done
        git -C "$scratch/fetch.git" diff --binary --full-index --ignore-submodules=all "$old" "$new" > "$scratch/library.diff"
        if ! git apply --3way --directory="$path" "$scratch/library.diff" 2>"$scratch/apply.log"; then
            conflicted_libraries+=("$path")
            sed 's/^/      /' "$scratch/apply.log"
        fi
    fi
    updated+=("$path")
done <<< "$submodules"
[[ -n "${updated[*]-}" ]] || echo "    none moved"

echo "==> Checking BigInt"
# The release upstream resolves BigInt to, from any of its Package.resolved files.
bigint_pin() {
    git ls-tree -r --name-only "$1" | grep 'Package.resolved$' | while read -r file; do
        git show "$1:$file" | /usr/bin/python3 -c '
import json, sys
for pin in json.load(sys.stdin).get("pins", []):
    if pin.get("identity") == "bigint":
        print(pin["state"].get("revision", ""), pin["state"].get("version", ""))
' 2>/dev/null
    done | sort -u | head -1
}
read -r old_bigint _ <<< "$(bigint_pin "$base")"
read -r new_bigint new_bigint_version <<< "$(bigint_pin "$upstream")"
if [[ -n "${new_bigint:-}" && "${new_bigint}" != "${old_bigint:-}" ]]; then
    echo "    BigInt → ${new_bigint_version:-$new_bigint}"
    git -C "$scratch/fetch.git" fetch --quiet --depth 1 https://github.com/attaswift/BigInt.git "$new_bigint"
    git rm -r -q --ignore-unmatch -- Packages/BigInt
    rm -rf Packages/BigInt
    mkdir -p Packages/BigInt
    git -C "$scratch/fetch.git" archive "$new_bigint" | tar -x -C Packages/BigInt
    git add -f -- Packages/BigInt
else
    echo "    unchanged"
fi

echo
echo "==> Left for you"
if [[ -s "$notes/deleted/project.yml.diff" ]]; then
    echo "- project.yml changed upstream. Make the same change to the project in Xcode:"
    echo "    $notes/deleted/project.yml.diff"
fi
for path in ${kept_deleted[@]+"${kept_deleted[@]}"}; do
    [[ "$path" == project.yml ]] && continue
    echo "- kept deleted, changed upstream: $path ($notes/deleted/$path.diff)"
done
for path in ${conflicted_libraries[@]+"${conflicted_libraries[@]}"}; do
    echo "- $path: upstream's change did not apply cleanly; see the conflicts git lists."
done
remaining="$(unmerged)"
if [[ -n "$remaining" ]]; then
    echo "- conflicts to resolve:"
    sed 's/^/    /' <<< "$remaining"
fi
# NOTICE, the README, AGENTS.md and this script name upstream on purpose.
named="$(git grep -Iil marionette -- . ':!NOTICE' ':!README.md' ':!AGENTS.md' ':!Scripts/sync-upstream.sh' || true)"
if [[ -n "$named" ]]; then
    echo "- upstream's name, to change to iRemote:"
    sed 's/^/    /' <<< "$named"
fi
echo "Then build, run Scripts/test.sh, and commit the merge (git commit), or undo it: git merge --abort"
