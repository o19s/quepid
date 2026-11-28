#!/bin/bash

# Delete Renovate's leftover branches (origin/renovate/*) on GitHub.
# Usage: ./bin/cleanup_renovate_branches.sh [--dry-run]

set -e

DRY_RUN=false

# Parse arguments
if [ "$1" = "--dry-run" ]; then
  DRY_RUN=true
  echo "🔍 DRY RUN MODE - No branches will be deleted"
  echo ""
fi

# Fetch origin explicitly: a bare `git fetch` only updates the current branch's remote.
echo "Fetching remote branches..."
git fetch --prune origin

# Exact branch names (renovate/...), with none of `git branch -r`'s indentation.
RENOVATE_BRANCHES=$(git for-each-ref --format='%(refname:lstrip=3)' 'refs/remotes/origin/renovate/')

if [ -z "$RENOVATE_BRANCHES" ]; then
  echo "✅ No Renovate branches found to clean up"
  exit 0
fi

# Count branches
BRANCH_COUNT=$(echo "$RENOVATE_BRANCHES" | wc -l | tr -d ' ')
echo "Found $BRANCH_COUNT Renovate branches:"
echo ""
echo "$RENOVATE_BRANCHES"
echo ""

if [ "$DRY_RUN" = true ]; then
  echo "To delete these branches, run without --dry-run:"
  echo "  ./bin/cleanup_renovate_branches.sh"
  exit 0
fi

# Confirm deletion
read -p "Do you want to delete all these branches? (yes/no): " CONFIRM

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
done <<< "$RENOVATE_BRANCHES"

echo ""
echo "Summary:"
echo "  Deleted: $DELETED"
echo "  Failed: $FAILED"
echo ""
echo "✨ Done!"
