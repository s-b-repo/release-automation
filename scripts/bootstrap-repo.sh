#!/usr/bin/env bash
# bootstrap-repo.sh <owner>/<repo>
# Clones the target repo, detects its language, writes release-automation
# files on a branch, and opens a PR. Idempotent: skips if already configured.
set -euo pipefail

REPO="${1:?Usage: $0 <owner>/<repo>}"
BRANCH="${RA_BRANCH:-chore/release-automation}"
HUB_REF="${RA_HUB_REF:-v1}"
HUB_REPO="${RA_HUB_REPO:-s-b-repo/release-automation}"
APPLY_LABEL="${RA_LABEL:-release-automation}"

# Resolve the templates dir: prefer the hub checkout next to this script,
# otherwise clone the hub shallowly to a cache path.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -d "$SCRIPT_DIR/../templates" ]]; then
  TEMPLATES="$SCRIPT_DIR/../templates"
else
  CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/release-automation"
  if [[ ! -d "$CACHE/templates" ]]; then
    mkdir -p "$CACHE"
    git clone --depth 1 --branch "$HUB_REF" "https://github.com/$HUB_REPO.git" "$CACHE/hub"
    ln -sfn "$CACHE/hub/templates" "$CACHE/templates"
  fi
  TEMPLATES="$CACHE/templates"
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "[+] Cloning $REPO ..."
gh repo clone "$REPO" "$WORK/repo" -- --quiet --depth 1
cd "$WORK/repo"

DEFAULT_BRANCH=$(gh repo view "$REPO" --json defaultBranchRef --jq '.defaultBranchRef.name')
BASENAME="${REPO##*/}"

# ---------- Idempotency + safety ----------
if [[ -f release-please-config.json ]]; then
  echo "[=] $REPO already has release-please-config.json — skipping."
  exit 0
fi
if [[ -f .github/workflows/release-please.yml ]]; then
  echo "[=] $REPO already has .github/workflows/release-please.yml — skipping."
  exit 0
fi
# If any existing workflow ALREADY calls release-please-action, this repo
# effectively has release automation — do not duplicate.
if grep -rlqE 'googleapis/release-please-action|googleapis/release-please' .github/workflows 2>/dev/null; then
  echo "[=] $REPO already uses release-please in another workflow — skipping."
  exit 0
fi
if gh pr list -R "$REPO" --head "$BRANCH" --state open --json number --jq '.[].number' | grep -q .; then
  echo "[=] $REPO already has an open PR on $BRANCH — skipping."
  exit 0
fi

# ---------- Detect language + current version ----------
LANG=simple
NAME="$BASENAME"
CURRENT_VERSION="0.1.0"

if [[ -f package.json ]]; then
  LANG=node
  NAME=$(jq -r '.name // empty' package.json 2>/dev/null || true); [[ -z "$NAME" ]] && NAME="$BASENAME"
  V=$(jq -r '.version // empty' package.json 2>/dev/null || true); [[ -n "$V" ]] && CURRENT_VERSION="$V"
elif [[ -f Cargo.toml ]]; then
  LANG=rust
  N=$(grep -m1 -oP '^name\s*=\s*"\K[^"]+' Cargo.toml || true); [[ -n "$N" ]] && NAME="$N"
  V=$(grep -m1 -oP '^version\s*=\s*"\K[^"]+' Cargo.toml || true); [[ -n "$V" ]] && CURRENT_VERSION="$V"
elif [[ -f pyproject.toml ]] || [[ -f setup.py ]] || [[ -f setup.cfg ]]; then
  LANG=python
  if [[ -f pyproject.toml ]]; then
    N=$(grep -m1 -oP '^name\s*=\s*"\K[^"]+' pyproject.toml || true); [[ -n "$N" ]] && NAME="$N"
    V=$(grep -m1 -oP '^version\s*=\s*"\K[^"]+' pyproject.toml || true); [[ -n "$V" ]] && CURRENT_VERSION="$V"
  fi
elif [[ -f go.mod ]]; then
  LANG=go
elif [[ -f pubspec.yaml ]]; then
  LANG=dart
  N=$(grep -m1 -oP '^name:\s*\K.+' pubspec.yaml || true); [[ -n "$N" ]] && NAME="$N"
  V=$(grep -m1 -oP '^version:\s*\K.+' pubspec.yaml || true); [[ -n "$V" ]] && CURRENT_VERSION="${V%%+*}"
elif [[ -f composer.json ]]; then
  LANG=php
  N=$(jq -r '.name // empty' composer.json 2>/dev/null || true); [[ -n "$N" ]] && NAME="$N"
fi

echo "[+] $REPO: lang=$LANG name=$NAME version=$CURRENT_VERSION default-branch=$DEFAULT_BRANCH"

# ---------- Write files ----------
mkdir -p .github/workflows
cp "$TEMPLATES/workflows/release-please.yml"  .github/workflows/release-please.yml
cp "$TEMPLATES/workflows/pr-title-lint.yml"   .github/workflows/pr-title-lint.yml
# Never clobber an existing copilot-instructions.md; drop ours next to it.
if [[ -f .github/copilot-instructions.md ]]; then
  cp "$TEMPLATES/copilot-instructions.md" .github/copilot-instructions.release-automation.md
else
  cp "$TEMPLATES/copilot-instructions.md" .github/copilot-instructions.md
fi

# Caller workflows must target the actual default branch
if [[ "$DEFAULT_BRANCH" != "main" ]]; then
  sed -i "s|branches: \[main\]|branches: [$DEFAULT_BRANCH]|" .github/workflows/release-please.yml
fi

sed "s|__PACKAGE_NAME__|$NAME|g" "$TEMPLATES/release-please-config/$LANG.json" > release-please-config.json

python3 -c "import json; open('.release-please-manifest.json','w').write(json.dumps({'.': '$CURRENT_VERSION'}) + '\n')"

if [[ "$LANG" == "simple" ]] && [[ ! -f version.txt ]]; then
  echo "$CURRENT_VERSION" > version.txt
fi

# Ensure a CHANGELOG seed exists (Release Please will take it over)
[[ -f CHANGELOG.md ]] || printf '# Changelog\n\nAll notable changes to this project are documented in this file by [Release Please].\n\n[Release Please]: https://github.com/googleapis/release-please\n' > CHANGELOG.md

# ---------- Commit on a branch ----------
git checkout -b "$BRANCH"
git add -A

# Use a local, non-destructive identity for the commit itself; author is still the pusher
USER_LOGIN=$(gh api user --jq .login)
git -c "user.name=$USER_LOGIN" -c "user.email=$USER_LOGIN@users.noreply.github.com" commit -m "$(cat <<'EOF'
chore: add release automation

Adds Release Please + Conventional Commits PR-title lint via the shared
reusable workflow in s-b-repo/release-automation. Copilot instructions
steer commits and PR titles into the Conventional Commits format so the
version bumps and changelog entries land correctly.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>
EOF
)"

git push --quiet -u origin "$BRANCH"

# ---------- Open PR ----------
PR_BODY=$(cat <<EOF
Adds per-feature / per-fix semver releases via **Release Please** on top of **Conventional Commits**, plus Copilot instructions so Copilot writes commits and PR titles in the right format.

### What this adds
- \`.github/workflows/release-please.yml\` — calls \`$HUB_REPO/.github/workflows/release.yml@$HUB_REF\`
- \`.github/workflows/pr-title-lint.yml\` — lints PR titles as Conventional Commits
- \`release-please-config.json\` — language: **$LANG**, package: \`$NAME\`
- \`.release-please-manifest.json\` — current: \`$CURRENT_VERSION\`
- \`.github/copilot-instructions.md\` — Conventional Commits rules for Copilot

### What happens next
1. Merge this PR.
2. The release workflow runs on the next push to \`$DEFAULT_BRANCH\`.
3. When there are releasable commits (\`feat\`, \`fix\`, etc.) since the last tag, Release Please opens a PR titled \`chore($DEFAULT_BRANCH): release X.Y.Z\`. Merging that PR tags the release and publishes a GitHub Release.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
EOF
)

gh pr create -R "$REPO" \
  --base "$DEFAULT_BRANCH" \
  --head "$BRANCH" \
  --title "chore: add release automation" \
  --body "$PR_BODY" \
  --label "$APPLY_LABEL" 2>/dev/null || \
gh pr create -R "$REPO" \
  --base "$DEFAULT_BRANCH" \
  --head "$BRANCH" \
  --title "chore: add release automation" \
  --body "$PR_BODY"

echo "[✓] PR opened on $REPO."
