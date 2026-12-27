#!/bin/bash
set -euo pipefail

# Holt neue Änderungen aus dem Original (cmagnussen/blitztext-app) in den Fork.
# Arbeitet in einem eigenen Worktree, rührt weder den aktuellen Checkout noch main an und
# pusht nichts. Ablauf und Regeln bei Konflikten: docs/fork.md.
#
# Exit 0: nichts Neues, oder gemergt und Tests grün   Exit 2: Konflikte   Exit 1: Fehler

ORIGINAL="https://github.com/cmagnussen/blitztext-app.git"
FORK="https://github.com/immodigit/blitztext-app.git"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BRANCH="sync/original-$(date +%Y-%m-%d)"
WORKTREE="$(cd "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/../.." && pwd)/blitztext-sync"

cd "$REPO"
# Ohne --tags: Die Versions-Tags des Originals würden release-please im Fork verwirren.
git fetch --no-tags --quiet "$ORIGINAL" +main:refs/sync/original
git fetch --no-tags --quiet "$FORK" +main:refs/sync/fork

if git merge-base --is-ancestor refs/sync/original refs/sync/fork; then
    echo "NICHTS NEUES: Der Fork enthält den Stand des Originals ($(git rev-parse --short refs/sync/original))."
    exit 0
fi
if [ -e "$WORKTREE" ]; then
    echo "ABBRUCH: $WORKTREE liegt noch von einem früheren Lauf da. Erst ansehen, dann entfernen."
    exit 1
fi

echo "NEU IM ORIGINAL:"
git log --no-merges --format='- %h %s' refs/sync/fork..refs/sync/original
git worktree add --quiet -b "$BRANCH" "$WORKTREE" refs/sync/fork
cd "$WORKTREE"

if ! git merge --no-ff --no-edit -m "feat: Stand des Originals übernehmen ($(git rev-parse --short refs/sync/original))" refs/sync/original >/dev/null 2>&1; then
    echo "KONFLIKTE in $WORKTREE (Branch $BRANCH):"
    git diff --name-only --diff-filter=U
    exit 2
fi
echo "GEMERGT ohne Konflikte: $WORKTREE (Branch $BRANCH). Jetzt Tests."
"$WORKTREE/scripts/tests.sh"
