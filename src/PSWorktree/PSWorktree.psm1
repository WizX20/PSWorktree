# PSWorktree - git worktree helper for PowerShell: list / cd / add / checkout / rm / rename / clean any
# git worktree, the ones Claude Code creates under .claude/worktrees/ included.
# Exports one command, `wt`, which must run in the caller's session (it cd's you around),
# hence a module rather than an executable. It is reached two ways: as `git wt`, a global git
# alias to git-wt.ps1 (the default install - any shell, but a child process, so it prints
# where it would cd), and as the `wt` command itself once a profile imports the module. In
# bash, wt.sh wraps `git wt` in a function that does the cd. Windows first; pwsh on Linux
# (WSL) works too. Commands:
#   wt                    interactive picker (up/down, ENTER cd, DEL remove, type to filter)
#   wt list               static table (Cur/Name/Branch/Head)
#   wt <name>             cd to worktree (exact or prefix match)
#   wt add <branch> [base] create a worktree (+ branch if new) and cd in
#   wt checkout <branch>  check out an existing local/origin branch into a worktree (alias: wt co)
#   wt rm <name> [-Force] remove worktree (refuses main/current)
#   wt rename <old> <new> rename worktree locally (alias: wt mv)
#   wt clean [base]       remove worktrees whose branch landed upstream (incl. squash-merges)
#   wt install git|profile|bash   set up `git wt` (global git alias), the `wt` command (profile
#                                 line) or the `wt` bash function (~/.bashrc line, wt.sh)
#   wt update [notify on|off]     check for a new release / opt in to a daily check
#   wt version            version and install method

# Set by git-wt.ps1: running under `git wt`, in a child process of git.
$script:ViaGit = $false
# Windows first; pwsh on Linux (WSL) works too. $IsWindows does not exist in Windows PowerShell 5.1.
$script:OnWindows = [System.Environment]::OSVersion.Platform -eq 'Win32NT'
# Module functions look preferences up here before the caller's global scope. Windows
# PowerShell 5.1 turns git's stderr into errors even behind 2>$null, so a profile (or a test
# runner) with 'Stop' would make every "not a git repository" throw.
$ErrorActionPreference = 'Continue'
function Get-Worktrees {
    $wts = @(); $wt = $null
    git worktree list --porcelain 2>$null | ForEach-Object {
        if ($_ -like 'worktree *') { $wt = [ordered]@{ Path = $_.Substring(9); Branch = ''; Head = ''; Locked = $false } }
        elseif ($_ -like 'HEAD *') { $wt.Head = $_.Substring(5, 7) }
        elseif ($_ -like 'branch *') { $wt.Branch = ($_.Substring(7) -replace '^refs/heads/', '') }
        elseif ($_ -eq 'detached') { $wt.Branch = '(detached)' }
        elseif ($_ -like 'locked*') { $wt.Locked = $true }
        elseif ($_ -eq '' -and $wt) {
            $wts += [pscustomobject]@{ Name = Split-Path $wt.Path -Leaf; Branch = $wt.Branch; Head = $wt.Head; Path = $wt.Path; Locked = $wt.Locked }; $wt = $null
        }
    }
    if ($wt) { $wts += [pscustomobject]@{ Name = Split-Path $wt.Path -Leaf; Branch = $wt.Branch; Head = $wt.Head; Path = $wt.Path; Locked = $wt.Locked } }
    $wts
}
function Show-Worktrees {
    $cur = (git rev-parse --show-toplevel 2>$null) -replace '\\', '/'
    $rows = Get-Worktrees | ForEach-Object {
        $mark = if (($_.Path -replace '\\', '/') -eq $cur) { '*' } else { '' }
        [pscustomobject]@{ Cur = $mark; Name = $_.Name; Branch = $_.Branch; Head = $_.Head }
    }
    Write-WtTable @($rows) 'Cur', 'Name', 'Branch', 'Head'
}
function Test-WtPrefix {
    # Prefix match on typed text, taken literally. -like reads '[', ']', '*' and '?' as
    # pattern characters, so 'feat[1]' never matched and an unbalanced 'feat[' threw.
    param([string]$Text, [string]$Prefix)
    $Text.StartsWith($Prefix, [System.StringComparison]::OrdinalIgnoreCase)
}
function Resolve-Worktree {
    param([string]$Name)
    $wts = Get-Worktrees
    $m = $wts | Where-Object { $_.Name -eq $Name }
    if (-not $m) { $m = $wts | Where-Object { Test-WtPrefix $_.Name $Name } | Select-Object -First 1 }
    $m
}
function Set-WtLocation {
    # Every "cd in" goes through here. Under `git wt` this is a child process of git, and no
    # child can change its parent's directory. The bash function (wt.sh) names a file in
    # PSWORKTREE_CD_FILE and cd's to what it finds there afterwards; anyone else is told
    # where to go.
    param([string]$Path)
    if (-not $script:ViaGit) { Set-Location -LiteralPath $Path; return }
    $Path = ConvertTo-NativePath $Path
    if ($env:PSWORKTREE_CD_FILE) {
        [System.IO.File]::WriteAllText($env:PSWORKTREE_CD_FILE, $Path, (New-Object System.Text.UTF8Encoding $false))
        return
    }
    Write-Host "cd `"$Path`"" -ForegroundColor Cyan
    Write-Host "(git wt cannot change your shell's directory - wt can: git wt install profile, or install bash)" -ForegroundColor DarkGray
}
function Remove-Worktree {
    param([string]$Name, [switch]$Force)
    if (-not $Name) { Write-Host 'usage: wt rm <name> [-Force]' -ForegroundColor Yellow; return }
    $m = Resolve-Worktree $Name
    if (-not $m) { Write-Host "no worktree '$Name'" -ForegroundColor Yellow; return }
    $mp = $m.Path -replace '\\', '/'
    $cur = (git rev-parse --show-toplevel 2>$null) -replace '\\', '/'
    $main = ((git worktree list --porcelain 2>$null | Select-Object -First 1) -replace '^worktree ', '') -replace '\\', '/'
    if ($mp -eq $cur) { Write-Host "refusing: '$($m.Name)' is the current worktree" -ForegroundColor Red; return }
    if ($mp -eq $main) { Write-Host "refusing: '$($m.Name)' is the main worktree" -ForegroundColor Red; return }
    if ($Force) {
        # Skip git's own delete: it uses Win32 paths and dies on deep node_modules/obj trees.
        if (Remove-WorktreePath $m.Path) {
            git worktree prune
            Write-Host "removed worktree '$($m.Name)'" -ForegroundColor Green
        }
        else { Write-Host "could not delete $($m.Path) - files still open in it?" -ForegroundColor Yellow }
        return
    }
    git worktree remove $m.Path
    if ($LASTEXITCODE -eq 0) { Write-Host "removed worktree '$($m.Name)'" -ForegroundColor Green }
    else {
        Write-Host "git refused (dirty/locked?) - retry with: wt rm $($m.Name) -Force" -ForegroundColor Yellow
        Write-Host "  on 'Filename too long': git deletes through Win32 paths and deep node_modules/obj" -ForegroundColor DarkGray
        Write-Host "  trees blow past MAX_PATH. Fix it for git everywhere with:" -ForegroundColor DarkGray
        Write-Host "      git config --global core.longpaths true" -ForegroundColor DarkGray
        Write-Host "  (-Force does not need it - it deletes the directory without git.)" -ForegroundColor DarkGray
    }
}
function Rename-Worktree {
    param([string]$OldName, [string]$NewName)
    if (-not $OldName -or -not $NewName) { Write-Host 'usage: wt rename <old> <new>' -ForegroundColor Yellow; return }
    $m = Resolve-Worktree $OldName
    if (-not $m) { Write-Host "no worktree '$OldName'" -ForegroundColor Yellow; return }
    $mp = $m.Path -replace '\\', '/'
    $main = ((git worktree list --porcelain 2>$null | Select-Object -First 1) -replace '^worktree ', '') -replace '\\', '/'
    if ($mp -eq $main) { Write-Host "refusing: '$($m.Name)' is the main worktree" -ForegroundColor Red; return }
    $newPath = Join-Path (Split-Path $m.Path -Parent) $NewName
    if (Test-Path -LiteralPath $newPath) { Write-Host "target already exists: $newPath" -ForegroundColor Red; return }
    $cur = (git rev-parse --show-toplevel 2>$null) -replace '\\', '/'
    $inside = ($mp -eq $cur)
    if ($inside -and $script:ViaGit) {
        # Your shell (and git, which started us) sit in it, and this process cannot move them out.
        Write-Host "refusing: you are inside '$($m.Name)' and Windows cannot move a directory in use - cd out of it first (wt rename does that for you)" -ForegroundColor Red
        return
    }
    if ($inside) { Set-Location -LiteralPath (Split-Path $m.Path -Parent) }  # release dir so Windows can move it
    git worktree move $m.Path $newPath
    if ($LASTEXITCODE -eq 0) {
        Write-Host "renamed worktree '$($m.Name)' -> '$NewName'" -ForegroundColor Green
        if ($inside) { Set-Location -LiteralPath $newPath }
    }
    else {
        Write-Host "git worktree move failed (locked/dirty?)" -ForegroundColor Yellow
        if ($inside) { Set-Location -LiteralPath $m.Path }
    }
}
function Get-MainWorktreeRoot {
    ConvertTo-NativePath ((git worktree list --porcelain 2>$null | Select-Object -First 1) -replace '^worktree ', '')
}
function Get-WorktreeParent {
    # Where new worktrees go: .claude/worktrees/ in a Claude-enabled repo (gitignored,
    # matches `claude -w` and Claude's own worktrees), else a plain .worktrees/ sibling dir.
    param([string]$MainRoot)
    if (Test-Path -LiteralPath (Join-Path $MainRoot '.claude')) { Join-Path (Join-Path $MainRoot '.claude') 'worktrees' }
    else { Join-Path $MainRoot '.worktrees' }
}
function Test-WorktreeInit {
    # Repos that init worktrees from a post-checkout hook (e.g. a `task configure` step)
    # silently skip it when core.hooksPath isn't wired - the worktree then has no config.
    param([string]$MainRoot, [string]$Path)
    $want = Join-Path $MainRoot '.githooks'
    $hp = (git -C $MainRoot config core.hooksPath) 2>$null
    if ($hp -and -not [System.IO.Path]::IsPathRooted($hp)) { $hp = Join-Path $MainRoot $hp }
    $wired = $hp -and ((ConvertTo-Slash $hp).TrimEnd('/') -ieq (ConvertTo-Slash $want).TrimEnd('/'))
    if ((Test-Path -LiteralPath $want) -and -not $wired) {
        Write-Host "warning: repo ships .githooks but core.hooksPath is not set - worktree init hook did not run" -ForegroundColor Yellow
        Write-Host "         fix: git config core.hooksPath .githooks   (then re-init this worktree)" -ForegroundColor DarkGray
    }
    $name = Split-Path $Path -Leaf
    if ($name.Length -gt 30) {
        Write-Host "warning: name is $($name.Length) chars - deep build paths (node_modules/obj) can blow past MAX_PATH; a shorter name is safer" -ForegroundColor Yellow
    }
}
function Add-Worktree {
    param([string]$Branch, [string]$Base)
    if (-not $Branch) { Write-Host 'usage: wt add <branch> [<base-ref>]' -ForegroundColor Yellow; return }
    $mainRoot = Get-MainWorktreeRoot
    if (-not $mainRoot) { Write-Host 'not in a git repo' -ForegroundColor Red; return }
    $dir = $Branch -replace '[/\\]', '-'
    $path = Join-Path (Get-WorktreeParent $mainRoot) $dir
    if (Test-Path -LiteralPath $path) { Write-Host "path already exists: $path" -ForegroundColor Red; return }
    git show-ref --verify --quiet "refs/heads/$Branch"; $localExists = ($LASTEXITCODE -eq 0)
    git show-ref --verify --quiet "refs/remotes/origin/$Branch"; $remoteExists = ($LASTEXITCODE -eq 0)
    if ($localExists -or $remoteExists) {
        git worktree add $path $Branch          # existing branch (DWIM creates tracking for remote-only)
    }
    elseif ($Base) { git worktree add -b $Branch $path $Base }
    else { git worktree add -b $Branch $path }  # new branch from current HEAD
    if ($LASTEXITCODE -eq 0) {
        Write-Host "created worktree '$dir' on branch '$Branch'" -ForegroundColor Green
        Test-WorktreeInit $mainRoot $path
        Set-WtLocation $path
    }
    else { Write-Host 'git worktree add failed' -ForegroundColor Yellow }
}
function Enter-BranchWorktree {
    # wt checkout <branch> [dir]: check out an EXISTING branch (local or on origin) into a
    # worktree under the repo's worktree dir and cd in. Never creates a branch - use `wt add`.
    param([string]$Branch, [string]$Dir)
    if (-not $Branch) { Write-Host 'usage: wt checkout <branch> [<dir-name>]' -ForegroundColor Yellow; return }
    $mainRoot = Get-MainWorktreeRoot
    if (-not $mainRoot) { Write-Host 'not in a git repo' -ForegroundColor Red; return }
    $Branch = $Branch -replace '^origin/', ''
    $existing = Get-Worktrees | Where-Object { $_.Branch -eq $Branch } | Select-Object -First 1
    if ($existing) {
        Write-Host "'$Branch' already checked out in '$($existing.Name)'" -ForegroundColor Cyan
        Set-WtLocation $existing.Path; return
    }
    git show-ref --verify --quiet "refs/heads/$Branch"; $localExists = ($LASTEXITCODE -eq 0)
    git show-ref --verify --quiet "refs/remotes/origin/$Branch"; $remoteExists = ($LASTEXITCODE -eq 0)
    if (-not $localExists -and -not $remoteExists) {
        Write-Host "fetching origin..." -ForegroundColor DarkGray
        git fetch origin --quiet 2>$null
        git show-ref --verify --quiet "refs/remotes/origin/$Branch"; $remoteExists = ($LASTEXITCODE -eq 0)
    }
    if (-not $localExists -and -not $remoteExists) {
        Write-Host "no branch '$Branch' locally or on origin - create it with: wt add $Branch [base]" -ForegroundColor Red
        return
    }
    $dirName = if ($Dir) { $Dir } else { $Branch -replace '[/\\]', '-' }
    $path = Join-Path (Get-WorktreeParent $mainRoot) $dirName
    if (Test-Path -LiteralPath $path) { Write-Host "path already exists: $path" -ForegroundColor Red; return }
    if ($localExists) { git worktree add $path $Branch }
    else { git worktree add --track -b $Branch $path "origin/$Branch" }
    if ($LASTEXITCODE -eq 0) {
        $src = if ($localExists) { 'local' } else { 'origin' }
        Write-Host "checked out '$Branch' ($src) at $path" -ForegroundColor Green
        Test-WorktreeInit $mainRoot $path
        Set-WtLocation $path
    }
    else { Write-Host 'git worktree add failed' -ForegroundColor Yellow }
}
function Test-FuzzyMatch {
    # Subsequence match, case-insensitive: every character of the filter must occur in the
    # text in order, not necessarily next to each other - so 'e94' finds 'EDU-9942-mailing'.
    # Whitespace in the filter is skipped, which lets 'edu 9942' hit a dash-separated name.
    param([string]$Text, [string]$Filter)
    if (-not $Filter) { return $true }
    $t = $Text.ToLowerInvariant()
    $i = 0
    foreach ($c in $Filter.ToLowerInvariant().ToCharArray()) {
        if ([char]::IsWhiteSpace($c)) { continue }
        $i = $t.IndexOf($c, $i)
        if ($i -lt 0) { return $false }
        $i++
    }
    return $true
}
function Get-WorktreeFilterMatches {
    # Name and branch are matched as one string, so a filter may straddle both. Rows that
    # carry the filter literally lead: a loose subsequence hit ('ipf' also matches ci-fix
    # through prefetch) must not outrank the branch that actually reads 'ipfilter'.
    # Emits the rows plainly: the caller wraps in @(), and a comma-returned array would
    # survive that wrap as a single nested element.
    param([object[]]$Worktrees, [string]$Filter)
    $hits = @($Worktrees | Where-Object { Test-FuzzyMatch "$($_.Name) $($_.Branch)" $Filter })
    $needle = $Filter.Replace(' ', '').ToLowerInvariant()
    if (-not $needle) { return $hits }
    $direct = @($hits | Where-Object { "$($_.Name) $($_.Branch)".ToLowerInvariant().Contains($needle) })
    $loose = @($hits | Where-Object { -not "$($_.Name) $($_.Branch)".ToLowerInvariant().Contains($needle) })
    $direct + $loose
}
function Get-WtConsoleWidth {
    # WindowWidth throws when stdout is redirected (no console handle); fall back so a row
    # still prints instead of taking the whole picker down.
    $w = try { [Console]::WindowWidth - 1 } catch { $Host.UI.RawUI.WindowSize.Width - 1 }
    if (-not $w -or $w -lt 1) { $w = 119 }
    $w
}
function Format-WtCell {
    # Pad or clip to an exact column width; '..' marks a cut, so a clipped branch cannot be
    # misread as a short one.
    param([string]$Text, [int]$Width)
    if ($Width -lt 1) { return '' }
    if ($Text.Length -le $Width) { return $Text.PadRight($Width) }
    if ($Width -le 2) { return $Text.Substring(0, $Width) }
    $Text.Substring(0, $Width - 2) + '..'
}
function Get-WtDirSize {
    # Sum of file lengths under a directory, walked with DirectoryInfo instead of
    # Get-ChildItem -Recurse: an order of magnitude faster on a node_modules tree in
    # Windows PowerShell 5.1, and a directory that cannot be read (access denied, or a
    # path past MAX_PATH on 5.1) is skipped rather than aborting the walk. Reparse points
    # are not followed - a junction would count its target twice, or loop.
    param([string]$Path)
    $total = [long]0
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Path)
    while ($stack.Count -gt 0) {
        try {
            $dir = New-Object System.IO.DirectoryInfo ($stack.Pop())
            foreach ($f in $dir.EnumerateFiles()) { $total += $f.Length }
            foreach ($d in $dir.EnumerateDirectories()) {
                if (-not ($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { $stack.Push($d.FullName) }
            }
        }
        catch { continue }   # unreadable directory: skip it, keep walking the rest
    }
    $total
}
function Format-WtSize {
    # Explorer-style units (1024-based), one decimal at most. Formatted invariant on
    # purpose: the -f operator follows the console culture and prints '2,4 GB' on a
    # Dutch box.
    param([long]$Bytes)
    $units = 'B', 'KB', 'MB', 'GB', 'TB'
    $v = [double]$Bytes; $u = 0
    while ($v -ge 1024 -and $u -lt $units.Count - 1) { $v /= 1024; $u++ }
    $n = if ($u -eq 0) { [string]$Bytes } else { $v.ToString('0.#', [System.Globalization.CultureInfo]::InvariantCulture) }
    "$n $($units[$u])"
}
function Write-WtTable {
    # Format-Table -AutoSize drops whole trailing columns once the wide ones fill the
    # console, and the trailing columns are the ones that say what happens (State, Dirty,
    # Action). Clip the branch first, then the name, so every column stays on screen.
    param([object[]]$Rows, [string[]]$Columns)
    if (-not $Rows) { return }
    $w = @{}
    foreach ($c in $Columns) {
        $max = ($Rows | ForEach-Object { ([string]$_.$c).Length } | Measure-Object -Maximum).Maximum
        $w[$c] = [Math]::Max([int]$max, $c.Length)
    }
    $gap = 2
    $over = ($Columns | ForEach-Object { $w[$_] } | Measure-Object -Sum).Sum + $gap * ($Columns.Count - 1) - (Get-WtConsoleWidth)
    foreach ($c in 'Branch', 'Name') {
        if ($over -le 0 -or -not $w.ContainsKey($c)) { continue }
        $min = if ($c -eq 'Name') { 8 } else { 12 }
        $take = [Math]::Max(0, [Math]::Min($over, $w[$c] - $min)); $w[$c] -= $take; $over -= $take
    }
    $sep = ' ' * $gap
    $head = @(); $rule = @()
    foreach ($c in $Columns) { $head += Format-WtCell $c $w[$c]; $rule += '-' * $w[$c] }
    Write-Host ''
    Write-Host (($head -join $sep).TrimEnd()) -ForegroundColor Green
    Write-Host (($rule -join $sep).TrimEnd()) -ForegroundColor Green
    foreach ($r in $Rows) {
        $cells = foreach ($c in $Columns) { Format-WtCell ([string]$r.$c) $w[$c] }
        Write-Host (($cells -join $sep).TrimEnd())
    }
    Write-Host ''
}
function Write-WtLine {
    # One row of the picker, written as coloured segments - @{ T = text; F = fg; B = bg } -
    # and then blanked out to the console width, so a shorter frame cannot leave the
    # previous one showing while the highlight bar still ends where the row ends.
    param([object[]]$Segments)
    $w = Get-WtConsoleWidth
    $used = 0
    foreach ($s in $Segments) {
        if ($used -ge $w) { break }
        $text = [string]$s.T
        if ($used + $text.Length -gt $w) { $text = $text.Substring(0, $w - $used) }
        $p = @{ Object = $text; NoNewline = $true }
        if ($s.F) { $p.ForegroundColor = $s.F }
        if ($s.B) { $p.BackgroundColor = $s.B }
        Write-Host @p
        $used += $text.Length
    }
    Write-Host (' ' * ($w - $used))
}
function Get-WtHintSegments {
    # The key bar. Keys are lit and the labels dim, so the line reads as controls rather
    # than as one more table row.
    param([string]$Filter, [int]$Shown, [int]$Total)
    $key = 'Yellow'; $dim = 'DarkGray'
    if ($Filter) {
        return @(
            @{ T = '  filter '; F = $dim },
            @{ T = " $Filter "; F = 'Black'; B = $key },
            @{ T = "  $Shown/$Total match   "; F = 'Gray' },
            @{ T = 'backspace'; F = $key }, @{ T = ' deletes   '; F = $dim },
            @{ T = 'esc'; F = $key }, @{ T = ' clears   '; F = $dim },
            @{ T = 'enter'; F = $key }, @{ T = ' open'; F = $dim }
        )
    }
    @(
        @{ T = '  up/down'; F = $key }, @{ T = ' move   '; F = $dim },
        @{ T = 'enter'; F = $key }, @{ T = ' open   '; F = $dim },
        @{ T = 'del'; F = $key }, @{ T = ' remove   '; F = $dim },
        @{ T = 'esc'; F = $key }, @{ T = ' cancel   '; F = $dim },
        @{ T = 'type'; F = $key }, @{ T = ' to filter'; F = $dim }
    )
}
# The list block both the picker and the clean checklist draw in. Rows above the list (key
# bar, header) and below it (footer) are the caller's; the component owns the rows in
# between: how many fit in the window, which slice of the items they show, and a line that
# says what is scrolled out of sight. Open it, draw a frame per key, close it.
function Get-WtConsoleHeight {
    $h = try { [Console]::WindowHeight } catch { $Host.UI.RawUI.WindowSize.Height }
    if (-not $h -or $h -lt 1) { $h = 50 }
    $h
}
function Get-WtListWindow {
    # First item to show so $Sel stays in sight: scroll only as far as needed, never past
    # the end - a list that shrank under a filter slides back up rather than leaving a gap.
    param([int]$Count, [int]$Sel, [int]$Rows, [int]$Offset)
    if ($Rows -lt 1 -or $Count -le $Rows) { return 0 }
    if ($Sel -lt $Offset) { $Offset = $Sel }
    elseif ($Sel -ge $Offset + $Rows) { $Offset = $Sel - $Rows + 1 }
    [Math]::Max(0, [Math]::Min($Offset, $Count - $Rows))
}
function Get-WtListLayout {
    # How many item rows the block gets: every item when they fit in the window, else what
    # the window leaves after the caller's rows, the scroll line and one row of slack (the
    # cursor ends below the block). Never fewer than three.
    param([int]$Count, [int]$Above, [int]$Below, [int]$WindowHeight)
    $Count = [Math]::Max(1, $Count)   # 'nothing matches' still needs its row
    $room = $WindowHeight - $Above - $Below - 1
    if ($Count -le $room) { return @{ Rows = $Count; Scroll = $false } }
    @{ Rows = [Math]::Max(3, $room - 1); Scroll = $true }
}
function Open-WtList {
    # Reserve the block's rows up-front so the buffer scrolls ONCE now; then anchor Top to
    # the top of the reserved region. Avoids a stale top near the buffer bottom. The block
    # keeps this height while a filter shrinks the list, so a frame always overwrites the last.
    param([int]$Count, [int]$Above, [int]$Below)
    $l = Get-WtListLayout $Count $Above $Below (Get-WtConsoleHeight)
    $height = $Above + $l.Rows + [int]$l.Scroll + $Below
    [Console]::CursorVisible = $false
    for ($i = 0; $i -lt $height; $i++) { Write-Host '' }
    $top = [Console]::CursorTop - $height
    if ($top -lt 0) { $top = 0 }
    @{ Top = $top; Height = $height; Rows = $l.Rows; Scroll = $l.Scroll; Offset = 0 }
}
function Write-WtListBody {
    # One frame of the item rows: the slice around $Sel, drawn by $DrawRow ($item, $selected
    # -> segments for Write-WtLine), blank rows up to the reserved height, then the scroll line.
    param([hashtable]$List, [object[]]$Items, [int]$Sel, [scriptblock]$DrawRow, [string]$Empty)
    $List.Offset = Get-WtListWindow $Items.Count $Sel $List.Rows $List.Offset
    $end = [Math]::Min($Items.Count, $List.Offset + $List.Rows)
    $shown = 0
    for ($i = $List.Offset; $i -lt $end; $i++) {
        Write-WtLine (& $DrawRow $Items[$i] ($i -eq $Sel))
        $shown++
    }
    if (-not $Items.Count) { Write-WtLine @(@{ T = "  $Empty"; F = 'Yellow' }); $shown = 1 }
    for ($i = $shown; $i -lt $List.Rows; $i++) { Write-WtLine @(@{ T = '' }) }
    if ($List.Scroll) { Write-WtLine (Get-WtListScrollLine $Items.Count $List.Offset $end) }
}
function Get-WtListScrollLine {
    # What is out of sight. Plain ASCII: a Windows PowerShell 5.1 console in a legacy code
    # page draws arrows as '?'.
    param([int]$Count, [int]$Offset, [int]$End)
    $parts = @()
    if ($Offset -gt 0) { $parts += "^ $Offset more above" }
    if ($End -lt $Count) { $parts += "v $($Count - $End) more below" }
    if (-not $parts) { return @(@{ T = '' }) }
    @(@{ T = '  ' + ($parts -join '   ') + '   '; F = 'DarkGray' }, @{ T = 'pgup/pgdn'; F = 'Yellow' }, @{ T = ' page'; F = 'DarkGray' })
}
function Close-WtList {
    # Blank the whole block and leave the cursor at its top, as if it was never drawn.
    param([hashtable]$List)
    [Console]::CursorVisible = $true
    [Console]::SetCursorPosition(0, $List.Top)
    $blank = ' ' * (Get-WtConsoleWidth)
    for ($i = 0; $i -lt $List.Height; $i++) { Write-Host $blank }
    [Console]::SetCursorPosition(0, $List.Top)
}
function Move-WtListSel {
    # The movement keys of every list: up/down wrap, home/end, page up/down by $Page and
    # stopping at the ends. Returns the new index, or $null for any other key.
    param([string]$Key, [int]$Sel, [int]$Count, [int]$Page)
    if (-not $Count) {
        if ($Key -in 'UpArrow', 'DownArrow', 'Home', 'End', 'PageUp', 'PageDown') { return 0 }
        return $null
    }
    $Page = [Math]::Max(1, $Page)
    switch ($Key) {
        'UpArrow' { return ($Sel - 1 + $Count) % $Count }
        'DownArrow' { return ($Sel + 1) % $Count }
        'Home' { return 0 }
        'End' { return $Count - 1 }
        'PageUp' { return [Math]::Max(0, $Sel - $Page) }
        'PageDown' { return [Math]::Min($Count - 1, $Sel + $Page) }
    }
    $null
}
function Show-WorktreePicker {
    # Draw the list and report what the user asked for: @{ Action; Worktree; Filter }.
    # Kept apart from Select-Worktree so a removal runs outside the drawn block, with the
    # console back under normal control, and the list redrawn from scratch afterwards.
    param([object[]]$All, [string]$Filter = '')
    $cur = ConvertTo-Slash (git rev-parse --show-toplevel 2>$null)
    $nameW = ($All | ForEach-Object { $_.Name.Length } | Measure-Object -Maximum).Maximum
    $brW = ($All | ForEach-Object { $_.Branch.Length } | Measure-Object -Maximum).Maximum
    # Keep the block inside the console: the branch column gives way first, the name after.
    $over = ($nameW + $brW + 15) - (Get-WtConsoleWidth)
    if ($over -gt 0) {
        $take = [Math]::Max(0, [Math]::Min($over, $brW - 12)); $brW -= $take; $over -= $take
    }
    if ($over -gt 0) { $nameW = [Math]::Max(8, $nameW - $over) }
    $wts = @(Get-WorktreeFilterMatches $All $Filter)
    $sel = 0
    for ($i = 0; $i -lt $wts.Count; $i++) { if ((ConvertTo-Slash $wts[$i].Path) -eq $cur) { $sel = $i } }
    $rule = '  ' + ('-' * ($nameW + $brW + 13))
    # Key bar with a blank row on either side, so it reads as a header and not as the
    # first list row; then column header and rule. The list component does the rest.
    $list = Open-WtList $All.Count 5 0
    $drawRow = {
        param($w, [bool]$Selected)
        $isCur = (ConvertTo-Slash $w.Path) -eq $cur
        $mark = if ($isCur) { '*' } else { ' ' }
        $nameCell = (Format-WtCell $w.Name $nameW) + '  '
        $brCell = (Format-WtCell $w.Branch $brW) + '  '
        if ($Selected) {
            return @(
                @{ T = "$mark "; F = 'Black'; B = 'Cyan' },
                @{ T = $nameCell; F = 'Black'; B = 'Cyan' },
                @{ T = $brCell; F = 'Black'; B = 'Cyan' },
                @{ T = $w.Head; F = 'Black'; B = 'Cyan' })
        }
        $nameColor = if ($isCur) { 'Green' } else { 'White' }
        @(
            @{ T = "$mark "; F = 'Green' },
            @{ T = $nameCell; F = $nameColor },
            @{ T = $brCell; F = 'DarkGray' },
            @{ T = $w.Head; F = 'DarkGray' })
    }
    $result = @{ Action = 'cancel'; Worktree = $null; Filter = $Filter }
    $done = $false
    try {
        while (-not $done) {
            [Console]::SetCursorPosition(0, $list.Top)
            Write-WtLine @(@{ T = '' })
            Write-WtLine (Get-WtHintSegments $Filter $wts.Count $All.Count)
            Write-WtLine @(@{ T = '' })
            Write-WtLine @(
                @{ T = '  ' + (Format-WtCell 'NAME' $nameW) + '  '; F = 'DarkGray' },
                @{ T = (Format-WtCell 'BRANCH' $brW) + '  '; F = 'DarkGray' },
                @{ T = 'HEAD'; F = 'DarkGray' })
            Write-WtLine @(@{ T = $rule; F = 'DarkGray' })
            Write-WtListBody $list $wts $sel $drawRow "nothing matches '$Filter'"
            $k = [Console]::ReadKey($true)
            $before = $Filter
            $moved = Move-WtListSel ([string]$k.Key) $sel $wts.Count $list.Rows
            if ($null -ne $moved) { $sel = $moved; continue }
            switch ($k.Key) {
                'Enter' { if ($wts.Count) { $result.Action = 'open'; $result.Worktree = $wts[$sel]; $done = $true } }
                'Delete' { if ($wts.Count) { $result.Action = 'remove'; $result.Worktree = $wts[$sel]; $done = $true } }
                'Escape' { if ($Filter) { $Filter = '' } else { $done = $true } }
                'Backspace' { if ($Filter) { $Filter = $Filter.Substring(0, $Filter.Length - 1) } }
                default { if ($k.KeyChar -and -not [char]::IsControl($k.KeyChar)) { $Filter += $k.KeyChar } }
            }
            if ($Filter -ne $before) {
                # Keep the highlight on the worktree it was on while the set shrinks around it.
                $keep = if ($wts.Count) { $wts[$sel].Path } else { '' }
                $wts = @(Get-WorktreeFilterMatches $All $Filter)
                $sel = 0
                for ($i = 0; $i -lt $wts.Count; $i++) { if ($wts[$i].Path -eq $keep) { $sel = $i } }
            }
        }
    }
    finally { Close-WtList $list }
    $result.Filter = $Filter
    $result
}
function Remove-PickedWorktree {
    # DEL in the picker: name what is about to go, ask, then hand the work to 'wt rm'.
    param([object]$Worktree)
    $p = ConvertTo-Slash $Worktree.Path
    if ($p -eq (ConvertTo-Slash (git rev-parse --show-toplevel 2>$null))) {
        Write-Host "refusing: '$($Worktree.Name)' is the current worktree" -ForegroundColor Red
        return
    }
    if ($p -eq (ConvertTo-Slash (Get-MainWorktreeRoot))) {
        Write-Host "refusing: '$($Worktree.Name)' is the main worktree" -ForegroundColor Red
        return
    }
    Write-Host "remove worktree '$($Worktree.Name)'" -ForegroundColor Yellow
    Write-Host "  branch: $($Worktree.Branch)" -ForegroundColor DarkGray
    Write-Host "  path:   $($Worktree.Path)" -ForegroundColor DarkGray
    if ((Read-Host 'delete it? [y/N]').Trim().ToLower() -notin 'y', 'yes') {
        Write-Host 'kept' -ForegroundColor DarkGray
        return
    }
    Remove-Worktree $Worktree.Name
    if (Test-Path -LiteralPath $Worktree.Path) {
        # git kept it: uncommitted edits, untracked files or a lock. Say what -Force costs.
        Write-Host 'still there - it holds uncommitted or untracked files, or it is locked' -ForegroundColor Yellow
        if ((Read-Host 'force-delete it, losing whatever was not committed? [y/N]').Trim().ToLower() -in 'y', 'yes') {
            Remove-Worktree $Worktree.Name -Force
        }
        else {
            Write-Host 'kept' -ForegroundColor DarkGray
        }
    }
}
function Select-Worktree {
    $filter = ''
    while ($true) {
        $all = @(Get-Worktrees)
        if (-not $all) { return }
        if (-not (Test-WtConsole)) { Show-Worktrees; return }
        # Last object only: a stray write inside the picker must not turn this into an array.
        $r = Show-WorktreePicker $all $filter | Select-Object -Last 1
        if (-not $r) { return }
        $filter = $r.Filter
        if ($r.Action -eq 'open') { Set-WtLocation $r.Worktree.Path; return }
        if ($r.Action -ne 'remove') { return }
        Remove-PickedWorktree $r.Worktree   # then loop: the list is read fresh and redrawn
    }
}
function ConvertTo-Slash {
    # Normalise a Windows path for comparison. [char]92 avoids a literal backslash here.
    param([string]$Path)
    if ($Path) { $Path.Replace([char]92, '/') } else { '' }
}
function ConvertTo-NativePath {
    # git reports C:/x/y; Windows tools and people expect C:\x\y. Elsewhere '/' is right as is,
    # and a '\' would make a relative name out of /home/me/repo.
    param([string]$Path)
    if ($script:OnWindows -and $Path) { $Path.Replace('/', [char]92) } else { $Path }
}
function Get-CleanBaseRef {
    # Upstream branch that PRs land on. Prefer origin/acceptance (teams that PR into an integration branch),
    # then origin/HEAD, then the usual defaults. Never guesses 'main' first on purpose.
    param([string]$Base)
    if ($Base) {
        if ($Base -notlike 'origin/*') {
            git show-ref --verify --quiet "refs/remotes/origin/$Base"
            if ($LASTEXITCODE -eq 0) { return "origin/$Base" }
        }
        git rev-parse --verify --quiet "$Base^{commit}" > $null
        if ($LASTEXITCODE -eq 0) { return $Base }
        Write-Host "unknown base ref '$Base'" -ForegroundColor Red; return $null
    }
    foreach ($c in 'acceptance', 'main', 'master') {
        git show-ref --verify --quiet "refs/remotes/origin/$c"
        if ($LASTEXITCODE -eq 0) { return "origin/$c" }
    }
    $head = (git symbolic-ref --quiet --short refs/remotes/origin/HEAD) 2>$null
    if ($head) { return $head }
    Write-Host 'could not determine an upstream base ref - pass one: wt clean <base>' -ForegroundColor Red
    $null
}
function Get-BranchMergeState {
    # merged     : tip is already contained in base - its commits landed
    # no-commits : contained in base and never pushed, so it never had commits of its own
    # squashed   : branch content landed as a squash/rebase commit - patch-equivalent
    #              commit exists in base, so --merged/ancestor checks miss it. Detected by
    #              replaying the branch tree as one commit on the merge-base and asking
    #              git cherry whether base already has that patch.
    # gone       : upstream tracking branch was deleted, content not found in base
    # open       : still has work not in base
    param([string]$Branch, [string]$Base)
    $track = (git for-each-ref --format='%(upstream:track)' "refs/heads/$Branch") 2>$null
    $gone = ($track -eq '[gone]')
    git merge-base --is-ancestor $Branch $Base 2>$null
    if ($LASTEXITCODE -eq 0) {
        $upstream = (git for-each-ref --format='%(upstream)' "refs/heads/$Branch") 2>$null
        if (-not $upstream) { return @{ State = 'no-commits'; Gone = $false } }
        return @{ State = 'merged'; Gone = $gone }
    }
    $mb = (git merge-base $Base $Branch) 2>$null
    if ($LASTEXITCODE -eq 0 -and $mb) {
        $tree = (git rev-parse "$Branch^{tree}") 2>$null
        $fake = (git commit-tree $tree -p $mb -m squash-probe) 2>$null
        if ($fake) {
            $cherry = (git cherry $Base $fake) 2>$null
            if ($cherry -and ($cherry -join '') -like '-*') { return @{ State = 'squashed'; Gone = $gone } }
        }
    }
    if ($gone) { return @{ State = 'gone'; Gone = $true } }
    @{ State = 'open'; Gone = $false }
}
function Get-UntrackedFiles {
    # Untracked and NOT ignored: what would be lost with no way to get it back.
    param([string]$Path)
    , @((git -C $Path status --porcelain) 2>$null | Where-Object { $_ -like '??*' } | ForEach-Object { $_.Substring(3) })
}
function Get-WorktreeDirtyState {
    # clean | untracked (new files git does not track yet; ignored ones - node_modules,
    #                    generated config - do not show up here at all)
    #       | modified  (tracked edits or staged changes - real work, keep by default)
    param([string]$Path)
    $lines = @((git -C $Path status --porcelain) 2>$null)
    if (-not $lines) { return 'clean' }
    if ($lines | Where-Object { $_ -notlike '??*' }) { return 'modified' }
    'untracked'
}
function Remove-WorktreePath {
    # 'git worktree remove' deletes the tree through the Win32 API and dies on deep
    # node_modules/obj nesting with "Filename too long" - and then blocks the whole run on
    # git's interactive "Should I try again? (y/n)" prompt. PowerShell deletes it instead;
    # if even that balks, robocopy mirrors an empty dir over it - robocopy has no MAX_PATH limit.
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    if (-not $script:OnWindows) { return $false }   # no MAX_PATH there, and no robocopy either
    # Left over: read-only bits, or a Windows PowerShell 5.1 host that is not long-path aware.
    $empty = Join-Path ([System.IO.Path]::GetTempPath()) ("wt-empty-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $empty -Force | Out-Null
    try {
        robocopy $empty $Path /MIR /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    }
    finally { Remove-Item -LiteralPath $empty -Recurse -Force -ErrorAction SilentlyContinue }
    -not (Test-Path -LiteralPath $Path)
}
function Read-WithCompletion {
    # Read-Host cannot complete on Tab, so drive the console directly: printable keys append,
    # Backspace deletes, Tab cycles the candidates matching the token after the last separator.
    param([string]$Prompt, [string[]]$Candidates)
    if ($Host.Name -ne 'ConsoleHost') { return Read-Host ($Prompt.TrimEnd(': ')) }
    Write-Host $Prompt -NoNewline
    $buf = ''; $hits = @(); $hi = 0; $tabbed = $null
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Enter') { Write-Host ''; return $buf }
        if ($k.Key -eq 'Escape') { Write-Host ''; return '' }
        if ($k.Key -eq 'Backspace') {
            if ($buf.Length -gt 0) { $buf = $buf.Substring(0, $buf.Length - 1); [Console]::Write("`b `b") }
            $tabbed = $null
            continue
        }
        if ($k.Key -eq 'Tab') {
            $sep = $buf.LastIndexOfAny([char[]]@(',', ' '))
            $head = $buf.Substring(0, $sep + 1)
            $tok = $buf.Substring($sep + 1)
            if ($tabbed -ne $buf) { $hits = @($Candidates | Where-Object { Test-WtPrefix $_ $tok }); $hi = 0 }
            elseif ($hits.Count -gt 0) { $hi = ($hi + 1) % $hits.Count }
            if ($hits.Count -gt 0) {
                $new = $head + $hits[$hi]
                for ($i = 0; $i -lt $buf.Length; $i++) { [Console]::Write("`b `b") }
                [Console]::Write($new)
                $buf = $new; $tabbed = $buf
            }
            continue
        }
        if ($k.KeyChar -and -not [char]::IsControl($k.KeyChar)) {
            $buf += $k.KeyChar; [Console]::Write($k.KeyChar); $tabbed = $null
        }
    }
}
function Resolve-CleanSelection {
    # Turn a typed line into rows: exact name/branch match first, then prefix. Unknown tokens
    # are reported rather than silently dropped - a typo must not quietly shrink the set.
    param([object[]]$Doomed, [string]$Line)
    $picked = @(); $missed = @()
    foreach ($tok in ($Line -split '[, ]+' | Where-Object { $_ })) {
        $hit = @($Doomed | Where-Object { $_.Name -eq $tok -or $_.Branch -eq $tok })
        if (-not $hit) { $hit = @($Doomed | Where-Object { (Test-WtPrefix $_.Name $tok) -or (Test-WtPrefix $_.Branch $tok) }) }
        if ($hit) { $picked += $hit } else { $missed += $tok }
    }
    if ($missed) { Write-Host "  not a candidate: $($missed -join ', ')" -ForegroundColor Yellow }
    , @($picked | Sort-Object Path -Unique)
}
function Test-WtConsole {
    # The picker and the checklist drive the console directly. Without one to drive (another
    # host, piped output, or a terminal that gives native programs no console) a table or a
    # plain prompt has to do.
    $Host.Name -eq 'ConsoleHost' -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected
}
function New-WtChecklistState {
    # Everything the checklist knows, kept apart from drawing so the keys can be tested
    # without a console. What a plain clean would take starts ticked, so Enter right away
    # does just that; the rows it would keep start unticked, and ticking one forces it.
    # Fixed rows (main, current, base branch) are shown but never ticked.
    param([object[]]$Rows)
    $ticked = @{}
    foreach ($r in $Rows) { $ticked[$r.Path] = [bool]$r.Remove -and -not $r.Fixed }
    # Page: how far PageUp/PageDown move - the drawn list sets it to the rows it shows.
    @{ Rows = $Rows; View = @($Rows); Filter = ''; Sel = 0; Ticked = $ticked; Result = $null; Page = 10 }
}
function Invoke-WtChecklistKey {
    # One key press: moves, ticks or filters, or ends with Result = 'confirm' | 'cancel'.
    # Typed characters filter, as in the picker, so 'tick all' cannot be a letter: Tab ticks
    # every row shown - or unticks them, when they all are already. Ticks survive the filter.
    param([hashtable]$State, [string]$Key, [char]$Char)
    $view = $State.View
    $before = $State.Filter
    $moved = Move-WtListSel $Key $State.Sel $view.Count $State.Page
    if ($null -ne $moved) { $State.Sel = $moved; return }
    switch ($Key) {
        'Spacebar' {
            if ($view.Count -and -not $view[$State.Sel].Fixed) { $p = $view[$State.Sel].Path; $State.Ticked[$p] = -not $State.Ticked[$p] }
        }
        'Tab' {
            $open = @($view | Where-Object { -not $_.Fixed })
            $all = @($open | Where-Object { $State.Ticked[$_.Path] }).Count -eq $open.Count
            foreach ($r in $open) { $State.Ticked[$r.Path] = -not $all }
        }
        'Enter' { $State.Result = 'confirm' }
        'Escape' { if ($State.Filter) { $State.Filter = '' } else { $State.Result = 'cancel' } }
        'Backspace' { if ($State.Filter) { $State.Filter = $State.Filter.Substring(0, $State.Filter.Length - 1) } }
        default { if ($Char -and -not [char]::IsControl($Char)) { $State.Filter += $Char } }
    }
    if ($State.Filter -ne $before) {
        # Keep the highlight on the row it was on while the set shrinks around it.
        $keep = if ($view.Count) { $view[$State.Sel].Path } else { '' }
        $State.View = @(Get-WorktreeFilterMatches $State.Rows $State.Filter)
        $State.Sel = 0
        for ($i = 0; $i -lt $State.View.Count; $i++) { if ($State.View[$i].Path -eq $keep) { $State.Sel = $i } }
    }
}
function Get-WtChecklistPicked {
    # The ticked rows in table order, filter or not; emitted one by one, callers wrap in @().
    param([hashtable]$State)
    $State.Rows | Where-Object { $State.Ticked[$_.Path] }
}
function Get-WtChecklistHint {
    param([string]$Filter, [int]$Shown, [int]$Total)
    $key = 'Yellow'; $dim = 'DarkGray'
    $head = if ($Filter) {
        @(@{ T = '  filter '; F = $dim }, @{ T = " $Filter "; F = 'Black'; B = $key }, @{ T = "  $Shown/$Total match   "; F = 'Gray' })
    }
    else { @(@{ T = '  up/down'; F = $key }, @{ T = ' move   '; F = $dim }) }
    $head + @(
        @{ T = 'space'; F = $key }, @{ T = ' tick   '; F = $dim },
        @{ T = 'tab'; F = $key }, @{ T = ' all/none   '; F = $dim },
        @{ T = 'enter'; F = $key }, @{ T = ' remove selected   '; F = $dim },
        @{ T = 'esc'; F = $key }, @{ T = $(if ($Filter) { ' clears   ' } else { ' cancel   ' }); F = $dim },
        @{ T = 'type'; F = $key }, @{ T = ' to filter'; F = $dim }
    )
}
function Get-WtChecklistAction {
    # The Action column follows the box: what happens to the row if Enter is pressed now.
    param([object]$Row, [bool]$Ticked)
    if ($Row.Fixed) { return "keep ($($Row.Why))" }
    if ($Row.Remove) { if ($Ticked) { return $Row.Action } else { return 'keep' } }
    if ($Ticked) { "force remove ($($Row.Why))" } else { "keep ($($Row.Why))" }
}
function Get-WtChecklistFooter {
    # 'N of M ticked' over the rows that can be ticked, the space the measured ones free,
    # and how many are forced - those were not measured, a clean would have kept them.
    param([hashtable]$State, [string]$What)
    $picked = @(Get-WtChecklistPicked $State)
    $open = @($State.Rows | Where-Object { -not $_.Fixed }).Count
    $forced = @($picked | Where-Object { -not $_.Remove }).Count
    $bytes = [long]($picked | Measure-Object Bytes -Sum).Sum
    $size = Format-WtSize $bytes
    if ($forced) { $size += " + $forced forced (not measured)" }
    "  $($picked.Count) of $open selected, $size - $What"
}
function Show-CleanChecklist {
    # The clean table itself as a checklist, drawn like the picker: a block reserved
    # up-front and redrawn per key. Returns the ticked rows, or nothing on Esc.
    param([object[]]$Rows, [string]$What)
    $s = New-WtChecklistState $Rows
    $w = @{}
    foreach ($c in 'Name', 'Branch', 'State', 'Dirty', 'Size') {
        $w[$c] = [Math]::Max($c.Length, [int]($Rows | ForEach-Object { ([string]$_.$c).Length } | Measure-Object -Maximum).Maximum)
    }
    # Six for the cursor and the box, two between columns; Action takes what is left. When
    # that is too little to read, the branch gives way first, the name after.
    $fixedW = { 6 + $w.Name + $w.Branch + $w.State + $w.Dirty + $w.Size + 2 * 5 }
    $over = (& $fixedW) + 24 - (Get-WtConsoleWidth)
    foreach ($c in 'Branch', 'Name') {
        if ($over -le 0) { break }
        $take = [Math]::Max(0, [Math]::Min($over, $w[$c] - 8)); $w[$c] -= $take; $over -= $take
    }
    $actionW = [Math]::Max(6, (Get-WtConsoleWidth) - (& $fixedW))
    $cells = {
        param($r, [string]$Action)
        (Format-WtCell ([string]$r.Name) $w.Name) + '  ' + (Format-WtCell ([string]$r.Branch) $w.Branch) + '  ' +
        (Format-WtCell ([string]$r.State) $w.State) + '  ' + (Format-WtCell ([string]$r.Dirty) $w.Dirty) + '  ' +
        ([string]$r.Size).PadLeft($w.Size) + '  ' + (Format-WtCell $Action $actionW).TrimEnd()
    }
    # Key bar with a blank row on either side, column header and rule above the list, the
    # footer below it; the list component fits the rows in between to the window.
    $list = Open-WtList $Rows.Count 5 1
    $s.Page = $list.Rows
    $drawRow = {
        param($r, [bool]$Selected)
        $on = [bool]$s.Ticked[$r.Path]
        $box = if ($r.Fixed) { '    ' } elseif ($on) { '[x] ' } else { '[ ] ' }
        $text = & $cells $r (Get-WtChecklistAction $r $on)
        if ($Selected) { return @(@{ T = '> ' + $box; F = 'Black'; B = 'Cyan' }, @{ T = $text; F = 'Black'; B = 'Cyan' }) }
        # Ticked by force reads red: it takes work a plain clean would keep.
        $boxColor = if (-not $on) { 'DarkGray' } elseif ($r.Remove) { 'Green' } else { 'Red' }
        $rowColor = if (-not $on) { 'DarkGray' } elseif ($r.Remove) { 'White' } else { 'Red' }
        @(@{ T = '  ' + $box; F = $boxColor }, @{ T = $text; F = $rowColor })
    }
    try {
        while (-not $s.Result) {
            [Console]::SetCursorPosition(0, $list.Top)
            Write-WtLine @(@{ T = '' })
            Write-WtLine (Get-WtChecklistHint $s.Filter $s.View.Count $Rows.Count)
            Write-WtLine @(@{ T = '' })
            $header = [pscustomobject]@{ Name = 'NAME'; Branch = 'BRANCH'; State = 'STATE'; Dirty = 'DIRTY'; Size = 'SIZE' }
            $head = & $cells $header 'ACTION'
            Write-WtLine @(@{ T = '      ' + $head; F = 'DarkGray' })
            Write-WtLine @(@{ T = '      ' + ('-' * $head.Length); F = 'DarkGray' })
            Write-WtListBody $list $s.View $s.Sel $drawRow "nothing matches '$($s.Filter)'"
            Write-WtLine @(@{ T = (Get-WtChecklistFooter $s $What); F = 'Cyan' })
            $k = [Console]::ReadKey($true)
            Invoke-WtChecklistKey $s ([string]$k.Key) $k.KeyChar
        }
    }
    finally { Close-WtList $list }
    # Rows go out one by one: the caller wraps them in @(), and a wrapped empty array would
    # count as one row there.
    if ($s.Result -eq 'cancel') { return }
    Get-WtChecklistPicked $s
}
function Write-WtUntrackedWarning {
    # Ignored files (generated config, node_modules) are gone silently - they are
    # reproducible. Untracked-but-not-ignored ones are not, so name them first.
    param([object[]]$Rows)
    foreach ($d in ($Rows | Where-Object { $_.Dirty -eq 'untracked' })) {
        $files = Get-UntrackedFiles $d.Path
        $head = ($files | Select-Object -First 5 | ForEach-Object { "'$_'" }) -join ', '
        if ($files.Count -gt 5) { $head += ", ... (+$($files.Count - 5))" }
        Write-Host "  $($d.Name): deletes $($files.Count) untracked file(s): $head" -ForegroundColor Yellow
    }
}
function Confirm-WtForcedClean {
    # Rows ticked in the checklist that a plain clean would keep. Their branches carry work
    # the base does not have, and their trees may hold edits: name all of it, then one y/N.
    # No keeps them out and lets the rest go ahead.
    param([object[]]$Forced)
    Write-Host ''
    Write-Host "force-removing $($Forced.Count) worktree(s) that clean would keep:" -ForegroundColor Red
    foreach ($f in $Forced) {
        if ($f.Dirty -eq '?') { $f.Dirty = Get-WorktreeDirtyState $f.Path }
        $what = @($f.Why)
        if ($f.Dirty -eq 'modified' -and $f.Why -ne 'uncommitted changes') { $what += 'uncommitted changes' }
        if ($f.Dirty -eq 'untracked' -and $f.Why -notlike '*untracked*') { $what += "$((Get-UntrackedFiles $f.Path).Count) untracked file(s)" }
        Write-Host "  $($f.Name)  [$($f.Branch)]  $($what -join ', ')" -ForegroundColor Yellow
    }
    Write-Host '  commits not pushed and files not committed in these are lost for good' -ForegroundColor DarkGray
    $ok = (Read-Host 'remove these too? [y/N]').Trim().ToLower() -in 'y', 'yes'
    if (-not $ok) { Write-Host 'kept the forced ones' -ForegroundColor DarkGray }
    $ok
}
function Select-CleanTargets {
    # Without a console to draw the checklist on: a menu of the groups the table already
    # shows, or a typed list.
    param([object[]]$Doomed, [string]$What)
    $merged = @($Doomed | Where-Object { $_.State -in 'merged', 'squashed' })
    $fresh = @($Doomed | Where-Object { $_.State -eq 'no-commits' -or $_.Dirty -eq 'untracked' })
    $orphans = @($Doomed | Where-Object { $_.State -eq 'orphan' })
    Write-Host ''
    Write-Host "what should go? ($($Doomed.Count) candidates, $What)" -ForegroundColor Cyan
    Write-Host "  a  all $($Doomed.Count)"
    if ($merged) { Write-Host "  m  merged/squashed ($($merged.Count))" }
    if ($fresh) { Write-Host "  u  no-commits/untracked ($($fresh.Count))" }
    if ($orphans) { Write-Host "  o  orphan directories ($($orphans.Count))" }
    Write-Host '  s  pick by name or branch (Tab completes)'
    Write-Host '  q  cancel'
    $ans = (Read-Host 'choice').Trim().ToLower()
    switch ($ans) {
        { $_ -in 'a', 'y', 'all' } { return $Doomed }
        { $_ -in 'm', 'merged' } { return $merged }
        { $_ -in 'u', 'untracked' } { return $fresh }
        { $_ -in 'o', 'orphan', 'orphans' } { return $orphans }
        { $_ -in 's', 'select', 'pick' } {
            $cand = @($Doomed | ForEach-Object { $_.Name }) +
            @($Doomed | Where-Object { $_.Branch -ne '-' } | ForEach-Object { $_.Branch })
            $line = Read-WithCompletion 'names/branches (space or comma separated): ' (@($cand) | Sort-Object -Unique)
            return (Resolve-CleanSelection $Doomed $line)
        }
        default { return @() }
    }
}
function Clear-MergedWorktrees {
    param([string]$Base, [switch]$DryRun, [switch]$Yes, [switch]$IncludeGone,
        [switch]$KeepBranch, [switch]$NoFetch, [switch]$Force, [switch]$Orphans)
    $mainRoot = Get-MainWorktreeRoot
    if (-not $mainRoot) { Write-Host 'not in a git repo' -ForegroundColor Red; return }
    if (-not $NoFetch) {
        Write-Host 'fetching origin (--prune)...' -ForegroundColor DarkGray
        git fetch origin --prune --quiet 2>$null
    }
    $baseRef = Get-CleanBaseRef $Base
    if (-not $baseRef) { return }
    git worktree prune   # drop entries whose directory is already gone, before listing
    $cur = ConvertTo-Slash (git rev-parse --show-toplevel 2>$null)
    $mainP = ConvertTo-Slash $mainRoot
    $baseBranch = $baseRef -replace '^origin/', ''
    Write-Host "base: $baseRef" -ForegroundColor DarkGray

    # Every row says why it stays (Why, without the switch that would take it) and whether
    # the checklist may tick it anyway (Fixed: never - the main worktree, the one you are
    # in, and the one holding the base branch).
    $rows = @()
    $row = {
        param($w, $State, $Dirty, $Action, $Why, [bool]$Remove, [bool]$Fixed)
        [pscustomobject]@{ Name = $w.Name; Branch = $w.Branch; State = $State; Dirty = $Dirty; Action = $Action; Why = $Why; Path = $w.Path; Remove = $Remove; Fixed = $Fixed }
    }
    foreach ($w in Get-Worktrees) {
        $p = ConvertTo-Slash $w.Path
        $skip = $null
        if ($p -eq $mainP) { $skip = 'main worktree' }
        elseif ($p -eq $cur) { $skip = 'current worktree' }
        elseif ($w.Branch -eq $baseBranch) { $skip = 'base branch' }
        if ($skip) {
            $rows += & $row $w '-' '-' "keep ($skip)" $skip $false $true
            continue
        }
        if ($w.Branch -eq '(detached)') {
            $rows += & $row $w '-' '?' 'keep (detached)' 'detached' $false $false
            continue
        }
        $m = Get-BranchMergeState $w.Branch $baseRef
        $state = $m.State
        $take = ($state -in 'merged', 'squashed', 'no-commits') -or ($state -eq 'gone' -and $IncludeGone)
        if (-not $take) {
            if ($state -eq 'gone') { $why = 'gone upstream, content not in base'; $hint = ' - use -IncludeGone' }
            else { $why = 'not merged'; $hint = '' }
            $rows += & $row $w $state '?' "keep ($why$hint)" $why $false $false
            continue
        }
        $dirty = Get-WorktreeDirtyState $w.Path
        if ($w.Locked -and -not $Force) {
            $rows += & $row $w $state 'locked' 'keep (locked - use -Force)' 'locked' $false $false
            continue
        }
        if ($dirty -ne 'clean' -and -not $Force) {
            # Untracked here means not tracked AND not ignored - generated config and
            # node_modules never reach this branch. So it is unsaved work until proven
            # otherwise: a new file nobody has added yet reads exactly like a stray one.
            $why = if ($dirty -eq 'modified') { 'uncommitted changes' }
            else { "$((Get-UntrackedFiles $w.Path).Count) untracked file(s)" }
            $rows += & $row $w $state $dirty "keep ($why - use -Force)" $why $false $false
            continue
        }
        $rows += & $row $w $state $dirty 'remove' '' $true $false
    }

    if ($Orphans) {
        # Directories sitting in the worktree parent that git does not know about: leftovers
        # from a half-finished removal, or from a 'git worktree prune' after one. They hold
        # no branch and no git state, so nothing here can tell you whether they matter.
        $known = @{}
        Get-Worktrees | ForEach-Object { $known[(ConvertTo-Slash $_.Path).TrimEnd('/')] = $true }
        $rows | ForEach-Object { $known[(ConvertTo-Slash $_.Path).TrimEnd('/')] = $true }
        $parent = Get-WorktreeParent $mainRoot
        if (Test-Path -LiteralPath $parent) {
            foreach ($dir in (Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue)) {
                if ($known[(ConvertTo-Slash $dir.FullName).TrimEnd('/')]) { continue }
                $rows += [pscustomobject]@{ Name = $dir.Name; Branch = '-'; State = 'orphan'; Dirty = 'unregistered'; Action = 'remove (directory only)'; Why = ''; Path = $dir.FullName; Remove = $true; Fixed = $false }
            }
        }
    }

    # Sizes are taken now, before anything goes: the table shows what a clean would buy,
    # and the summary what it actually freed. Rows that stay are not walked.
    $doomed = @($rows | Where-Object { $_.Remove })
    if ($doomed) { Write-Host "measuring $($doomed.Count) worktree(s)..." -ForegroundColor DarkGray }
    foreach ($r in $rows) {
        $bytes = 0; $size = '-'
        if ($r.Remove) { $bytes = Get-WtDirSize $r.Path; $size = Format-WtSize $bytes }
        $r | Add-Member -NotePropertyName Bytes -NotePropertyValue $bytes
        $r | Add-Member -NotePropertyName Size -NotePropertyValue $size
    }

    $rows = @($rows | Sort-Object { -not $_.Remove }, Name)
    $what = if ($KeepBranch) { 'worktree(s)' } else { 'worktree(s) + local branch(es)' }
    # With a console the table IS the checklist: one block, a box in front of every row.
    # The rows clean would keep can be ticked too - that removes them by force.
    $checklist = -not $DryRun -and -not $Yes -and (Test-WtConsole) -and ($rows | Where-Object { -not $_.Fixed })
    if ($checklist) {
        $doomed = @(Show-CleanChecklist $rows $what)
        if (-not $doomed) { Write-Host 'nothing selected' -ForegroundColor Yellow; return }
        $forced = @($doomed | Where-Object { -not $_.Remove })
        if ($forced -and -not (Confirm-WtForcedClean $forced)) {
            $doomed = @($doomed | Where-Object { $_.Remove })
            if (-not $doomed) { Write-Host 'nothing removed' -ForegroundColor Yellow; return }
        }
        Write-WtUntrackedWarning @($doomed | Where-Object { $_.Remove })
        Write-Host "removing $($doomed.Count) $what" -ForegroundColor Cyan
    }
    else {
        Write-WtTable $rows 'Name', 'Branch', 'State', 'Dirty', 'Size', 'Action'
        if (-not $doomed) { Write-Host 'nothing to clean' -ForegroundColor Green; return }
        Write-WtUntrackedWarning $doomed
        if ($DryRun) {
            $total = ($doomed | Measure-Object Bytes -Sum).Sum
            Write-Host "dry run: would remove $($doomed.Count) $what, would free $(Format-WtSize $total)" -ForegroundColor Cyan
            return
        }
        if (-not $Yes) {
            $doomed = @(Select-CleanTargets $doomed $what)
            if (-not $doomed) { Write-Host 'nothing selected' -ForegroundColor Yellow; return }
            Write-Host "removing $($doomed.Count) $what" -ForegroundColor Cyan
        }
    }
    $removed = 0; $freed = [long]0
    foreach ($d in $doomed) {
        if (-not $d.Remove) {
            # Ticked by force: not measured up-front, so measure now for the closing line.
            $d.Bytes = Get-WtDirSize $d.Path; $d.Size = Format-WtSize $d.Bytes
        }
        if ($d.Dirty -eq 'locked' -or (Get-Worktrees | Where-Object { $_.Path -eq $d.Path -and $_.Locked })) {
            git worktree unlock $d.Path 2>$null | Out-Null
        }
        if (-not (Remove-WorktreePath $d.Path)) {
            Write-Host "  failed to delete '$($d.Name)' - files still open in it? $($d.Path)" -ForegroundColor Yellow
            Write-Host "    a running dev server, IDE or docker mount holds a file; close it and re-run." -ForegroundColor DarkGray
            Write-Host "    if git itself complains 'Filename too long' elsewhere: git config --global core.longpaths true" -ForegroundColor DarkGray
            continue
        }
        git worktree prune   # drops the admin entry now that the directory is gone
        $removed++; $freed += $d.Bytes
        $msg = "removed '$($d.Name)'"
        if (-not $KeepBranch -and $d.Branch -notin '-', '(detached)') {
            git branch -D $d.Branch 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $msg += " + branch '$($d.Branch)'" }
            else { $msg += " (branch '$($d.Branch)' kept - delete failed)" }
        }
        Write-Host "  $msg ($($d.Size))" -ForegroundColor Green
    }
    git worktree prune
    Write-Host "cleaned $removed of $($doomed.Count) $what, reclaimed $(Format-WtSize $freed)" -ForegroundColor Green
}
function Get-WtGitAlias {
    # What `git wt` runs. git hands a '!' alias to its sh with the arguments appended, and -File
    # passes them on to git-wt.ps1 one by one, switches intact. The path sits in single quotes:
    # sh then takes spaces, '&' or '$' in it literally, and nothing needs the double quotes that
    # Windows PowerShell 5.1 would mangle on the way into git.exe.
    param([string]$Root = $PSScriptRoot)
    $exe = if (Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }
    $file = (ConvertTo-Slash (Join-Path $Root 'git-wt.ps1')).Replace("'", "'\''")
    "!$exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File '$file'"
}
function Install-WtGitAlias {
    # Another tool's 'wt' alias is not ours to replace; an older one of ours (a moved
    # install, or powershell.exe before pwsh arrived) is.
    param([switch]$Force)
    $want = Get-WtGitAlias
    $have = (git config --global --get alias.wt) 2>$null
    if ($have -ceq $want) { Write-Host "git wt is already set up: $want" -ForegroundColor DarkGray; return }
    if ($have -and $have -notmatch 'git-wt\.ps1' -and -not $Force) {
        Write-Host "refusing: the git alias 'wt' is taken - it runs: $have" -ForegroundColor Yellow
        Write-Host '  replace it with: wt install git -Force' -ForegroundColor DarkGray
        return
    }
    git config --global alias.wt $want
    if ($LASTEXITCODE -ne 0) { Write-Host 'git config --global alias.wt failed' -ForegroundColor Red; return }
    Write-Host "set up 'git wt' (git config --global alias.wt) - start with: git wt help" -ForegroundColor Green
}
function Uninstall-WtGitAlias {
    $have = (git config --global --get alias.wt) 2>$null
    if (-not $have) { Write-Host 'no git alias wt to remove' -ForegroundColor DarkGray; return }
    if ($have -notmatch 'git-wt\.ps1') {
        Write-Host "left alone: the git alias 'wt' is not PSWorktree's - it runs: $have" -ForegroundColor Yellow
        return
    }
    git config --global --unset alias.wt
    if ($LASTEXITCODE -eq 0) { Write-Host "removed 'git wt' (git config --global alias.wt)" -ForegroundColor Green }
    else { Write-Host 'git config --global --unset alias.wt failed' -ForegroundColor Red }
}
# The profile line behind the `wt` command, and how to find it again - an older Scoop install
# wrote the same import with another comment.
$script:WtProfileLine = 'Import-Module PSWorktree -ErrorAction SilentlyContinue  # wt: git worktree helper (wt uninstall profile removes this)'
$script:WtProfilePattern = '(?im)^[ \t]*Import-Module[ \t]+PSWorktree\b[^\n]*(\n|\z)'
function Get-WtProfilePath { $PROFILE.CurrentUserAllHosts }
function Read-WtTextFile {
    # A startup file's text plus the encoding to write it back in. A BOM is kept (UTF-8, or the
    # UTF-16 that Windows PowerShell's '>' leaves); without one the file goes through Latin-1,
    # which maps every byte to itself, so UTF-8 and ANSI text alike come back untouched around
    # the ASCII line wt adds or drops.
    param([string]$Path)
    $enc = [System.Text.Encoding]::GetEncoding(28591)
    if (-not (Test-Path -LiteralPath $Path)) { return @{ Text = ''; Encoding = $enc } }
    $reader = New-Object System.IO.StreamReader -ArgumentList $Path, $enc, $true
    try { @{ Text = $reader.ReadToEnd(); Encoding = $reader.CurrentEncoding } }
    finally { $reader.Dispose() }
}
function Test-WtModuleOnPath {
    # The profile imports by name, which only works from a folder on PSModulePath. The user's
    # registry value counts: Scoop extends that one, for shells started after the install.
    $sep = [System.IO.Path]::PathSeparator
    $dirs = (@($env:PSModulePath, [Environment]::GetEnvironmentVariable('PSModulePath', 'User')) -join $sep) -split $sep
    foreach ($d in ($dirs | Where-Object { $_ })) {
        # A folder we may not read says nothing either way. On Linux Test-Path throws there
        # instead of answering (GitHub's runner lists root's module folder for its own user).
        try { if (Test-Path -LiteralPath (Join-Path $d 'PSWorktree')) { return $true } }
        catch { continue }
    }
    $false
}
function Install-WtProfile {
    $path = Get-WtProfilePath
    $p = Read-WtTextFile $path
    if ($p.Text -match $script:WtProfilePattern) { Write-Host "the wt command is already in your profile: $path" -ForegroundColor DarkGray; return }
    $nl = if ($script:OnWindows) { "`r`n" } else { "`n" }
    $text = $p.Text
    if ($text -and -not $text.EndsWith("`n")) { $text += $nl }
    [System.IO.Directory]::CreateDirectory((Split-Path $path -Parent)) | Out-Null
    [System.IO.File]::WriteAllText($path, $text + $script:WtProfileLine + $nl, $p.Encoding)
    Write-Host "added the wt command to your profile: $path" -ForegroundColor Green
    if (-not (Test-WtModuleOnPath)) {
        Write-Host 'warning: PSWorktree is not in a PSModulePath folder, so that line will not find it - see Install in the README' -ForegroundColor Yellow
    }
    if ($script:ViaGit) { Write-Host 'new shells have it; for this one: Import-Module PSWorktree' -ForegroundColor DarkGray }
}
function Uninstall-WtProfile {
    $path = Get-WtProfilePath
    $p = Read-WtTextFile $path
    $text = [regex]::Replace($p.Text, $script:WtProfilePattern, '')
    if ($text -ceq $p.Text) { Write-Host "no 'Import-Module PSWorktree' line in $path" -ForegroundColor DarkGray; return }
    [System.IO.File]::WriteAllText($path, $text, $p.Encoding)
    Write-Host "removed the wt command from your profile: $path" -ForegroundColor Green
    if (-not $script:ViaGit) { Write-Host 'this shell keeps wt until it closes (or: Remove-Module PSWorktree)' -ForegroundColor DarkGray }
}
# The ~/.bashrc line behind the bash `wt` function: it sources wt.sh from the module folder,
# found again by its comment - the folder may have moved since.
$script:WtBashMarker = '# wt: git worktree helper (wt uninstall bash removes this)'
$script:WtBashPattern = '(?m)^[^\n]*' + [regex]::Escape($script:WtBashMarker) + '[^\n]*(\n|\z)'
function Get-WtBashrcPath {
    # bash's ~ is HOME. git hands it over in Windows form; a POSIX one (/c/Users/me) would read
    # as a relative path here, so fall back to the profile folder, which is where Git Bash
    # puts HOME by default.
    $h = $env:HOME
    if (-not $h -or ($script:OnWindows -and $h.StartsWith('/'))) { $h = $HOME }
    Join-Path $h '.bashrc'
}
function Get-WtBashLine {
    # Single quotes, as in the git alias: spaces or '&' in the folder stay literal. Git Bash
    # reads C:/x paths as they are.
    param([string]$Root = $PSScriptRoot)
    $file = "'" + (ConvertTo-Slash (Join-Path $Root 'wt.sh')).Replace("'", "'\''") + "'"
    "[ -f $file ] && . $file  $script:WtBashMarker"
}
function Install-WtBash {
    $path = Get-WtBashrcPath
    $want = Get-WtBashLine
    $p = Read-WtTextFile $path
    $m = [regex]::Match($p.Text, $script:WtBashPattern)
    if ($m.Success -and $m.Value.TrimEnd("`r", "`n") -ceq $want) { Write-Host "the wt function is already in $path" -ForegroundColor DarkGray; return }
    # bash reads a CR as part of the command, so LF only - whatever the rest of the file uses.
    if ($m.Success) { $text = $p.Text.Remove($m.Index, $m.Length).Insert($m.Index, "$want`n") }   # an older install elsewhere
    else {
        $text = $p.Text
        if ($text -and -not $text.EndsWith("`n")) { $text += "`n" }
        $text += "$want`n"
    }
    [System.IO.Directory]::CreateDirectory((Split-Path $path -Parent)) | Out-Null
    [System.IO.File]::WriteAllText($path, $text, $p.Encoding)
    Write-Host "added the wt function to $path - new bash shells have it; for this one: source ~/.bashrc" -ForegroundColor Green
    # [string]: a git call with no output is not $null but an empty list, and an empty list is
    # never -notmatch anything.
    $alias = [string]((git config --global --get alias.wt) 2>$null)
    if ($alias -notmatch 'git-wt\.ps1') {
        Write-Host "warning: the function runs 'git wt', which is not set up here - run: wt install git" -ForegroundColor Yellow
    }
}
function Uninstall-WtBash {
    $path = Get-WtBashrcPath
    $p = Read-WtTextFile $path
    $text = [regex]::Replace($p.Text, $script:WtBashPattern, '')
    if ($text -ceq $p.Text) { Write-Host "no wt line in $path" -ForegroundColor DarkGray; return }
    [System.IO.File]::WriteAllText($path, $text, $p.Encoding)
    Write-Host "removed the wt function from $path - open bash shells keep it until they close (or: unset -f wt)" -ForegroundColor Green
}
$script:ProjectUrl = 'https://github.com/WizX20/PSWorktree'
function Get-WtCommandName {
    # What the user typed to get here, for the commands we suggest.
    if ($script:ViaGit) { 'git wt' } else { 'wt' }
}
function Get-WtHome {
    # The update-check state lives outside the module folder, which an update replaces.
    # PSWORKTREE_HOME moves it (the tests point it at $TestDrive).
    if ($env:PSWORKTREE_HOME) { return $env:PSWORKTREE_HOME }
    $base = [Environment]::GetFolderPath('LocalApplicationData')
    if (-not $base) { $base = Join-Path $HOME '.local/share' }
    Join-Path $base 'PSWorktree'
}
function Read-WtUpdateState {
    # update.json as a hashtable: notify ('on', 'off' or unset), lastCheck, latest, lastHint,
    # lastNotice. A damaged file is as good as none: the next write replaces it.
    $h = @{}
    $path = Join-Path (Get-WtHome) 'update.json'
    if (Test-Path -LiteralPath $path) {
        $o = try { [System.IO.File]::ReadAllText($path) | ConvertFrom-Json } catch { $null }
        if ($o) { foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value } }
    }
    $h
}
function Save-WtUpdateState {
    param([hashtable]$State)
    $dir = Get-WtHome
    [System.IO.Directory]::CreateDirectory($dir) | Out-Null
    $json = ConvertTo-Json -InputObject $State -Depth 3
    [System.IO.File]::WriteAllText((Join-Path $dir 'update.json'), $json, (New-Object System.Text.UTF8Encoding $false))
}
function Get-WtNow { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Get-WtVersion {
    # The module's own version. Loaded without its manifest the module has none, so the
    # manifest is the fallback.
    $v = $MyInvocation.MyCommand.Module.Version
    if (-not $v -or $v -eq [version]'0.0') { $v = [version](Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'PSWorktree.psd1')).ModuleVersion }
    $v
}
function Get-WtInstallMethod {
    # How this copy got here, from the module folder: Scoop (apps/psworktree, or the modules
    # junction pointing there), a checkout (src/PSWorktree of a git clone, junctioned by
    # `task link` or loaded by path), or anything else - a manual zip install.
    param([string]$Root = $PSScriptRoot)
    $dir = $Root
    $item = Get-Item -LiteralPath $Root -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType -and $item.Target) { $dir = [string](@($item.Target)[0]) }
    $r = [pscustomobject]@{ Method = 'manual'; Path = $dir; Clone = ''; Global = $false }
    if ((ConvertTo-Slash $dir) -match '/apps/psworktree(/|$)') {
        # `scoop install -g` lands in SCOOP_GLOBAL, by default ProgramData\scoop; updating that
        # takes --global and an elevated shell.
        $r.Method = 'scoop'
        $globalDir = if ($env:SCOOP_GLOBAL) { $env:SCOOP_GLOBAL } else { Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'scoop' }
        $r.Global = (ConvertTo-Slash $dir).StartsWith((ConvertTo-Slash $globalDir).TrimEnd('/') + '/', [System.StringComparison]::OrdinalIgnoreCase)
        return $r
    }
    $parent = Split-Path $dir -Parent
    if ($parent -and (Split-Path $parent -Leaf) -eq 'src') {
        $clone = Split-Path $parent -Parent
        # .git is a folder in a clone and a file in a worktree of one: either will do.
        if ($clone -and (Test-Path -LiteralPath (Join-Path $clone '.git'))) { $r.Method = 'checkout'; $r.Clone = $clone }
    }
    $r
}
# Scoop refreshes its copy of a bucket only on a bare `scoop update` (or once its last one is a few
# hours old): right after a release, `scoop update psworktree` alone still reads the old manifest
# and calls the old version the latest.
$script:WtScoopUpdate = 'scoop update; scoop update psworktree'
function Get-WtUpdateCommand {
    param([object]$How)
    switch ($How.Method) {
        'scoop' { if ($How.Global) { "$script:WtScoopUpdate --global (as administrator)" } else { $script:WtScoopUpdate } }
        'checkout' { "git -C '$($How.Clone)' pull" }
        default { "$(Get-WtCommandName) update" }
    }
}
function Get-WtLatestRelease {
    # The newest release's version, read from where github.com/<repo>/releases/latest redirects
    # (.../releases/tag/v1.2.0): one HEAD request, no API and so no rate limit, a short timeout.
    # $null when offline, blocked, or there is no release yet.
    param([int]$TimeoutMs = 2500)
    try {
        if ($PSVersionTable.PSEdition -ne 'Core') {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        }
        $req = [System.Net.HttpWebRequest]::Create("$script:ProjectUrl/releases/latest")
        $req.Method = 'HEAD'; $req.AllowAutoRedirect = $false; $req.Timeout = $TimeoutMs
        $req.UserAgent = "PSWorktree/$(Get-WtVersion)"
        $res = $req.GetResponse()
        try { $loc = [string]$res.Headers['Location'] } finally { $res.Close() }
        if ($loc -match '/tag/v?(\d+\.\d+\.\d+)$') { return [version]$Matches[1] }
    }
    catch { return $null }
    $null
}
function Invoke-WtScoopUpdate {
    # In a child process: Scoop runs in-process in PowerShell, and its uninstall step would
    # unload the very module that is calling it. -EncodedCommand keeps the ';' in one piece.
    $exe = if (Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($script:WtScoopUpdate))
    $p = Start-Process -FilePath $exe -ArgumentList "-NoLogo -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded" -NoNewWindow -Wait -PassThru
    $p.ExitCode
}
function Get-WtScoopInstalledVersion {
    # The version in apps/psworktree/current - after an update, what Scoop really installed.
    param([object]$How)
    $app = $How.Path -replace '(?i)([\\/]apps[\\/]psworktree)([\\/].*)?$', '$1'
    $psd1 = Join-Path (Join-Path $app 'current') 'PSWorktree.psd1'
    if (-not (Test-Path -LiteralPath $psd1)) { return $null }
    try { [version](Import-PowerShellDataFile -LiteralPath $psd1).ModuleVersion } catch { $null }
}
function Update-Wt {
    param([switch]$Yes)
    Write-Host 'asking GitHub for the latest release...' -ForegroundColor DarkGray
    $latest = Get-WtLatestRelease -TimeoutMs 5000
    $state = Read-WtUpdateState
    $state.lastCheck = Get-WtNow
    if ($latest) { $state.latest = $latest.ToString() }
    Save-WtUpdateState $state
    if (-not $latest) { Write-Host "could not reach GitHub, or there is no release yet - $script:ProjectUrl/releases" -ForegroundColor Yellow; return }
    $have = Get-WtVersion
    if ($latest -le $have) { Write-Host "wt $have is the latest release" -ForegroundColor Green; return }
    Write-Host "wt $latest is out (you have $have)" -ForegroundColor Cyan
    $how = Get-WtInstallMethod
    switch ($how.Method) {
        'scoop' {
            if (-not $script:OnWindows) {
                # WSL pointed at the Windows copy: Scoop lives on the other side.
                Write-Host "this is the Scoop install of Windows - update it from a Windows shell: $script:WtScoopUpdate" -ForegroundColor DarkGray
                return
            }
            if ($how.Global) {
                Write-Host "this is a global Scoop install - from an elevated shell: $script:WtScoopUpdate --global" -ForegroundColor DarkGray
                return
            }
            if (-not $Yes -and (Read-Host "run '$script:WtScoopUpdate' now? [y/N]").Trim().ToLowerInvariant() -notin 'y', 'yes') {
                Write-Host "later: $script:WtScoopUpdate" -ForegroundColor DarkGray
                return
            }
            $code = Invoke-WtScoopUpdate
            # Scoop's exit code says little ("latest version" is a success too): what is installed now?
            $now = Get-WtScoopInstalledVersion $how
            if ($now -and $now -ge $latest) {
                $tail = if ($script:ViaGit) { "'git wt' has it already" } else { 'new shells have it; for this one: Import-Module PSWorktree -Force' }
                Write-Host "updated to $now - $tail" -ForegroundColor Green
            }
            elseif ($code -ne 0) { Write-Host "'$script:WtScoopUpdate' failed (exit code $code)" -ForegroundColor Red }
            else { Write-Host "Scoop still has $now installed, not $latest - try again in a minute: $script:WtScoopUpdate" -ForegroundColor Yellow }
        }
        'checkout' {
            Write-Host "this copy is a git checkout - update it yourself: git -C '$($how.Clone)' pull" -ForegroundColor DarkGray
        }
        default {
            Write-Host "download PSWorktree-$latest.zip from $script:ProjectUrl/releases/latest" -ForegroundColor DarkGray
            Write-Host "and extract its PSWorktree folder over $($how.Path)" -ForegroundColor DarkGray
        }
    }
}
function Invoke-WtUpdate {
    param([string]$Sub, [string]$Value, [switch]$Yes)
    if (-not $Sub) { Update-Wt -Yes:$Yes; return }
    if ($Sub -eq 'notify' -and $Value -in 'on', 'off') {
        $state = Read-WtUpdateState
        $state.notify = $Value.ToLowerInvariant()
        Save-WtUpdateState $state
        if ($state.notify -eq 'on') { Write-Host 'wt now asks GitHub for a new release at most once a day, after a command' -ForegroundColor Green }
        else { Write-Host 'wt no longer looks for new releases on its own' -ForegroundColor Green }
        return
    }
    Write-Host "usage: $(Get-WtCommandName) update | $(Get-WtCommandName) update notify on|off" -ForegroundColor Yellow
}
function Save-WtLatestRelease {
    # What the background check runs: ask GitHub, record the answer for the next command.
    $latest = Get-WtLatestRelease -TimeoutMs 10000
    if (-not $latest) { return }
    $state = Read-WtUpdateState
    $state.latest = $latest.ToString()
    Save-WtUpdateState $state
}
function Get-WtUpdateCheckArguments {
    # The command line of the background check: this module, imported by path, records the latest
    # release. -EncodedCommand, so no path or quote in it needs escaping on the way through.
    $psd1 = (Join-Path $PSScriptRoot 'PSWorktree.psd1').Replace("'", "''")
    $command = "Import-Module '$psd1'; & (Get-Module PSWorktree) { Save-WtLatestRelease }"
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
    "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
}
function Start-WtUpdateCheck {
    # The daily check runs in a windowless child process of the same PowerShell: the request -
    # DNS included, which the timeout does not cover on 5.1 - never holds the prompt up, and it
    # outlives the process of 'git wt'. Process.Start rather than Start-Process: faster to start.
    $exe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $psi = New-Object System.Diagnostics.ProcessStartInfo -ArgumentList $exe, (Get-WtUpdateCheckArguments)
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    [System.Diagnostics.Process]::Start($psi).Dispose()
}
function Invoke-WtUpdateNotice {
    # After a command. Opted in: at most once a day, start a check in the background, and say so
    # when the last one found a newer release. Unset: never online, but a tip at most once a
    # week. Off: nothing at all.
    if ($env:CI -or $env:PSWORKTREE_NO_UPDATE_CHECK) { return }
    if (-not (Test-WtConsole)) { return }
    $state = Read-WtUpdateState
    if ($state.notify -eq 'off') { return }
    $now = Get-WtNow
    $name = Get-WtCommandName
    if ($state.notify -ne 'on') {
        if ($now - [long]$state.lastHint -lt 7 * 86400) { return }
        $state.lastHint = $now
        Save-WtUpdateState $state
        Write-Host "tip: wt can tell you when a new version is out - $name update notify on (asks GitHub at most once a day), or check now: $name update" -ForegroundColor DarkGray
        return
    }
    if ($now - [long]$state.lastCheck -ge 86400) {
        # Recorded before the child starts, so the next command does not start another.
        $state.lastCheck = $now
        Save-WtUpdateState $state
        try { Start-WtUpdateCheck }
        catch { $state.lastCheck = 0; Save-WtUpdateState $state }   # no child: try again next time
    }
    $v = $null
    $have = Get-WtVersion
    if (-not [version]::TryParse([string]$state.latest, [ref]$v) -or $v -le $have) { return }
    if ($now - [long]$state.lastNotice -lt 86400) { return }
    $state.lastNotice = $now
    Save-WtUpdateState $state
    Write-Host "wt $v is out (you have $have) - update: $(Get-WtUpdateCommand (Get-WtInstallMethod))   (or: $name update)" -ForegroundColor Cyan
}
function Show-WtVersion {
    $how = Get-WtInstallMethod
    Write-Host "wt $(Get-WtVersion)" -ForegroundColor Green
    Write-Host "  installed: $($how.Method) - $($how.Path)" -ForegroundColor DarkGray
    Write-Host "  PowerShell $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))" -ForegroundColor DarkGray
    $notify = (Read-WtUpdateState).notify
    if (-not $notify) { $notify = 'not set' }
    Write-Host "  update notify: $notify - $(Join-Path (Get-WtHome) 'update.json')" -ForegroundColor DarkGray
}
function Invoke-WtSetup {
    param([string]$Verb, [string]$What, [switch]$Force)
    switch ("$Verb $What") {
        'install git' { Install-WtGitAlias -Force:$Force }
        'install profile' { Install-WtProfile }
        'install bash' { Install-WtBash }
        'uninstall git' { Uninstall-WtGitAlias }
        'uninstall profile' { Uninstall-WtProfile }
        'uninstall bash' { Uninstall-WtBash }
        default { Write-Host "usage: wt $Verb git|profile|bash" -ForegroundColor Yellow }
    }
}
function Show-WtHelp {
    @"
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
  - 'install profile' writes `$PROFILE.CurrentUserAllHosts of the PowerShell running it -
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
  - module: $PSScriptRoot
  - project: https://github.com/WizX20/PSWorktree
"@ | Write-Host
}
function wt {
    param([Parameter(Position = 0)][string]$Command, [Parameter(Position = 1)][string]$Arg, [Parameter(Position = 2)][string]$Arg2, [switch]$Force, [switch]$DryRun, [switch]$Yes, [switch]$IncludeGone,
        [switch]$KeepBranch, [switch]$NoFetch, [switch]$Orphans, [Alias('h')][switch]$Help)
    if ($Help -or $Command -in '--help', 'help', '-h', '/?') { Show-WtHelp; return }
    switch ($Command) {
        '' { Select-Worktree }
        'list' { Show-Worktrees }
        'add' { Add-Worktree $Arg $Arg2 }
        { $_ -in 'checkout', 'co' } { Enter-BranchWorktree $Arg $Arg2 }
        { $_ -in 'rm', 'remove' } { Remove-Worktree $Arg -Force:$Force }
        { $_ -in 'rename', 'mv' } { Rename-Worktree $Arg $Arg2 }
        { $_ -in 'clean', 'prune' } { Clear-MergedWorktrees -Base $Arg -DryRun:$DryRun -Yes:$Yes -IncludeGone:$IncludeGone -KeepBranch:$KeepBranch -NoFetch:$NoFetch -Force:$Force -Orphans:$Orphans }
        { $_ -in 'install', 'uninstall' } { Invoke-WtSetup $Command $Arg -Force:$Force }
        'update' { Invoke-WtUpdate $Arg $Arg2 -Yes:$Yes; return }
        { $_ -in 'version', '--version' } { Show-WtVersion }
        default {
            $m = Resolve-Worktree $Command
            if ($m) { Set-WtLocation $m.Path } else { Write-Host "no worktree '$Command'" -ForegroundColor Yellow }
        }
    }
    Invoke-WtUpdateNotice
}
Register-ArgumentCompleter -CommandName wt -ParameterName Command -ScriptBlock {
    param($c, $p, $word)
    # Names one by one: outside a repo `(Get-Worktrees).Name` is $null, and a $null completion
    # throws - PowerShell then falls back to file names.
    @('list', 'add', 'checkout', 'rm', 'rename', 'clean', 'install', 'uninstall', 'update', 'version', '--help') + @(Get-Worktrees | ForEach-Object { $_.Name }) | Where-Object { Test-WtPrefix $_ $word } | ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
    }
}
Register-ArgumentCompleter -CommandName wt -ParameterName Arg -ScriptBlock {
    param($c, $p, $word, $ast, $bound)
    if ($bound['Command'] -in 'install', 'uninstall') { $names = 'git', 'profile', 'bash' }
    elseif ($bound['Command'] -eq 'update') { $names = @('notify') }
    elseif ($bound['Command'] -in 'add', 'checkout', 'co') {
        $taken = (Get-Worktrees).Branch
        $names = git for-each-ref --format='%(refname:short)' refs/heads refs/remotes 2>$null |
            Where-Object { $_ -ne 'origin/HEAD' } | ForEach-Object { $_ -replace '^origin/', '' } | Sort-Object -Unique
        if ($bound['Command'] -ne 'add') { $names = $names | Where-Object { $_ -notin $taken } }
    }
    else { $names = @(Get-Worktrees | ForEach-Object { $_.Name }) }
    $names | Where-Object { Test-WtPrefix $_ $word } | ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
    }
}
Export-ModuleMember -Function wt
