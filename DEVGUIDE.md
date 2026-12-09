# Developer Guide

Contributor reference for PSWorktree (`wt`). End-user install and usage live in [README.md](README.md).

## Layout

```
src/PSWorktree/PSWorktree.psm1                the module: all helpers + the `wt` dispatcher + completers
src/PSWorktree/PSWorktree.psd1                module manifest (ModuleVersion is the release version)
src/PSWorktree/git-wt.ps1                     what the `git wt` alias runs (`wt install git` points it here)
src/PSWorktree/wt.sh                          the bash `wt` function (`wt install bash` sources it); LF only, see .gitattributes
tests/PSWorktree.Tests.ps1            Pester 5+ suite; builds throwaway git repos under $TestDrive
tests/Scripts.Tests.ps1               Pester suite for the dev scripts in scripts/, pointed at $TestDrive
changelog.d/                  one release-notes fragment per pull request; the release folds them into CHANGELOG.md
scripts/                      lint / test / pack / set-version / cut-changelog / dev-link
bucket/psworktree.json                Scoop manifest; this repo doubles as the Scoop bucket
.github/workflows/ci.yml      lint + test on pwsh and Windows PowerShell 5.1, and on pwsh on Linux (WSL), then pack
.github/workflows/release.yml manual release: stamp, test, pack, bump bucket, tag, GitHub Release
.gitconfig                    maintainer-only: makes this clone talk to GitHub as WizX20
Taskfile.yml                  `task --list`
```

## Running from source

```powershell
task link                   # link src/PSWorktree into your CurrentUser module path
Import-Module PSWorktree -Force     # after every edit
task unlink                 # remove the link
```

The link is a junction on Windows and a symbolic link on Linux (`~/.local/share/powershell/Modules`). Run `task link` again from another worktree and it points the link there, also when the old checkout is gone. `task link` runs under PowerShell 7, so the link lands in *its* module path (`Documents\PowerShell\Modules`); Windows PowerShell 5.1 reads `Documents\WindowsPowerShell\Modules` and does not see it. For 5.1, run the script under it as well: `powershell -File scripts/dev-link.ps1` (add `-Remove` to undo).

Or skip the link and load by path: `Import-Module ./src/PSWorktree -Force`.

Requires PowerShell 7 or Windows PowerShell 5.1, git, and [Task](https://taskfile.dev) for the `task` shortcuts (every task is a one-liner you can also run by hand).

## Tests and lint

```powershell
task check                  # lint + test, what CI runs
task lint                   # PSScriptAnalyzer over src/, scripts/, tests/
task test                   # Pester; `task test -- tests/PSWorktree.Tests.ps1` for one file
task help                   # print `wt --help` (the README quotes it verbatim)
```

- Tests need **Pester 5+** (`Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -Force -SkipPublisherCheck`) and lint needs **PSScriptAnalyzer** (`Install-Module PSScriptAnalyzer -Scope CurrentUser`). On CI both are installed on the fly when missing. The Pester 3.4 that ships with Windows cannot run the suite.
- The suite creates a bare `origin` plus a clone per test, so `add`, `checkout`, `rename`, `rm` and every `clean` classification (merged / squashed / open / no-commits / orphan) run against real git. Private helpers are reached with `InModuleScope PSWorktree`.
- `git wt` is tested for real too: those tests point `GIT_CONFIG_GLOBAL` at a throwaway file, register the alias, and run `git wt ...` as a child PowerShell - your own `~/.gitconfig` is never read or written. The profile tests mock `Get-WtProfilePath` and the bash ones `Get-WtBashrcPath`, so `$PROFILE` and `~/.bashrc` are never touched either.
- The bash function is run for real as well: Git Bash on Windows (found through `git --exec-path`, since the `bash.exe` on `PATH` may be WSL's launcher), plain bash on Linux.
- CI runs the suite on Linux too (pwsh, standing in for WSL). To try that locally, run `pwsh -File scripts/test.ps1` in a WSL distro with PowerShell 7. Run it from a clone on the Linux side: Linux git cannot read a Windows worktree under `/mnt/c`, because its gitdir holds a `C:/` path.
- `wt` prints through `Write-Host`; tests capture it with `6>&1` (the `Get-WtOutput { wt ... }` helper). Call `wt` with real switches inside the block — splatting `'-Force'` as a string would bind it positionally.
- The interactive picker and the `clean` menu read the console directly and are not under test; try them by hand in a repo with a few worktrees.
- When `task help` changes, paste it into the README's `git wt help` block. One line differs per machine: keep the Scoop path in `  - module: C:\Users\you\scoop\apps\psworktree\current` there. A test compares the two with that line normalised, so a help change without the README fails `task test`.

## GitHub account: everything as WizX20

This repo is published from a machine that also has a work GitHub account logged in to `gh`. Rather than `gh auth switch` back and forth, the repo carries a [`.gitconfig`](.gitconfig) that a maintainer includes once per clone:

```powershell
task setup      # = git config --local include.path ../.gitconfig
```

From then on, inside this clone:

- commits are authored as `WizX20 <…>`;
- `git push` / `git fetch` authenticate as WizX20 — the credential helper obtains that account's token from the keyring at call time via `gh auth token --user WizX20` and hands it to `gh auth git-credential` through `GH_TOKEN` (the CLI's helper otherwise only serves the *active* account);
- `git gh <anything>` (or `task gh -- <anything>`) runs the GitHub CLI the same way: `git gh pr create`, `git gh run watch`, …

Nothing is written to disk and the active `gh` account is untouched. Plain `gh` still uses whatever account is active — use `git gh` in this repo. Contributors never need any of this; without the include the file is inert.

## Release process

Releases are cut by `.github/workflows/release.yml`. It runs **once a week, Tuesday 06:00 UTC**, and on manual dispatch — nothing else triggers it:

```powershell
task release                    # release now: next patch version (or the manifest's version if that was never released)
task release VERSION=1.1.0      # release now with an explicit version
```

The `check` job decides first, on `main`:

1. **Anything to release?** If `main` is exactly the commit of the latest `v*` tag, stop quietly (the weekly run is a no-op on a quiet week) — unless that tag has no published GitHub Release: then fail, with the command that publishes its draft (see below).
2. **Which version?** The dispatch input if given; else the manifest's `ModuleVersion` when no tag for it exists yet (first release, or a bump made in a PR); else the next patch of it. For a **minor/major** bump, raise `ModuleVersion` in `src/PSWorktree/PSWorktree.psd1` in your PR — the next release ships exactly that.
3. **Validate** — plain `x.y.z`, no such tag yet, not below the manifest version.
4. **Gate on CI** — the CI run of that exact commit must be `success`; while it runs, the job waits (up to 20 minutes). An API error, or no CI run after five minutes, refuses the release rather than letting it through: the release job only tests under PowerShell 7 on Windows, so passing without CI's verdict could ship a regression on Linux or Windows PowerShell 5.1.

Then the `release` job, on the commit the `check` job verified — not whatever `main` is by then:

5. **Stamp** — `scripts/set-version.ps1` writes `ModuleVersion`; `scripts/cut-changelog.ps1 -FallbackFromGit` folds the `changelog.d/` fragments and any lines under `## [Unreleased]` into `## [x.y.z] - <date>`, grouped per Keep a Changelog section, deletes the fragments and extracts that section as the release notes. With no entries at all, the commit subjects since the last tag fill it, so write readable subjects even when you skip the changelog.
6. **Lint + test** the stamped module.
7. **Pack** — `scripts/pack.ps1` builds `dist/PSWorktree-x.y.z.zip` (top-level `PSWorktree/` folder with `PSWorktree.psd1`, `PSWorktree.psm1`, `LICENSE`, `NOTICE`) and prints its SHA256.
8. **Bump the bucket** — `bucket/psworktree.json` gets the new `version`, `url` and `hash`, edited in place.
9. **Commit** `chore: release vx.y.z` (as `github-actions[bot]`), the fragment deletions included.
10. **Draft the GitHub Release** `vx.y.z` with the zip attached and the changelog section as body — before anything reaches `main`.
11. **Tag + push** `vx.y.z` and the commit to `main` atomically: branch and tag land together or not at all.
12. **Publish** the draft as the latest release; from then on `scoop install` can download the zip.

When something fails on the way:

- **The push is refused** (`main` moved while the release ran): the draft is deleted and nothing is published. Run the release again.
- **Only publishing fails**: `main` and the tag are out, but the Scoop manifest on `main` points at a zip nobody can download until the draft is published. Publish it by hand with `git gh release edit vx.y.z --draft=false --latest`. Until you do, a release run on that commit stops with that command rather than reporting "nothing to release". Do not re-pack and upload a new zip: a rebuilt zip has another hash than the one the manifest carries. If the draft is gone, so is its zip — merge anything to `main` and release again.

### Repository setup

Done once, before `1.0.0` (2026-09-11); kept as the checklist for a repository like this one:

1. `WizX20/PSWorktree` is **public**: Scoop downloads release assets anonymously (see [Repo visibility](#repo-visibility)).
2. The `PSWORKTREE_RELEASE_TOKEN` secret (below), with a dated `maintenance` issue to rotate it (#5).
3. The ruleset `main` (below): pull requests only, squash merges only, the required checks listed there.
4. The issue labels from [CONTRIBUTING.md](CONTRIBUTING.md#issue-labels) (`triage`, the types, `status/*`) plus `maintenance`, `dependencies` and `ci`.
5. `task release` shipped the manifest's version; from then on the release workflow keeps `bucket/psworktree.json` in step. Before that first release the manifest carried a placeholder hash, and `scoop install` failed with a hash mismatch.

### Required secret: `PSWORKTREE_RELEASE_TOKEN`

`main` is protected by a ruleset (pull requests only, squash merges only, CI checks required, no force-push; only the repository admin may bypass). `GITHUB_TOKEN` cannot bypass rulesets on a user-owned repository, so the release commit is pushed with a maintainer token:

1. GitHub → Settings → Developer settings → Personal access tokens → **Fine-grained tokens** → Generate. Resource owner `WizX20`, repository access: only `PSWorktree` (ActionsMonitor has its own token, `ACTIONSMONITOR_RELEASE_TOKEN`), permissions: **Contents: Read and write** (Metadata: Read is added automatically). Expiry: one year at most — note the date.
2. `git gh secret set PSWORKTREE_RELEASE_TOKEN -R WizX20/PSWorktree` and paste the token.

Only the push step sees it, as a one-off header: neither checkout persists credentials, so lint, tests and the modules they install never run next to a token that may bypass the ruleset. The `check` job fails early with a clear message when the secret is missing. CI's required **release token expiry** job reads the token's real expiry from the API (`GitHub-Authentication-Token-Expiration` header) on every PR and push, and in a weekly scheduled CI run on Mondays (05:00 UTC, the day before the release): a warning 30 days out, a failure 14 days out, and a failure when the secret is missing — so an expiring token blocks merges until it is rotated, and no date has to be maintained by hand. A failed scheduled run emails the maintainer, so a quiet week no longer hides a lapsing token. GitHub disables scheduled workflows after 60 days without repository activity; in a stretch that quiet, the dated `maintenance` issue and GitHub's own expiry mail are the reminders left. A push with this token also triggers CI on `main` for the release commit — expected, one extra run per release. Without expiry the same can be done with a GitHub App added to the ruleset's bypass list; not worth it for one maintainer.

### Branch rules (ruleset `main`)

Managed on GitHub: **Settings → Rules → Rulesets → main**. Pull request required, `squash` the only merge method, required checks `lint + test (pwsh)`, `lint + test (powershell)`, `lint + test (pwsh-linux)`, `pack module zip` and `release token expiry`, deletion and force-push blocked; bypass list: repository admin only. Direct pushes to `main` are therefore impossible for everyone but the owner, and a PR cannot be squash-merged before CI is green.

### Repo visibility

Scoop fetches release assets over unauthenticated HTTPS. `WizX20/PSWorktree` must stay **public** for `scoop install` to work.

## Scoop bucket maintenance

- Manifest: `bucket/psworktree.json`. The release workflow bumps `version`/`url`/`hash`; `checkver: github` + `autoupdate` let `scoop update` find new releases.
- Users subscribe to the bucket straight from this repo: `scoop bucket add psworktree https://github.com/WizX20/PSWorktree`. The bucket name is a local alias for the repo URL — Scoop keys buckets by that alias, one repo each, so a second WizX20 project needs its own alias (ActionsMonitor's README uses `wizx20` for *its* repo). If the number of tools grows, the manifests belong together in one `WizX20/scoop-bucket` repo that the release workflows push into; until then, per-repo buckets keep each release self-contained.
- `psmodule.name: PSWorktree` makes Scoop junction `~/scoop/modules/PSWorktree` to the install dir and put `~/scoop/modules` on the user's `PSModulePath` (registry). `post_install` then patches `PSModulePath` in the running process and runs `wt install git` from `$dir` - Scoop's `current` junction, so the alias survives updates - which sets up `git wt` as a global git alias. It leaves the profile alone (the `wt` command is opt-in: `git wt install profile`), and unloads the module again unless the session had it loaded before. `post_uninstall` unloads it and removes the alias only when it points into `apps/psworktree/current`. It prints nothing: it runs on every update too (`wt update` included), and a leftover profile line is harmless thanks to `-ErrorAction SilentlyContinue` - the README's Uninstall section says so. `scoop update` runs the old `post_uninstall` and then the new `post_install`, so the alias is back straight away.
- Hook changes go live the moment they reach `main` - Scoop reads the manifest from the branch - but install the last *released* zip until the next release. Keep them working with that zip, or run `task release` right after the merge.
- To try a manifest change before a release, test the hook script on its own: copy `src/PSWorktree/*` into a fake `<tmp>\scoop\apps\psworktree\current`, point `$env:GIT_CONFIG_GLOBAL` at a throwaway file, load `bucket/psworktree.json`, and invoke `[scriptblock]::Create($m.post_install -join "`r`n")` with `$dir`, `$global` and a throwaway `$PROFILE` object defined.

## winget

Not yet. winget has no notion of PowerShell modules; publishing `wt` there means wrapping the module in an installer or a portable that also wires the profile. Tracked as a later addition — the README says so.

## Conventions

- **Changelog** — a user-visible change adds a fragment `changelog.d/<branch>.<section>.md` ([format](changelog.d/README.md)); `scripts/cut-changelog.ps1` folds the fragments into `CHANGELOG.md` at release and deletes them. Never edit released sections.
- **Help text** — `Show-WtHelp` is the contract; the README quotes it. Change both.
- **Commits** — new commits, no amends of published commits, no skipped hooks.
- **Deleting directories** — always through `Remove-WorktreePath`, never through `git worktree remove` on Windows.
