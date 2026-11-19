# release-automation

Per-feature / per-fix semver versioning for every one of my repos, driven by **[Release Please]** on top of **[Conventional Commits]**, with Copilot instructions so Copilot writes commits and PR titles that feed the bot correctly.

- Reusable GitHub Actions workflow — one line per repo
- Pinned by commit SHA for every third-party action
- Language-aware config templates (Node, Python, Rust, Go, Dart, PHP, generic)
- Bootstrap script opens a PR per repo; nothing is pushed to `main` directly

## How it works

```
 developer PR  ─▶  PR Title lint (Conventional Commits)  ─▶  merge to main
                                                                 │
                                                                 ▼
                                                        release workflow runs
                                                                 │
                                       ┌───── commits releasable? ─────┐
                                       ▼                               ▼
                                   no release                  release-please opens
                                                               a PR: "chore: release X.Y.Z"
                                                                       │
                                                                       ▼
                                                        merge the release PR ─▶ tag + GitHub Release
```

## Use in a repo

Add two caller workflows and two config files. The caller workflows just point at this hub:

**`.github/workflows/release-please.yml`** (distinct filename so it can never clash with a bespoke `release.yml`)
```yaml
name: Release
on:
  push: { branches: [main] }
permissions:
  contents: write
  pull-requests: write
  issues: write
jobs:
  release:
    uses: s-b-repo/release-automation/.github/workflows/release.yml@v1
```

**`.github/workflows/pr-title-lint.yml`**
```yaml
name: PR Title
on:
  pull_request:
    types: [opened, edited, synchronize, reopened]
permissions:
  pull-requests: read
  statuses: write
jobs:
  lint:
    uses: s-b-repo/release-automation/.github/workflows/pr-title-lint.yml@v1
```

**`release-please-config.json`** — copy from `templates/release-please-config/<lang>.json` and replace `__PACKAGE_NAME__`.

**`.release-please-manifest.json`** — `{ ".": "0.0.1" }` (or your current version).

**`.github/copilot-instructions.md`** — copy from `templates/copilot-instructions.md`.

### One-shot bootstrap

```
./scripts/bootstrap-repo.sh owner/repo
```

Clones the target repo, detects language, writes all files, commits on a `chore/release-automation` branch, and opens a PR. Idempotent — safe to re-run.

### Fan out to every active repo

```
./scripts/rollout.sh              # dry-run, lists targets
./scripts/rollout.sh --apply      # actually opens PRs
```

Skips forks, archived, empty, and already-bootstrapped repos.

## Conventional Commits in 30 seconds

| Type | Bump |
| --- | --- |
| `feat:` | minor |
| `fix:` | patch |
| `feat!:` or `BREAKING CHANGE:` | major |
| `chore:` / `docs:` / `refactor:` / `test:` / `ci:` / `build:` / `style:` | none |

Full rules live in `templates/copilot-instructions.md`.

## Pinned action SHAs

| Action | Version | SHA |
| --- | --- | --- |
| `googleapis/release-please-action` | v5.0.0 | `45996ed1f6d02564a971a2fa1b5860e934307cf7` |
| `amannn/action-semantic-pull-request` | v6.1.2 | `2252a14e810aa9b85c2d560bd7070c802206ecf6` |

## License

MIT

[Release Please]: https://github.com/googleapis/release-please
[Conventional Commits]: https://www.conventionalcommits.org/
