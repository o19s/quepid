#!/bin/bash

# Delete stale branches on GitHub (origin):
#   - branches whose pull request is merged or closed and whose last commit is older than
#     the cutoff (90 days by default; --days N to change it). A closed PR's page keeps a
#     "Restore branch" button, so these can be brought back.
#   - Renovate branches (renovate/*) with no open pull request, at any age.
# Never deleted: the default branch, branches with an open pull request (deleting one closes
# the PR unmerged; Renovate then treats that update as rejected), and branches that never had
# a pull request (their commits may exist nowhere else), which are listed for review instead.
#
# Needs the GitHub CLI (gh), logged in.
# Usage: ./bin/cleanup_branches.sh [--dry-run] [--days N]

set -e

DRY_RUN=false
DAYS=90

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=true ;;
    --days)
      shift
      if ! [[ "$1" =~ ^[0-9]+$ ]]; then
        echo "❌ --days needs a whole number of days" >&2
        exit 1
      fi
      DAYS=$1
      ;;
    *)
      echo "Usage: $0 [--dry-run] [--days N]" >&2
      exit 1
      ;;
  esac
  shift
done

if [ "$DRY_RUN" = true ]; then
  echo "🔍 DRY RUN MODE - No branches will be deleted"
  echo ""
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "❌ This script needs the GitHub CLI (gh) to check pull requests: https://cli.github.com" >&2
  exit 1
fi

# The GitHub repo behind origin (e.g. o19s/quepid), so gh never has to guess between remotes.
REPO=$(git remote get-url origin | sed -E 's#^(git@|ssh://git@|https://)github\.com[:/]##; s#\.git$##')

# Fetch origin explicitly: a bare `git fetch` only updates the current branch's remote.
echo "Fetching remote branches..."
git fetch --prune origin

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "Reading pull requests for $REPO..."
if ! DEFAULT_BRANCH=$(gh repo view "$REPO" --json defaultBranchRef --jq .defaultBranchRef.name); then
  echo "❌ Could not read $REPO from GitHub (is gh logged in? try: gh auth status)" >&2
  exit 1
fi
PR_LIMIT=10000
# Same-repo PRs only: a fork's PR can reuse a branch name (e.g. patch-1) that isn't origin's.
if ! gh pr list --repo "$REPO" --state all --limit "$PR_LIMIT" \
  --json headRefName,state,number,isCrossRepository \
  --jq '.[] | select(.isCrossRepository | not) | [.headRefName, .state, (.number | tostring)] | @tsv' \
  > "$WORK/prs.tsv"; then
  echo "❌ Could not list pull requests for $REPO (is gh logged in? try: gh auth status)" >&2
  exit 1
fi
if [ "$(wc -l < "$WORK/prs.tsv")" -ge "$PR_LIMIT" ]; then
  echo "❌ $REPO has $PR_LIMIT or more pull requests; raise PR_LIMIT in $0 so none are missed" >&2
  exit 1
fi

# name <TAB> last-commit unix time <TAB> last-commit date
git for-each-ref --format='%(refname:lstrip=3)%09%(committerdate:unix)%09%(committerdate:short)' \
  refs/remotes/origin/ | grep -v -x -F -e "HEAD" > "$WORK/branches.tsv" || true

CUTOFF=$(( $(date +%s) - DAYS * 86400 ))

# Classify every branch: delete / open / nopr / recent, with a reason.
awk -F '\t' -v cutoff="$CUTOFF" -v default_branch="$DEFAULT_BRANCH" -v OFS='\t' '
  FNR == NR {
    if ($2 == "OPEN") open[$1] = open[$1] (open[$1] == "" ? "" : ", ") "#" $3
    else if ((!($1 in closed)) || $3 + 0 > closed_num[$1]) { closed[$1] = tolower($2) " PR #" $3; closed_num[$1] = $3 + 0 }
    next
  }
  $1 == "HEAD" || $1 == default_branch { next }
  $1 in open { print "open", $1, $3, "open PR " open[$1]; next }
  $1 ~ /^renovate\// { print "delete", $1, $3, ($1 in closed ? closed[$1] : "renovate, no PR"); next }
  !($1 in closed) { print "nopr", $1, $3, "no pull request"; next }
  $2 + 0 < cutoff { print "delete", $1, $3, closed[$1]; next }
  { print "recent", $1, $3, closed[$1] }
' "$WORK/prs.tsv" "$WORK/branches.tsv" | sort -t "$(printf '\t')" -k1,1 -k3,3 > "$WORK/plan.tsv"

section() { awk -F '\t' -v kind="$1" '$1 == kind { printf "  %-60s %s  %s\n", $2, $3, $4 }' "$WORK/plan.tsv"; }
count() { awk -F '\t' -v kind="$1" '$1 == kind' "$WORK/plan.tsv" | wc -l | tr -d ' '; }

echo ""
echo "Keeping $(count open) branches with an open pull request."
echo "Keeping $(count recent) merged/closed branches with commits in the last $DAYS days."
if [ "$(count nopr)" -gt 0 ]; then
  echo "Keeping $(count nopr) branches that never had a pull request (review these by hand):"
  section nopr
fi
echo ""

if [ "$(count delete)" -eq 0 ]; then
  echo "✅ No branches to delete"
  exit 0
fi

echo "Found $(count delete) branches to delete (merged/closed over $DAYS days ago, or Renovate with no open PR):"
section delete
echo ""

if [ "$DRY_RUN" = true ]; then
  echo "To delete these branches, run without --dry-run:"
  echo "  $0$([ "$DAYS" != 90 ] && echo " --days $DAYS")"
  exit 0
fi

# Confirm deletion
read -p "Do you want to delete these $(count delete) branches? (yes/no): " CONFIRM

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
done < <(awk -F '\t' '$1 == "delete" { print $2 }' "$WORK/plan.tsv")

echo ""
echo "Summary:"
echo "  Deleted: $DELETED"
echo "  Failed: $FAILED"
echo ""
echo "✨ Done!"
