<p align="center">
  <img src="docs/psworktree-logo.png" alt="PSWorktree" width="420">
</p>

# PSWorktree

[![CI](https://github.com/WizX20/PSWorktree/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/WizX20/PSWorktree/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/WizX20/PSWorktree?label=release)](https://github.com/WizX20/PSWorktree/releases/latest)

A git worktree helper for PowerShell. One command — `git wt` out of the box, or plain `wt` once you add it to your profile — gives you an interactive picker to jump between worktrees, plus `list`, `add`, `checkout`, `rename`, `rm` and a `clean` that knows which branches already landed upstream — squash-merges included.

It understands the worktrees that **Claude Code** creates (`claude -w`, the `EnterWorktree` tool, `--worktree` sessions) under `<repo>/.claude/worktrees/`: they show up in the picker like any other worktree, `wt add` puts new ones in the same place, and `wt clean` sweeps them up once their PR is merged.

> See the [Changelog](CHANGELOG.md) for updates.

## License

This project is licensed under the [Business Source License 1.1](LICENSE) (BUSL-1.1). Free for personal, internal, academic, and non-commercial redistribution use; resale or paid commercial distribution is not permitted. Converts to Apache 2.0 on the Change Date (2030-09-01). All copies and forks must retain the [NOTICE](NOTICE) file.

## Requirements

- **Windows** 10 / 11
- **PowerShell 7** (recommended) or **Windows PowerShell 5.1**
- **git** 2.17 or newer on `PATH`
- Optional, for [bash](#optional-wt-in-git-bash-and-wsl): Git Bash; or WSL with PowerShell 7 installed in the distro

## Install

### Windows — Scoop (recommended)

```powershell
scoop bucket add psworktree https://github.com/WizX20/PSWorktree
scoop install psworktree
```

(This repo doubles as its own Scoop bucket. The first `psworktree` is just the local name you give that bucket; the second is the app, from `bucket/psworktree.json`.)

That is the whole setup. The install:

1. drops the `PSWorktree` module in `~/scoop/modules/` and adds that folder to your `PSModulePath`;
2. sets up **`git wt`**: a global git alias (`git config --global alias.wt`) that runs the module in a child PowerShell. It works **right away**, from any shell — PowerShell 7, Windows PowerShell, cmd, Git Bash.

Your PowerShell profile is not touched. For plain `wt`, which can also cd, see [the `wt` command](#optional-the-wt-command) below.

Update with `git wt update` (or `scoop update; scoop update psworktree` — the bare `scoop update` refreshes the bucket, without it Scoop can miss a release that is only minutes old); `scoop uninstall psworktree` takes the alias away again. See [Updates and privacy](#updates-and-privacy) for the daily check you can opt in to.

Upgrading from 1.1 or older? Those versions put the `Import-Module PSWorktree` line in your profile themselves. It stays, so `wt` keeps working, and the update adds `git wt` next to it.

### Optional: the `wt` command

`git wt` has one limit: git runs an alias in a child process, and a child process cannot change the directory of the shell that started it. So where `wt` would cd — Enter in the picker, `add`, `checkout`, `wt <name>` — `git wt` prints the way there instead:

```text
cd "C:\src\app\.claude\worktrees\feature-login"
```

To actually jump around, add the `wt` command to your PowerShell profile:

```powershell
git wt install profile
```

That appends one line to `$PROFILE.CurrentUserAllHosts` — `Import-Module PSWorktree -ErrorAction SilentlyContinue  # wt: git worktree helper (wt uninstall profile removes this)` — so every new PowerShell session has `wt`; in the current one, run `Import-Module PSWorktree`. `git wt` keeps working alongside, and both take the same commands.

- The profile is the one of the PowerShell that runs the command, and `git wt` uses PowerShell 7 when it is installed. To get `wt` in Windows PowerShell 5.1, run `Import-Module PSWorktree; wt install profile` from a 5.1 prompt.
- Why a profile line rather than auto-loading: `wt` is also the name of Windows Terminal's launcher (`wt.exe`), and PowerShell prefers the function over the executable only once the module is imported. Windows Terminal stays reachable as `wt.exe`.
- `wt uninstall profile` takes the line out again.

### Optional: `wt` in Git Bash and WSL

`git wt` already runs from Git Bash. For the cd as well, add the `wt` bash function:

```bash
git wt install bash
source ~/.bashrc     # or open a new Git Bash
```

That appends one line to `~/.bashrc`, which sources `wt.sh` from the module folder. The function runs `git wt` with `PSWORKTREE_CD_FILE` pointing at a temp file; `git wt` leaves the directory it would cd into there instead of printing it, and the function cd's once it returns. The terminal is never captured, so the picker works as usual — `wt`, `wt add feature/login`, `wt co EDU-1234-fix`, `wt <name>` all take you there, and `wt --help` works too. `wt uninstall bash` takes the line out again. Using zsh? Copy that line into `~/.zshrc`.

The picker needs a real console. Windows Terminal's Git Bash profile has one. The classic mintty window only has one when Git for Windows' pseudo-console support is on. Without a console, `wt` shows the `list` table instead.

**WSL.** The module also runs under PowerShell 7 on Linux:

1. [Install PowerShell](https://learn.microsoft.com/powershell/scripting/install/install-ubuntu) in the distro.
2. Point it at the module. Either use the Windows copy (`/mnt/c/Users/<you>/scoop/apps/psworktree/current`), or extract the release zip into `~/.local/share/powershell/Modules/`.
3. From WSL:

   ```bash
   pwsh -NoProfile -Command "Import-Module /mnt/c/Users/<you>/scoop/apps/psworktree/current/PSWorktree.psd1; wt install git; wt install bash"
   ```

That sets up `git wt` in WSL's own `~/.gitconfig` and the function in WSL's `~/.bashrc`. Keep those repos on the Linux side: a worktree made by Windows git records `C:/…` paths that Linux git cannot follow, and the other way round.

### Windows — winget

Coming later. Until then use Scoop or the manual install.

### Manual

1. Download `PSWorktree-<version>.zip` from [GitHub Releases](https://github.com/WizX20/PSWorktree/releases/latest).
2. Extract the `PSWorktree` folder into a directory on your `PSModulePath` — for PowerShell 7 that is `$HOME\Documents\PowerShell\Modules\`, for Windows PowerShell 5.1 `$HOME\Documents\WindowsPowerShell\Modules\`.
3. Set up `git wt`, [the `wt` command](#optional-the-wt-command), or both:

   ```powershell
   Import-Module PSWorktree
   wt install git        # git wt: a global git alias to the folder you extracted to
   wt install profile    # wt: an Import-Module line in your profile
   ```

   The alias names that folder; extract a new version somewhere else and run `wt install git` again.

   `wt update` tells you when a newer zip is out.

### From a checkout

```powershell
git clone https://github.com/WizX20/PSWorktree.git
cd PSWorktree
task link          # junctions src/PSWorktree into your CurrentUser module path
Import-Module PSWorktree -Force
wt install git     # optional: git wt, running this checkout
```

## Getting started

```powershell
git wt                       # pick a worktree: Up/Down, Enter to go there, Del to remove, type to filter
git wt add feature/login     # new branch + worktree
git wt co EDU-1234-fix       # existing branch (local or on origin) into a worktree
git wt list                  # who's where
git wt clean                 # remove worktrees whose branch already landed on origin/main|acceptance
```

With [the `wt` command](#optional-the-wt-command) — or [the bash function](#optional-wt-in-git-bash-and-wsl) — drop the `git`: `wt add feature/login` also cd's you into the new worktree, and Enter in the picker takes you there. Help is `git wt help` — `git wt --help` is answered by git itself, with what the alias runs.

`wt clean` shows its table as a checklist rather than ending in a blunt y/N: a box in front of every row. What clean would remove starts ticked, what it would keep starts unticked. Space ticks or unticks, Tab ticks or unticks every row shown, typing filters the list (ticks survive it), and Enter removes what is ticked; the footer counts the ticked rows and the space they free. Ticking a row clean would keep (an older branch that never merged, one whose PR was closed, a dirty or locked worktree) removes it by force: the row turns red, and Enter first lists the work it holds and asks y/N. The main worktree, the one you are in and the base branch have no box. Without a console to draw on — output piped, say — it prints the table and asks in a menu instead: everything, only the merged/squashed ones, only the never-diverged ones, only orphan directories, or by name with Tab completion. Outside the checklist, nothing with uncommitted or untracked work is removed unless you say `-Force`, and `-Force` tells you what it is about to delete. Every candidate is measured first, so the table shows what each one holds, `-DryRun` says how much a clean would free, and the closing line reports what it reclaimed — `node_modules`, `bin/` and `obj/` included.

## Help: `git wt help`

```text
wt - git worktree helper (works with git/Claude-created worktrees)

Two ways in, same commands: 'git wt ...', a global git alias that works from any shell,
and 'wt ...', which also cd's - the PowerShell command your profile can import ('git wt
install profile'), or the bash function for Git Bash and WSL ('git wt install bash').
git runs an alias in a child process, which cannot move your shell, so wherever the usage
below says cd, plain 'git wt' prints the path instead.

USAGE:
  wt                          interactive picker: Up/Down/PgUp/PgDn move, ENTER cd, DEL
                              removes the highlighted worktree (asks first), ESC cancel;
                              type to filter the list, ESC clears an active filter
  wt list                     print a static table (Cur/Name/Branch/Head)
  wt <name>                   cd to a worktree (exact or prefix match)
  wt add <branch> [base]      create a worktree under .claude/worktrees/ and cd in
                              (checks out existing local/remote branch, else creates it)
  wt checkout <branch> [dir]  check out an EXISTING branch - local or origin, fetched
                              if unknown - into .claude/worktrees/<dir> and cd in
                              (alias: wt co; never creates a branch, use 'wt add')
  wt rm <name> [-Force]       remove a worktree (refuses main/current; -Force if dirty/locked)
  wt rename <old> <new>       rename a worktree locally (alias: wt mv)
  wt clean [base]             remove every worktree whose branch already landed on the
                              upstream base - or never diverged from it - and delete that
                              local branch. Base defaults to origin/acceptance, else
                              origin/main|master, else origin/HEAD (alias: wt prune)
       -DryRun        only show what would go, and how much disk it would free
       -Yes           skip the checklist and take everything marked remove
       -IncludeGone   also take branches whose upstream was deleted but whose
                      content was not found on the base (closed-unmerged PRs)
       -KeepBranch    remove the worktree, keep the local branch
       -NoFetch       skip the 'git fetch --prune' first
       -Force         also take locked worktrees, and ones holding uncommitted
                      changes or untracked files
       -Orphans       also delete directories in the worktree dir that git no longer
                      knows about (leftovers of a half-finished removal)
  wt install git [-Force]     set up 'git wt': a global git alias to this module
  wt install profile          set up the 'wt' command: an Import-Module line in your
                              PowerShell profile, so every new session has it
  wt install bash             set up the 'wt' function for bash: a line in ~/.bashrc
                              that sources wt.sh, which runs 'git wt' and cd's after it
  wt uninstall git|profile|bash   take any of them out again
  wt update                   ask GitHub for the latest release and say how to update -
                              with Scoop it offers to run 'scoop update; scoop update
                              psworktree' and checks what got installed
  wt update notify on|off     opt in to (or out of) a check at most once a day
  wt version                  version, how it was installed, where it runs from
  wt help | -h | --help       show this help ('git wt --help' is answered by git itself)

NOTES:
  - <name> is the worktree directory basename; Tab-completion is available. A command
    wins over a worktree of the same name: a worktree called 'update' is 'wt upd'.
  - the picker filters as you type: the characters must appear in the name or branch
    in order, but not next to each other ('e94' finds EDU-9942-...), and spaces are
    ignored; rows carrying the filter literally are listed first. ESC clears an active
    filter, a second ESC closes the picker. DEL removes the highlighted worktree after
    a y/N confirmation - it refuses main and current, and offers -Force only when git
    keeps the directory back.
  - the picker and the clean checklist never grow past the window: with more worktrees
    than fit, the list scrolls with the highlight, a line under it counts the rows out
    of sight, and PgUp/PgDn move a page at a time.
  - clean shows its table as a checklist, with a box in front of every row: what it
    would remove starts ticked, what it would keep starts unticked. Up/Down move,
    SPACE ticks or unticks, TAB ticks every row shown (or unticks them, when all are),
    type to filter - ticks survive it - ENTER removes what is ticked, ESC cancels.
    Ticking a row clean would keep (not merged, gone, dirty, locked, detached) removes
    it by force: it turns red, and ENTER first lists what it holds and asks y/N - no
    keeps those and removes the rest. The main worktree, the current one and the base
    branch have no box. The footer counts the ticked rows and the space they free.
    -Yes skips it. Without a console to draw on, the table and a menu instead: all,
    only merged/squashed, only no-commits/untracked, only orphan dirs, or 's' to type
    names/branches (Tab completes).
  - worktrees land in <repo>/.claude/worktrees/ when the repo has a .claude dir,
    else in <repo>/.worktrees/. 'checkout' on an already-checked-out branch just cd's.
  - rm without -Force lets git do the delete, so it can hit MAX_PATH on deep
    node_modules/obj trees ("Filename too long"); git config --global core.longpaths true
    fixes that for git everywhere. rm -Force and clean bypass git and never hit it.
  - rename uses 'git worktree move': local only, leaves branch/remote untouched.
  - clean detects squash-merges (how PRs land on acceptance), not just fast-forward
    merges: it replays the branch as one commit on the merge-base and asks git cherry
    whether the base already carries that patch. Deletion goes through PowerShell, with
    robocopy as fallback - never git - so deep paths cannot trip MAX_PATH. Gitignored
    files (node_modules, generated config) never block a removal. Uncommitted edits and
    untracked-but-not-ignored files do: a file nobody has added yet reads the same as a
    stray one, so it is kept until -Force says otherwise, and -Force lists what it takes.
  - clean measures every candidate before it deletes anything: the Size column is the
    sum of the file sizes in that worktree (node_modules, bin/, obj/ included - what git
    ignores still takes up disk), junctions are not followed, and the closing line adds
    up only the removals that succeeded.
  - 'git wt' runs git-wt.ps1 from the module folder in pwsh (powershell.exe when there is
    no pwsh) without your profile. git starts it at the top of the worktree you are in.
    'install git' will not replace a 'wt' alias of another tool unless -Force. Under
    'git wt', rename refuses the worktree you are in: your shell holds that directory.
  - 'install profile' writes $PROFILE.CurrentUserAllHosts of the PowerShell running it -
    via 'git wt' that is pwsh; from Windows PowerShell 5.1 run it as 'wt install profile'.
    The line imports PSWorktree by name, so the module must sit on PSModulePath (Scoop,
    'task link' and the manual install all put it there).
  - 'install bash' writes ~/.bashrc; for zsh, copy that line into ~/.zshrc. The function
    hands 'git wt' a file in PSWORKTREE_CD_FILE, 'git wt' leaves the directory there
    instead of printing it, and the function cd's once it returns. 'wt --help' works.
    WSL: install pwsh in the distro and run 'install git' and 'install bash' from there;
    keep the repos on the Linux side - worktrees that Windows git made carry C:/ paths
    Linux git cannot follow, and the other way round.
  - nothing goes online unless you ask: 'wt update' checks once, 'wt update notify on'
    daily, in the background - its answer shows after a later command. It is one HEAD
    request to GitHub's releases page; no telemetry. Without either, wt prints a tip
    about it at most once a week; 'wt update notify off' stops that too. What it keeps:
    %LOCALAPPDATA%\PSWorktree\update.json (Linux: ~/.local/share/PSWorktree).
  - module: C:\Users\you\scoop\apps\psworktree\current
  - project: https://github.com/WizX20/PSWorktree
```

## Claude Code worktrees

Claude Code isolates parallel sessions in git worktrees under `<repo>/.claude/worktrees/<name>` (`claude --worktree`, the `EnterWorktree` tool, background jobs). Those directories are ordinary worktrees as far as git is concerned, which is exactly what `wt` operates on:

- **Find them** — the picker lists every worktree git knows about, Claude's included; type a few characters of the branch to filter.
- **Same layout for your own** — `wt add` and `wt checkout` put new worktrees in `.claude/worktrees/` whenever the repo has a `.claude` directory, so Claude's and yours sit side by side. Repos without one get `.worktrees/` instead.
- **Sweep after the merge** — `wt clean` recognises branches that landed as a squash-merge (the usual way a PR lands), not only fast-forwards, and removes the worktree plus the local branch, reporting the disk space that freed. `-Orphans` also removes leftover directories from a removal that died halfway.
- **Hooks that never ran** — repos that initialise a worktree from a `post-checkout` hook silently skip it when `core.hooksPath` is not wired up; `wt add` warns when it sees a `.githooks` folder without that setting.
- **Long names** — `wt add` warns when a worktree name is over 30 characters: deep build trees (`node_modules`, `obj`) under a long path blow past `MAX_PATH` on Windows.

## Updates and privacy

`wt` never goes online on its own. `wt update` checks once, when you type it; `wt update notify on` lets it check at most once a day — in a hidden background process, so no command ever waits for GitHub — and print one line after a later command when a newer release is out. Until you choose, `wt` prints a tip about this at most once a week; `wt update notify off` stops both the check and the tip. The check is a single HEAD request to `https://github.com/WizX20/PSWorktree/releases/latest` — GitHub sees an IP address and a user agent, nothing else is sent. What it remembers (the choice, when it last checked, the latest version it saw) sits in `update.json` under `%LOCALAPPDATA%\PSWorktree` (`~/.local/share/PSWorktree` on Linux); `wt version` shows where.

`wt update` knows how `wt` was installed: with Scoop it offers to run `scoop update; scoop update psworktree` (in a child process, so the update can replace the module that is running; a global install gets the command to run from an elevated shell instead) and then checks which version Scoop really installed, in a git checkout it tells you to `git pull`, and for a manual install it points at the download.

## Uninstall

- **Scoop:** `scoop uninstall psworktree` — the `git wt` alias goes with it. If you added the `wt` command or the bash function, run `wt uninstall profile` / `wt uninstall bash` first. Leftovers are harmless, so deleting them later is fine too: the profile line carries `-ErrorAction SilentlyContinue`, and the `.bashrc` line checks that `wt.sh` still exists.
- **Manual:** `wt uninstall git`, `wt uninstall profile` and `wt uninstall bash`, then delete the `PSWorktree` folder from your modules directory.
- The update-check state lives in `%LOCALAPPDATA%\PSWorktree` (`~/.local/share/PSWorktree` on Linux); delete that folder too if you want nothing left. It appears the first time `wt` prints the tip or you run `wt update`.

## Contributing

Bug reports, feature ideas, and pull requests welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) to get started. Running from source, tests, and the release pipeline are documented in [DEVGUIDE.md](DEVGUIDE.md). All participants are expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
