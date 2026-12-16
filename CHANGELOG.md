# Changelog

All notable changes to PSWorktree (`wt`) are listed here, newest first. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are [semantic](https://semver.org/).
New entries go in [changelog.d/](changelog.d/README.md), one file per pull request — the Release workflow folds them in here under the new version and date.

## [Unreleased]

## [1.5.0] - 2026-12-16

### Added

- feat: `wt update` asks GitHub for the latest release and says how to update; with Scoop it offers to run `scoop update; scoop update psworktree` and checks what got installed
- feat: `wt update notify on|off` opts in to (or out of) a check at most once a day, in the background, with a one-line notice after a later command; until you choose, a tip at most once a week
- feat: `wt version` shows the version, how `wt` was installed and where it runs from

### Changed

- chore: the Scoop uninstall hook no longer prints the profile-line reminder - it ran on every update too

## [1.4.0] - 2026-12-08

### Added

- feat: `wt clean` can force-remove worktrees it would keep (not merged, gone upstream, dirty, locked, detached): tick them in the checklist, and a y/N that names their work confirms it. The main worktree, the current one and the base branch cannot be ticked

### Changed

- feat: `wt clean` draws its table as the checklist, with a box in front of every row, instead of a separate checklist under the table; the Action column follows the box

### Fixed

- fix: the picker and the `wt clean` checklist fit in the window: a list longer than the console scrolls with the highlight, counts the rows out of sight, and PgUp/PgDn page through it

## [1.3.0] - 2026-11-03

### Added

- feat: `wt clean` ends in a checklist: every candidate starts ticked, Space unticks what should stay, Tab ticks or unticks every row shown, typing filters (ticks survive it), Enter removes what is ticked, and the footer counts the ticked rows and the space they free. Without a console the old menu is still there (#26)

## [1.2.2] - 2026-10-13

### Fixed

- fix: release pipeline - releases exactly the commit CI verified; pushes the release commit and tag atomically; drafts the GitHub Release before the push and publishes it after, so `main` never points Scoop at a missing zip; refuses to release when CI's verdict is unknown; keeps the release token out of every step but the push; the release token check also runs weekly and skips Dependabot's pull requests; PSScriptAnalyzer crashes are retried and every job has a timeout

## [1.2.1] - 2026-10-06

### Changed

- feat: cd from git wt in Git Bash, and run under pwsh in WSL (#19)

## [1.2.0] - 2026-09-29

### Added

- feat: `git wt` - a global git alias that runs `wt` from any shell (PowerShell 7, Windows PowerShell, cmd, Git Bash) without touching your PowerShell profile. A git alias runs in a child process, so where `wt` would cd, `git wt` prints the path
- feat: `wt install git|profile` and `wt uninstall git|profile` set up or take out the `git wt` alias and the profile line behind the `wt` command; profile edits keep its encoding (BOM, UTF-16, ANSI) intact
- feat: `wt` in Git Bash - `git wt install bash` adds a `wt` function to `~/.bashrc` that runs `git wt` and then cd's where it would (the directory comes back through the file named in `PSWORKTREE_CD_FILE`, so the picker stays interactive); `wt uninstall bash` takes it out (#18)
- feat: the module runs under PowerShell 7 on Linux, so WSL gets `git wt` and the bash function too; CI tests on Linux as well (#18)

### Fixed

- fix: `wt <Tab>` outside a git repo offers the sub-commands again instead of file names
- fix: in Windows PowerShell 5.1 with `$ErrorActionPreference = 'Stop'` (in a profile, say), `wt` outside a git repo no longer throws git's "not a git repository" - the module keeps its own preference
- fix: `wt` without a console to drive (output piped, or a terminal that gives native programs none) prints the table instead of failing in the picker

### Changed

- The Scoop install sets up `git wt` instead of adding `Import-Module PSWorktree` to your profile; the `wt` command is now opt-in with `git wt install profile`. A profile line from an earlier install keeps working, and `scoop uninstall` now removes the alias too

## [1.1.0] - 2026-09-22

### Added

- feat: `wt clean` shows the disk space each candidate holds (Size column), what `-DryRun` would free, and the total it reclaimed - `node_modules`, `bin/`, `obj/` included (#11)

### Fixed

- fix: `wt clean` and `wt list` no longer lose their trailing columns (State/Dirty/Action, Head) when a long branch name fills the console; the branch is clipped first, then the name, like the picker already does
- fix: a worktree directory named with `[` or `]` (or a repo path containing them) can now be entered, renamed and tab-completed; every path call is literal and the prefix match no longer goes through PowerShell wildcards, so a name ending in `[` no longer throws (#15)

### Changed

- chore: document the `status/planned` and `status/in-progress` issue labels in CONTRIBUTING

## [1.0.2] - 2026-09-15

### Changed

- chore: fail CI when the release token is about to expire (#9)
- chore: gate the release on the CI run of the exact commit (#4)

## [1.0.1] - 2026-09-11

### Changed

- chore: add the third issue template (Other) (#3)
- chore: push the release commit with a maintainer token (#2)
- chore(deps): Bump actions/checkout from 6 to 7 (#1)

## [1.0.0] - 2026-09-11

### Added

- First public release of `wt`, the PowerShell git worktree helper that lived in a profile script until now.
- Interactive picker (`wt`): Up/Down move, Enter cd, Del remove (asks first), Esc cancel; type to filter with a
  fuzzy subsequence match — `e94` finds `EDU-9942-…` — where literal hits are listed first.
- `wt list`, `wt <name>` (exact or prefix cd), `wt add <branch> [base]`, `wt checkout <branch> [dir]` (alias `co`),
  `wt rm <name> [-Force]`, `wt rename <old> <new>` (alias `mv`).
- `wt clean [base]` (alias `prune`): removes worktrees whose branch already landed on the upstream base — fast-forward
  **and squash-merged** — or never diverged from it, and deletes the local branch. Ends in a menu (all / merged /
  no-commits / orphans / pick by name with Tab completion); `-DryRun`, `-Yes`, `-IncludeGone`, `-KeepBranch`,
  `-NoFetch`, `-Force`, `-Orphans`.
- New worktrees land in `<repo>/.claude/worktrees/` when the repo has a `.claude` directory (the same place
  Claude Code's `claude -w` and `EnterWorktree` put theirs), else in `<repo>/.worktrees/`.
- Deletion never goes through git on Windows, so deep `node_modules`/`obj` trees cannot trip `MAX_PATH`
  (PowerShell first, robocopy as fallback).
- Tab completion for sub-commands, worktree names and branch names.
- Packaged as the `PSWorktree` PowerShell module; installable with Scoop from this repo's bucket.
