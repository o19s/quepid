#!/bin/bash

# Delete Renovate's leftover branches (origin/renovate/*) on GitHub.
# Branches with an open pull request are kept: deleting one closes its PR unmerged, and
# Renovate treats that as a rejected update and stops offering it.
# Needs the GitHub CLI (gh), logged in, to check for open pull requests.
# Usage: ./bin/cleanup_renovate_branches.sh [--dry-run]

set -e

DRY_RUN=false

# Parse arguments
if [ "$1" = "--dry-run" ]; then
  DRY_RUN=true
  echo "🔍 DRY RUN MODE - No branches will be deleted"
  echo ""
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "❌ This script needs the GitHub CLI (gh) to check for open pull requests: https://cli.github.com" >&2
  exit 1
fi

# The GitHub repo behind origin (e.g. o19s/quepid), so gh never has to guess between remotes.
REPO=$(git remote get-url origin | sed -E 's#^(git@|ssh://git@|https://)github\.com[:/]##; s#\.git$##')

# Fetch origin explicitly: a bare `git fetch` only updates the current branch's remote.
echo "Fetching remote branches..."
git fetch --prune origin

# Exact branch names (renovate/...), with none of `git branch -r`'s indentation.
RENOVATE_BRANCHES=$(git for-each-ref --format='%(refname:lstrip=3)' 'refs/remotes/origin/renovate/')

if [ -z "$RENOVATE_BRANCHES" ]; then
  echo "✅ No Renovate branches found to clean up"
  exit 0
fi

# Split into branches safe to delete and branches whose pull request is still open.
echo "Checking $REPO for open pull requests..."
TO_DELETE=""
KEPT=""
while IFS= read -r branch; do
  if ! OPEN_PRS=$(gh pr list --repo "$REPO" --head "$branch" --state open --json number --jq '.[].number'); then
    echo "❌ Could not check pull requests for $branch (is gh logged in? try: gh auth status)" >&2
    exit 1
  fi
  if [ -n "$OPEN_PRS" ]; then
    KEPT+="$branch (open PR #$(echo "$OPEN_PRS" | paste -sd ',' - | sed 's/,/, #/g'))"$'\n'
  else
    TO_DELETE+="$branch"$'\n'
  fi
done <<< "$RENOVATE_BRANCHES"
TO_DELETE=${TO_DELETE%$'\n'}
KEPT=${KEPT%$'\n'}

echo ""
if [ -n "$KEPT" ]; then
  echo "Keeping $(echo "$KEPT" | wc -l | tr -d ' ') branches with an open pull request:"
  echo "$KEPT"
  echo ""
fi

if [ -z "$TO_DELETE" ]; then
  echo "✅ No Renovate branches to delete"
  exit 0
fi

echo "Found $(echo "$TO_DELETE" | wc -l | tr -d ' ') Renovate branches to delete:"
echo "$TO_DELETE"
echo ""

if [ "$DRY_RUN" = true ]; then
  echo "To delete these branches, run without --dry-run:"
  echo "  ./bin/cleanup_renovate_branches.sh"
  exit 0
fi

# Confirm deletion
read -p "Do you want to delete these branches? (yes/no): " CONFIRM

if [ "$CONFIRM" != "yes" ]; then
  echo "Aborted."
  exit 0
fi

# Delete branches
echo ""
echo "Deleting branches..."
DELETED=0
FAILED=0

while IFS= read -r branch; do
  # git's own error stays visible, so a failure says why.
  if git push origin --delete "$branch"; then
    echo "✅ Deleted: $branch"
    DELETED=$((DELETED + 1))
  else
    echo "❌ Failed to delete: $branch"
    FAILED=$((FAILED + 1))
  fi
done <<< "$TO_DELETE"

echo ""
echo "Summary:"
echo "  Deleted: $DELETED"
echo "  Failed: $FAILED"
echo ""
echo "✨ Done!"
