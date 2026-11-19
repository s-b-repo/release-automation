#!/usr/bin/env bash
# rollout.sh [--apply] [--owner <owner>] [--limit <N>] [--only <lang>]
# Lists active, non-fork, non-archived, non-empty repos for <owner> and either
# prints them (dry-run, default) or runs bootstrap-repo.sh against each.
set -euo pipefail

APPLY=0
OWNER=""
LIMIT=500
ONLY_LANG=""
SKIP_REGEX='^$'  # matches nothing by default

while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply) APPLY=1; shift ;;
    --owner) OWNER="$2"; shift 2 ;;
    --limit) LIMIT="$2"; shift 2 ;;
    --only) ONLY_LANG="$2"; shift 2 ;;
    --skip-regex) SKIP_REGEX="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -z "$OWNER" ]] && OWNER=$(gh api user --jq .login)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BOOTSTRAP="$SCRIPT_DIR/bootstrap-repo.sh"

echo "[rollout] owner=$OWNER apply=$APPLY limit=$LIMIT only=${ONLY_LANG:-any}"

TARGETS=$(gh repo list "$OWNER" --limit "$LIMIT" --no-archived --source \
  --json nameWithOwner,isPrivate,isFork,isArchived,isEmpty,primaryLanguage \
  --jq '.[] | select(.isFork == false) | select(.isEmpty == false) | .nameWithOwner + "\t" + ((.primaryLanguage.name // "-"))')

COUNT=0
SKIPPED=0
while IFS=$'\t' read -r REPO LANG; do
  [[ -z "$REPO" ]] && continue
  if [[ -n "$ONLY_LANG" ]] && [[ "$LANG" != "$ONLY_LANG" ]]; then
    SKIPPED=$((SKIPPED+1)); continue
  fi
  if [[ "$REPO" =~ $SKIP_REGEX ]]; then
    echo "[skip-regex] $REPO"
    SKIPPED=$((SKIPPED+1)); continue
  fi
  COUNT=$((COUNT+1))
  if [[ $APPLY -eq 1 ]]; then
    echo "[apply] $REPO ($LANG)"
    "$BOOTSTRAP" "$REPO" || echo "[!] failed on $REPO (continuing)"
  else
    echo "[dry-run] $REPO ($LANG)"
  fi
done <<< "$TARGETS"

echo "[rollout] targeted=$COUNT skipped=$SKIPPED apply=$APPLY"
[[ $APPLY -eq 0 ]] && echo "[rollout] dry-run only; re-run with --apply"
