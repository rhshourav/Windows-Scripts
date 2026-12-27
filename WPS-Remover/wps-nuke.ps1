<#
================================================================================
  WPS NUKE - removes WPS Office (Kingsoft) from Windows 10/11, leftovers included
  Part of Windows Scripts Repository
================================================================================
  Author        : rhshourav
  Repository    : https://github.com/rhshourav/Windows-Scripts
  Version       : 1.1.0
  Compatibility : Windows 10 and Windows 11, Windows PowerShell 5.1+
  Execute via   : iex (irm 'https://raw.githubusercontent.com/rhshourav/Windows-Scripts/main/WPS-Remover/wps-nuke.ps1')
================================================================================
  Options: & ([scriptblock]::Create((irm '<url>'))) -DryRun | -Force | -NoAnimation
    -DryRun       List everything that would be removed. Removes nothing.
    -Force        Skip the confirmation prompt.
    -NoAnimation  Plain output.

  Safety: each registry key is exported to a .reg file before it is changed, WPS
  auto-backups are copied to the user's profile, document folders are not touched.

  Keep this file ASCII and saved without BOM, or 'irm | iex' can fail.
================================================================================
#>
param([switch]$DryRun, [switch]$Force, [switch]$NoAnimation)

function Invoke-WpsNuke {
    param([switch]$DryRun, [switch]$Force, [switch]$NoAnimation, [switch]$Relaunched)

    Set-StrictMode -Off
    $ErrorActionPreference = 'Stop'
    $ProgressPreference    = 'SilentlyContinue'
    $WarningPreference     = 'SilentlyContinue'

    # ============================================================ PREFLIGHT
    # Never use 'exit' here: under 'irm | iex' it would close the user's window.
    if ($env:OS -ne 'Windows_NT') { Write-Host 'This script only runs on Windows.' -ForegroundColor Red; return }
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
        Write-Host 'PowerShell is locked down by policy on this PC. Ask your IT admin.' -ForegroundColor Red; return
    }
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        Write-Host 'Open 64-bit PowerShell (not the x86 one) and run this again.' -ForegroundColor Red; return
    }
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'Admin rights needed. Approve the Windows prompt; a new window will open.' -ForegroundColor Yellow
        $call = 'Invoke-WpsNuke -Relaunched'
        if ($DryRun)      { $call += ' -DryRun' }
        if ($Force)       { $call += ' -Force' }
        if ($NoAnimation) { $call += ' -NoAnimation' }
        # There is no script file under irm|iex, so write one, and pin its hash so
        # nothing can swap it between now and the elevated run.
        $code  = "function Invoke-WpsNuke {`n" + ${function:Invoke-WpsNuke}.ToString() + "`n}`n$call"
        $bytes = [Text.Encoding]::UTF8.GetBytes($code)
        $file  = Join-Path $env:TEMP ('wps-nuke-' + [guid]::NewGuid().ToString('N') + '.ps1')
        [IO.File]::WriteAllBytes($file, $bytes)
        $hash   = [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash($bytes))
        $quoted = $file.Replace("'", "''")
        $loader = "`$b=[IO.File]::ReadAllBytes('$quoted'); Remove-Item -LiteralPath '$quoted'; " +
                  "if([Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash(`$b)) -ne '$hash'){throw 'Temp script changed. Aborting.'}; " +
                  "Invoke-Expression ([Text.Encoding]::UTF8.GetString(`$b))"
        $exe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
        try   { Start-Process -FilePath $exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$loader`"" }
        catch { Write-Host 'Elevation was cancelled. Nothing changed.' -ForegroundColor Red; Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue }
        return
    }

    # ============================================================ TERMINAL UI
    $draw    = $Host.Name -eq 'ConsoleHost' -and -not [Console]::IsOutputRedirected
    $animate = $draw -and -not $NoAnimation
    $modern  = $draw -and ($env:WT_SESSION -or $env:TERM_PROGRAM -eq 'vscode')
    $cjk     = (Get-Culture).TextInfo.OEMCodePage -in 932, 936, 949, 950

    $Width = 80
    if ($draw) { try { $Width = [Math]::Max(40, [Math]::Min(92, [Console]::WindowWidth - 1)) } catch { } }

    $Glyph = @{ Spin = '|/-\'.ToCharArray(); Ok = '+'; Bad = 'x'; Full = '#'; Empty = '.'
                H = '-'; V = '|'; TL = '+'; TR = '+'; BL = '+'; BR = '+' }
    if (-not $cjk) {
        $Glyph.Full = [string][char]0x2588; $Glyph.Empty = [string][char]0x2591
        $Glyph.H  = [string][char]0x2500; $Glyph.V  = [string][char]0x2502
        $Glyph.TL = [string][char]0x250C; $Glyph.TR = [string][char]0x2510
        $Glyph.BL = [string][char]0x2514; $Glyph.BR = [string][char]0x2518
    }
    if ($modern) {
        $Glyph.Spin = [char[]](0x280B,0x2819,0x2839,0x2838,0x283C,0x2834,0x2826,0x2827,0x2807,0x280F)
        $Glyph.Ok = [string][char]0x2714; $Glyph.Bad = [string][char]0x2718
    }
    $oldEncoding = $null
    if ($draw) { try { $oldEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { } }

    function Say([string]$Text = '', [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }
    function Wait-Frame([int]$Ms) { if ($animate) { Start-Sleep -Milliseconds $Ms } }
    function Format-Fit([string]$Text, [int]$Max) {
        if ($Max -lt 10 -or $Text.Length -le $Max) { return $Text }
        $head = [int](($Max - 3) / 3)
        $Text.Substring(0, $head) + '...' + $Text.Substring($Text.Length - ($Max - 3 - $head))
    }
    # The spinner draws from its own runspace, so it stays smooth while work blocks.
    function Start-Spinner([string]$Text) {
        if (-not $animate) { Say "      $Text" 'DarkGray'; return }
        $sync = [hashtable]::Synchronized(@{ Stop = $false; Text = $Text })
        $shell = [powershell]::Create()
        [void]$shell.AddScript({
            param($sync, $frames, $width)
            $i = 0
            while (-not $sync.Stop) {
                $text = [string]$sync.Text
                $limit = $width - 9
                if ($text -match '[\u2E80-\uFFFF]') { $limit = [int]($limit / 2) }   # CJK is double width
                if ($text.Length -gt $limit) { $text = $text.Substring(0, $limit) }
                [Console]::ForegroundColor = 'Yellow'
                [Console]::Write("`r      " + $frames[$i++ % $frames.Length] + ' ')
                [Console]::ForegroundColor = 'Gray'
                [Console]::Write($text.PadRight($width - 8))
                [Console]::ResetColor()
                [Threading.Thread]::Sleep(80)
            }
        }).AddArgument($sync).AddArgument($Glyph.Spin).AddArgument($Width)
        $ctx.Spinner = @{ Sync = $sync; Shell = $shell; Handle = $shell.BeginInvoke() }
    }
    function Set-Spinner([string]$Text) { if ($ctx.Spinner) { $ctx.Spinner.Sync.Text = $Text } }
    function Stop-Spinner {
        $s = $ctx.Spinner
        if (-not $s) { return }
        $ctx.Spinner = $null
        $s.Sync.Stop = $true
        try { [void]$s.Shell.EndInvoke($s.Handle) } finally { $s.Shell.Dispose() }
        [Console]::Write("`r" + (' ' * $Width) + "`r")
    }
    function Show-Banner {
        if ($animate) { try { Clear-Host } catch { } }
        $art = @'
__        ______  ____    _   _ _   _ _  _______
\ \      / /  _ \/ ___|  | \ | | | | | |/ / ____|
 \ \ /\ / /| |_) \___ \  |  \| | | | | ' /|  _|
  \ V  V / |  __/ ___) | | |\  | |_| | . \| |___
   \_/\_/  |_|   |____/  |_| \_|\___/|_|\_\_____|
'@ -split '\r?\n'
        Say ''
        $i = 0
        foreach ($line in $art) {
            $color = 'Red'; if ($i++ -lt 3) { $color = 'Yellow' }
            Say ((' ' * 2) + $line) $color
            Wait-Frame 60
        }
        Say ('  ' + ('/' * [Math]::Min(49, $Width - 2))) 'DarkYellow'
        Say '  Removes WPS Office. Leaves your document folders alone.' 'White'
        Say '  by rhshourav  |  github.com/rhshourav/Windows-Scripts  |  v1.1.0' 'DarkGray'
        if ($DryRun) { Say '  DRY RUN: looking only, removing nothing.' 'Cyan' }
    }
    function Show-Countdown {
        if (-not $animate) { return }
        Say ''
        $hint = ''; if ($Width -ge 60) { $hint = '  Ctrl+C aborts' }
        for ($i = 0; $i -le 24; $i++) {
            $left = [Math]::Max(1, 3 - [int][Math]::Floor($i / 8))
            Write-Host ("`r  Launch in $left  " + ($Glyph.Full * $i) + ($Glyph.Empty * (24 - $i)) + $hint) -ForegroundColor Red -NoNewline
            Start-Sleep -Milliseconds 120
        }
        Write-Host ''
    }
    function Show-Boom {
        if (-not $animate) { return }
        $frames = @(
@'





            \  |  /
          ---  *  ---
   ________/___|___\________
'@,
@'



             .-"""-.
            (  @@@  )
             '-._.-'
              _| |_
   __________(_____)________
'@,
@'
            .-~~~~~-.
        .-~~  @@@@@  ~~-.
       (    @@@@@@@@@    )
        '-.__ @@@@@ __.-'
             '|@@@|'
              |@@@|
           .-~     ~-.
   _______(___________)_____
'@)
        try {
            1..8 | ForEach-Object { Write-Host '' }
            $top = [Console]::CursorTop - 8
            if ($top -lt 0) { return }
            $steps = @(@(0,'White'), @(1,'Yellow'), @(2,'Red'), @(2,'Yellow'), @(2,'DarkYellow'))
            foreach ($step in $steps) {
                [Console]::SetCursorPosition(0, $top)
                $lines = $frames[$step[0]] -split '\r?\n'
                for ($i = 0; $i -lt 8; $i++) {
                    $color = $step[1]; if ($i -eq 7) { $color = 'DarkGray' }
                    Write-Host ([string]$lines[$i]).PadRight(36) -ForegroundColor $color
                }
                Start-Sleep -Milliseconds 220
            }
        } catch { }
    }
    function Show-Phase([string]$Title) {
        $ctx.Phase++
        $fill = [int][Math]::Floor(20 * $ctx.Phase / $ctx.Phases)
        Say ''
        Write-Host (('  {0}/{1}  {2}' -f $ctx.Phase, $ctx.Phases, $Title).PadRight([Math]::Max(0, $Width - 22)) + ' ') -ForegroundColor White -NoNewline
        Write-Host ($Glyph.Full * $fill) -ForegroundColor Yellow -NoNewline
        Write-Host ($Glyph.Empty * (20 - $fill)) -ForegroundColor DarkGray
    }
    function Invoke-Phase {
        param([string]$Title, [object[]]$Items, [scriptblock]$Action, [string]$Verb = 'removed')
        Show-Phase $Title
        if (-not $Items) { Say '      - nothing to do' 'DarkGray'; return }
        $tally = @{ done = 0; gone = 0; reboot = 0 }
        $errors = @()
        $timer = [Diagnostics.Stopwatch]::StartNew()
        if ($animate) { Start-Spinner $Title }
        try {
            $n = 0
            foreach ($t in $Items) {
                $n++
                Set-Spinner ('({0}/{1}) {2}' -f $n, $Items.Count, (Format-Fit $t.Label ($Width - 22)))
                try {
                    $result = @(& $Action $t)[-1]
                    if (-not $result) { $result = 'done' }
                    $tally[$result]++
                    if ($result -eq 'reboot') { [void]$ctx.Pending.Add($t.Label) }
                    Write-Log "[$result] $($t.Label)"
                } catch {
                    $errors += "$($t.Label): $($_.Exception.Message)"
                    Write-Log "[FAILED] $($t.Label): $($_.Exception.Message)"
                }
            }
        } finally { Stop-Spinner }
        $summary = '      {0} {1} {2}' -f $Glyph.Ok, $tally.done, $Verb
        if ($tally.reboot) { $summary += ", $($tally.reboot) queued for reboot" }
        if ($tally.gone)   { $summary += ", $($tally.gone) already gone" }
        Say ('{0}  ({1:n1}s)' -f $summary, $timer.Elapsed.TotalSeconds) 'Green'
        foreach ($e in @($errors | Select-Object -First 4)) { Say ('      {0} {1}' -f $Glyph.Bad, (Format-Fit $e ($Width - 8))) 'Red' }
        if ($errors.Count -gt 4) { Say "        ...and $($errors.Count - 4) more (see log)" 'DarkGray' }
        if ($Verb -eq 'removed') { $ctx.Removed += $tally.done; $ctx.Reboot += $tally.reboot; $ctx.Failed += $errors.Count }
    }
    function Show-Card([string]$Title, [string]$Color, [Collections.IDictionary]$Rows) {
        $inner = [Math]::Min(44, $Width - 4)
        Say ''
        Say ('  ' + $Glyph.TL + ($Glyph.H * $inner) + $Glyph.TR) $Color
        Say ('  ' + $Glyph.V + ('  ' + $Title).PadRight($inner) + $Glyph.V) $Color
        Say ('  ' + $Glyph.V + (' ' * $inner) + $Glyph.V) $Color
        foreach ($key in $Rows.Keys) {
            Say ('  ' + $Glyph.V + ('  {0,-22}{1,8}' -f $key, $Rows[$key]).PadRight($inner) + $Glyph.V) $Color
            Wait-Frame 70
        }
        Say ('  ' + $Glyph.BL + ($Glyph.H * $inner) + $Glyph.BR) $Color
    }
    function Write-Log([string]$Text) {
        if ($ctx.Log) { try { [IO.File]::AppendAllText($ctx.Log, ('{0:HH:mm:ss}  {1}{2}' -f (Get-Date), $Text, [Environment]::NewLine)) } catch { } }
    }

    # ============================================================ STATE AND RULES
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $ci = [StringComparer]::OrdinalIgnoreCase
    $ctx = @{
        Spinner = $null; Phase = 0; Phases = 9
        Removed = 0; Reboot = 0; Failed = 0
        Log = $null; RegBackup = $null; OfficeHijack = $false
        Users = @(); Scopes = @(); Mounted = @(); Rescued = @(); Notes = @()
        Roots    = [Collections.Generic.HashSet[string]]::new($ci)
        Clsids   = [Collections.Generic.HashSet[string]]::new($ci)
        ProgIds  = [Collections.Generic.HashSet[string]]::new($ci)
        Keep     = [Collections.Generic.HashSet[string]]::new($ci)
        Pending  = [Collections.Generic.HashSet[string]]::new($ci)
        BackedUp = [Collections.Generic.HashSet[string]]::new($ci)
        Ran      = [Collections.Generic.HashSet[string]]::new($ci)
    }
    # Match exact folder names, never a bare "wps" substring.
    $PathRx   = '\\(Kingsoft\\(WPS Office|WPSOffice|office6|wps|WPSCloud)|WPS Office|WPSOFF~\d)(?=\\|"|,|$)'
    $ProgIdRx = '^((KWPS|KWPP|KET|WPS)\.|(WPP|ET)\.(PPTX?|PPSX?|DPS|DPT|XLS[XMB]?|XLTX?|ETT?|CSV)\b|wps_auto_file$|wpsfile$)'
    $OwnNameRx = '^(kso|kwps|kwpp|ket\.|wps|kingsoft)'
    # Microsoft's own entries: WPS hijacks them, so repair the hijacked part only.
    $OfficeRx = '^(Word|Excel|PowerPoint|Outlook|Access|OneNote|Visio|Publisher|Office|Microsoft|MSEdge)\.'
    $ExeNames = 'wps.exe','et.exe','wpp.exe','wpspdf.exe','wpsoffice.exe','ksolaunch.exe','photolaunch.exe'
    $UniqueProc = 'wpscloudsvr.exe','wpscenter.exe','wpsoffice.exe','wpsupdate.exe','wpsnotify.exe','ksolaunch.exe','ksomisc.exe','wpspdf.exe'
    $SystemClasses = '*','Directory','Folder','Drive','AllFilesystemObjects','Applications','SystemFileAssociations','CLSID','Interface',
                     'TypeLib','AppID','WOW6432Node','Local Settings','MIME','PROTOCOLS','Unknown','exefile','lnkfile','txtfile','batfile',
                     'cmdfile','htmlfile','http','https','ftp','file','mailto'
    $OfficeDefaults = @{
        '.doc'='Word.Document.8'; '.docx'='Word.Document.12'; '.rtf'='Word.RTF.8'
        '.xls'='Excel.Sheet.8'; '.xlsx'='Excel.Sheet.12'; '.xlsm'='Excel.SheetMacroEnabled.12'; '.csv'='Excel.CSV'
        '.ppt'='PowerPoint.Show.8'; '.pptx'='PowerPoint.Show.12'
    }
    $Categories = [ordered]@{
        'Installed programs'  = @('Program')
        'Running processes'   = @('Process')
        'Services'            = @('Service')
        'Scheduled tasks'     = @('Task')
        'Registry entries'    = @('RegKey','RegValue','RegDefault')
        'Files and shortcuts' = @('File')
        'Firewall rules'      = @('Firewall')
        'Store apps'          = @('Appx','Provisioned')
    }
    $Hives = @{
        HKLM = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
        HKU  = [Microsoft.Win32.RegistryKey]::OpenBaseKey('Users', 'Registry64')
    }

    # ============================================================ HELPERS
    function Invoke-Native([string]$Exe, [string[]]$ArgList) {
        $ErrorActionPreference = 'SilentlyContinue'
        & $Exe @ArgList *> $null
        return $LASTEXITCODE
    }
    function Open-Reg([string]$Root, [string]$Path, [bool]$Write = $false) {
        try { return $Hives[$Root].OpenSubKey($Path, $Write) } catch { return $null }
    }
    function Get-Reg([string]$Root, [string]$Path, [string]$Name = '') {
        $k = Open-Reg $Root $Path
        if ($k) { try { return [string]$k.GetValue($Name) } finally { $k.Close() } }
    }
    function Get-RegKeys([string]$Root, [string]$Path) {
        $k = Open-Reg $Root $Path
        if ($k) { try { return $k.GetSubKeyNames() } finally { $k.Close() } }
    }
    function Get-RegNames([string]$Root, [string]$Path) {
        $k = Open-Reg $Root $Path
        if ($k) { try { return $k.GetValueNames() } finally { $k.Close() } }
    }
    function Test-Reg([string]$Root, [string]$Path) {
        $k = Open-Reg $Root $Path
        if ($k) { $k.Close(); return $true }
        return $false
    }
    function Test-WpsPath([string]$Value) {
        if (-not $Value) { return $false }
        if ($Value -match $PathRx) { return $true }
        foreach ($root in $ctx.Roots) { if ($Value.IndexOf("$root\", [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true } }
        return $false
    }
    # Last line of defence before anything is deleted from disk.
    function Test-SafePath([string]$Path) {
        if (-not $Path) { return $false }
        $p = $Path.TrimEnd('\')
        if ($p -notmatch '^[A-Za-z]:\\' -or $p -match '[*?<>|"]|\\\.{1,2}(\\|$)|\\WPS Cloud Files(\\|$)') { return $false }
        if (($p -split '\\').Count -lt 3 -and $p -notmatch '^[A-Za-z]:\\WPS Office$') { return $false }
        if ($env:SystemRoot -and "$p\".StartsWith("$env:SystemRoot\", [StringComparison]::OrdinalIgnoreCase)) { return $false }
        $protected = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData,
                       "$env:SystemDrive\Users", $env:PUBLIC, "$env:PUBLIC\Desktop")
        foreach ($u in $ctx.Users) {
            $protected += $u.Path
            foreach ($rel in 'AppData','AppData\Local','AppData\Roaming','AppData\LocalLow','AppData\Local\Temp','Documents','Desktop','Downloads','OneDrive') {
                $protected += "$($u.Path)\$rel"
            }
        }
        return ($protected -notcontains $p)
    }
    # Learn custom install folders (D:\Apps\WPS Office and so on).
    function Add-Root([string]$Value) {
        if (-not $Value) { return }
        $v = [Environment]::ExpandEnvironmentVariables($Value).Trim().TrimStart('"')
        if ($v -match '^([A-Za-z]:\\(?:[^\\"]+\\)*?WPS Office)(?=\\|"|$)' -or
            $v -match '^([A-Za-z]:\\(?:[^\\"]+\\)*?\d+(?:\.\d+){2,})(?=\\(?:office6|utility)\\)') {
            $root = $Matches[1]
            if (Test-SafePath $root) { [void]$ctx.Roots.Add($root) }
        }
    }

    # ============================================================ USER PROFILES
    # Walk every account: HKCU is wrong if a different admin approved elevation.
    function Mount-Hive([string]$Loaded, [string]$File, [string]$Alias) {
        if (Test-Reg HKU $Loaded) { return $Loaded }
        if ((Test-Path -LiteralPath $File) -and (Invoke-Native 'reg.exe' @('load', "HKU\$Alias", $File)) -eq 0) {
            $ctx.Mounted += $Alias
            return $Alias
        }
        return $null
    }
    function Initialize-Users {
        $list = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
        $ctx.Scopes = @(@{ Root = 'HKLM'; IsUser = $false; Classes = 'SOFTWARE\Classes'; Software = @('SOFTWARE', 'SOFTWARE\WOW6432Node') })
        foreach ($sid in Get-RegKeys HKLM $list) {
            if ($sid -notmatch '^S-1-(5-21|12-1)-[\d-]+$') { continue }
            $dir = Get-Reg HKLM "$list\$sid" 'ProfileImagePath'
            if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
            $dir = $dir.TrimEnd('\')
            $ctx.Users += [pscustomobject]@{ Sid = $sid; Path = $dir; Name = ($dir -split '\\')[-1] }
            $hive = Mount-Hive $sid "$dir\NTUSER.DAT" "WPSNUKE_$sid"
            if (-not $hive) { $ctx.Notes += "registry of $(($dir -split '\\')[-1])"; continue }
            $classes = Mount-Hive "$($sid)_Classes" "$dir\AppData\Local\Microsoft\Windows\UsrClass.dat" "WPSNUKE_$($sid)_Classes"
            if (-not $classes) { $classes = "$hive\Software\Classes" }
            $ctx.Scopes += @{ Root = 'HKU'; IsUser = $true; Classes = $classes; Software = @("$hive\Software", "$hive\Software\WOW6432Node") }
        }
    }
    function Dismount-Hives {
        if (-not $ctx.Mounted.Count) { return }
        [GC]::Collect(); [GC]::WaitForPendingFinalizers()
        foreach ($alias in $ctx.Mounted) {
            if ((Invoke-Native 'reg.exe' @('unload', "HKU\$alias")) -ne 0) { Say "  HKU\$alias stays loaded until you restart." 'Yellow' }
        }
        $ctx.Mounted = @()
    }

    # ============================================================ DISCOVERY
    function Add-Find($Found, [string]$Kind, [string]$Id, [string]$Label, [hashtable]$Data) {
        $key = "$Kind|$Id"
        if (-not $Found.Contains($key)) { $Data.Kind = $Kind; $Data.Label = $Label; $Found[$key] = [pscustomobject]$Data }
    }
    function Add-Key($Found, [string]$Root, [string]$Path) {
        Add-Find $Found 'RegKey' "$Root\$Path" "$Root\$Path" @{ Root = $Root; Path = $Path }
    }
    function Add-Value($Found, [string]$Root, [string]$Path, [string]$Name) {
        Add-Find $Found 'RegValue' "$Root\$Path|$Name" "$Root\$Path -> $Name" @{ Root = $Root; Path = $Path; Name = $Name }
    }
    function Find-Safely([string]$What, [scriptblock]$Block) {
        Set-Spinner "Scanning $What"
        try { & $Block } catch {
            if ($ctx.Notes -notcontains $What) { $ctx.Notes += $What }
            Write-Log "[scan] $What : $($_.Exception.Message)"
        }
    }
    function Find-Programs($found) {
        Set-Spinner 'Scanning installed programs'
        foreach ($s in $ctx.Scopes) {
            foreach ($soft in $s.Software) {
                $base = "$soft\Microsoft\Windows\CurrentVersion\Uninstall"
                foreach ($id in Get-RegKeys $s.Root $base) {
                    $path = "$base\$id"
                    $name = [string](Get-Reg $s.Root $path 'DisplayName')
                    $cmd  = [string](Get-Reg $s.Root $path 'UninstallString')
                    $pub  = [string](Get-Reg $s.Root $path 'Publisher')
                    if ($name -match '^(WPS (Office|PDF|365|Cloud)|Kingsoft Office)' -or $id -eq 'Kingsoft Office' -or
                        ($pub -match 'Kingsoft' -and $name -match 'WPS') -or (Test-WpsPath $cmd)) {
                        Add-Root (Get-Reg $s.Root $path 'InstallLocation')
                        Add-Root $cmd
                        if (-not $name) { $name = $id }
                        Add-Find $found 'Program' "$($s.Root)\$path" $name @{ Key = $id; Command = $cmd }
                        Add-Key $found $s.Root $path
                    }
                }
            }
        }
    }
    function Find-Runtime($found) {
        Find-Safely 'processes' {
            foreach ($p in Get-CimInstance Win32_Process) {
                if ($p.ProcessId -ne $PID -and ((Test-WpsPath $p.ExecutablePath) -or $UniqueProc -contains $p.Name)) {
                    Add-Root $p.ExecutablePath
                    Add-Find $found 'Process' $p.ProcessId "$($p.Name) (PID $($p.ProcessId))" @{ Id = $p.ProcessId; Name = $p.Name }
                }
            }
        }
        Find-Safely 'services' {
            foreach ($svc in Get-CimInstance Win32_Service) {
                if ((Test-WpsPath $svc.PathName) -or $svc.Name -match '^(wpscloudsvr|wpsupdatesvr)$') {
                    Add-Root $svc.PathName
                    Add-Find $found 'Service' $svc.Name "Service $($svc.Name)" @{ Name = $svc.Name }
                }
            }
        }
        Find-Safely 'scheduled tasks' {
            foreach ($task in Get-ScheduledTask) {
                if ($task.TaskPath -like '\Microsoft\*') { continue }
                $run = @($task.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' '
                if ($task.TaskName -match '^Wps(Update|Notify|External|Cloud|Office)' -or (Test-WpsPath $run)) {
                    $full = "$($task.TaskPath)$($task.TaskName)"
                    Add-Find $found 'Task' $full "Task $full" @{ Name = $task.TaskName; TaskPath = $task.TaskPath }
                }
            }
        }
    }
    # COM classes first, then ProgIDs: later scans rely on what these two learn.
    function Find-Classes($found) {
        foreach ($s in $ctx.Scopes) {
            Set-Spinner "Scanning COM registrations ($($s.Root))"
            foreach ($clsidRoot in "$($s.Classes)\CLSID", "$($s.Classes)\WOW6432Node\CLSID") {
                foreach ($guid in Get-RegKeys $s.Root $clsidRoot) {
                    foreach ($server in 'InprocServer32', 'LocalServer32') {
                        if (-not (Test-WpsPath (Get-Reg $s.Root "$clsidRoot\$guid\$server"))) { continue }
                        $progId = [string](Get-Reg $s.Root "$clsidRoot\$guid\ProgID")
                        if ($progId -match $OfficeRx -or $guid -like '*-C000-000000000046}') {
                            Add-Key $found $s.Root "$clsidRoot\$guid\$server"
                            $ctx.OfficeHijack = $true
                        } else {
                            Add-Key $found $s.Root "$clsidRoot\$guid"
                            [void]$ctx.Clsids.Add($guid)
                        }
                    }
                }
            }
            $lib = "$($s.Classes)\TypeLib"
            foreach ($g in Get-RegKeys $s.Root $lib) {
                foreach ($ver in Get-RegKeys $s.Root "$lib\$g") {
                    foreach ($lcid in Get-RegKeys $s.Root "$lib\$g\$ver") {
                        foreach ($arch in 'win32', 'win64') {
                            $k = "$lib\$g\$ver\$lcid\$arch"
                            if (Test-WpsPath (Get-Reg $s.Root $k)) { Add-Key $found $s.Root $k }
                        }
                    }
                }
            }
        }
        foreach ($s in $ctx.Scopes) {
            Set-Spinner "Scanning file types ($($s.Root))"
            foreach ($id in Get-RegKeys $s.Root $s.Classes) {
                if ($id.StartsWith('.') -or $SystemClasses -contains $id) { continue }
                $key = "$($s.Classes)\$id"
                $hits = @(foreach ($sub in 'shell\open\command', 'DefaultIcon') {
                    if (Test-WpsPath (Get-Reg $s.Root "$key\$sub")) { "$key\$sub" } })
                # Delete a whole entry only when its name says it is WPS's own.
                $owned = $id -match $ProgIdRx -or ($id -match $OwnNameRx -and
                         ($hits -or $ctx.Clsids.Contains([string](Get-Reg $s.Root "$key\CLSID"))))
                if ($owned) {
                    Add-Key $found $s.Root $key
                    [void]$ctx.ProgIds.Add($id)
                } else {
                    # Someone else's entry that WPS pointed at itself: remove only that part.
                    foreach ($h in $hits) {
                        Add-Key $found $s.Root $h
                        if ($id -match $OfficeRx) { $ctx.OfficeHijack = $true }
                    }
                }
            }
            foreach ($app in Get-RegKeys $s.Root "$($s.Classes)\Applications") {
                $key = "$($s.Classes)\Applications\$app"
                if (Test-WpsPath (Get-Reg $s.Root "$key\shell\open\command")) { Add-Key $found $s.Root $key }
            }
        }
    }
    function Find-Verbs($found, [string]$Root, [string]$Base) {
        foreach ($verb in Get-RegKeys $Root $Base) {
            if ((Test-WpsPath (Get-Reg $Root "$Base\$verb\command")) -or
                $ctx.Clsids.Contains([string](Get-Reg $Root "$Base\$verb\command" 'DelegateExecute')) -or
                $ctx.Clsids.Contains([string](Get-Reg $Root "$Base\$verb" 'ExplorerCommandHandler'))) {
                Add-Key $found $Root "$Base\$verb"
            }
        }
    }
    function Test-OfficeApp([string]$ProgId) {
        $cmd = Get-Reg HKLM "SOFTWARE\Classes\$ProgId\shell\Open\command"
        return [bool]($cmd -and -not (Test-WpsPath $cmd))
    }
    function Find-Shell($found) {
        foreach ($s in $ctx.Scopes) {
            Set-Spinner "Scanning menus and associations ($($s.Root))"
            $c = $s.Classes
            foreach ($target in '*', 'Directory', 'Directory\Background', 'Folder', 'Drive', 'AllFilesystemObjects', 'lnkfile') {
                Find-Verbs $found $s.Root "$c\$target\shell"
                foreach ($type in 'ContextMenuHandlers', 'PropertySheetHandlers', 'DragDropHandlers', 'CopyHookHandlers') {
                    $base = "$c\$target\shellex\$type"
                    foreach ($h in Get-RegKeys $s.Root $base) {
                        if ($ctx.Clsids.Contains($h) -or $ctx.Clsids.Contains([string](Get-Reg $s.Root "$base\$h"))) { Add-Key $found $s.Root "$base\$h" }
                    }
                }
            }
            foreach ($a in Get-RegKeys $s.Root "$c\SystemFileAssociations") { Find-Verbs $found $s.Root "$c\SystemFileAssociations\$a\shell" }

            foreach ($ext in Get-RegKeys $s.Root $c) {
                if (-not $ext.StartsWith('.')) { continue }
                $key = "$c\$ext"
                if ($ctx.ProgIds.Contains([string](Get-Reg $s.Root $key))) {
                    $restore = $null
                    $office = $OfficeDefaults[$ext]
                    if (-not $s.IsUser -and $office -and (Test-OfficeApp $office)) { $restore = $office }
                    $what = 'clear'; if ($restore) { $what = "give back to $restore" }
                    Add-Find $found 'RegDefault' "$($s.Root)\$key" "$($s.Root)\$key default: $what" @{ Root = $s.Root; Path = $key; Value = $restore }
                }
                foreach ($h in Get-RegKeys $s.Root "$key\shellex") {
                    if ($ctx.Clsids.Contains([string](Get-Reg $s.Root "$key\shellex\$h"))) { Add-Key $found $s.Root "$key\shellex\$h" }
                }
                foreach ($v in Get-RegNames $s.Root "$key\OpenWithProgids") {
                    if ($ctx.ProgIds.Contains($v) -or $v -match $ProgIdRx) { Add-Value $found $s.Root "$key\OpenWithProgids" $v }
                }
                foreach ($sub in Get-RegKeys $s.Root $key) {
                    if ($ctx.ProgIds.Contains($sub)) { Add-Key $found $s.Root "$key\$sub" }
                    elseif ($sub -eq 'ShellNew') {
                        foreach ($v in Get-RegNames $s.Root "$key\$sub") {
                            if (Test-WpsPath (Get-Reg $s.Root "$key\$sub" $v)) { Add-Key $found $s.Root "$key\$sub"; break }
                        }
                    }
                }
            }

            if ($s.IsUser) {
                $fx = "$($s.Software[0])\Microsoft\Windows\CurrentVersion\Explorer\FileExts"
                foreach ($ext in Get-RegKeys $s.Root $fx) {
                    $choice = [string](Get-Reg $s.Root "$fx\$ext\UserChoice" 'ProgId')
                    if ($ctx.ProgIds.Contains($choice) -or $choice -match $ProgIdRx -or $ExeNames -contains ($choice -replace '^Applications\\')) {
                        Add-Key $found $s.Root "$fx\$ext\UserChoice"
                    }
                    foreach ($v in Get-RegNames $s.Root "$fx\$ext\OpenWithProgids") {
                        if ($ctx.ProgIds.Contains($v) -or $v -match $ProgIdRx) { Add-Value $found $s.Root "$fx\$ext\OpenWithProgids" $v }
                    }
                    foreach ($v in Get-RegNames $s.Root "$fx\$ext\OpenWithList") {
                        if ($ExeNames -contains (Get-Reg $s.Root "$fx\$ext\OpenWithList" $v)) { Add-Value $found $s.Root "$fx\$ext\OpenWithList" $v }
                    }
                }
            }

            foreach ($soft in $s.Software) {
                foreach ($k in 'Kingsoft\Office', 'Kingsoft\WPS', 'Kingsoft\WPS Office', 'Kingsoft\WPSCloud') {
                    if (Test-Reg $s.Root "$soft\$k") { Add-Key $found $s.Root "$soft\$k" }
                }
                $cv = "$soft\Microsoft\Windows\CurrentVersion"
                foreach ($run in 'Run', 'RunOnce') {
                    foreach ($v in Get-RegNames $s.Root "$cv\$run") {
                        if (-not (Test-WpsPath (Get-Reg $s.Root "$cv\$run" $v))) { continue }
                        Add-Value $found $s.Root "$cv\$run" $v
                        foreach ($approved in 'Run', 'Run32') {
                            $sa = "$cv\Explorer\StartupApproved\$approved"
                            if (@(Get-RegNames $s.Root $sa) -contains $v) { Add-Value $found $s.Root $sa $v }
                        }
                    }
                }
                foreach ($app in Get-RegKeys $s.Root "$cv\App Paths") {
                    if (Test-WpsPath (Get-Reg $s.Root "$cv\App Paths\$app")) { Add-Key $found $s.Root "$cv\App Paths\$app" }
                }
                foreach ($v in Get-RegNames $s.Root "$soft\RegisteredApplications") {
                    if ($v -match '^(WPS|Kingsoft|KSO)' -or (Get-Reg $s.Root "$soft\RegisteredApplications" $v) -match '\\Kingsoft\\') {
                        Add-Value $found $s.Root "$soft\RegisteredApplications" $v
                    }
                }
                # The "WPS Cloud" icon in This PC / navigation pane.
                foreach ($ns in 'Desktop', 'MyComputer') {
                    $base = "$cv\Explorer\$ns\NameSpace"
                    foreach ($g in Get-RegKeys $s.Root $base) {
                        if ($ctx.Clsids.Contains($g) -or (Get-Reg $s.Root "$base\$g") -match '^(WPS|Kingsoft)') { Add-Key $found $s.Root "$base\$g" }
                    }
                }
                $overlays = "$cv\Explorer\ShellIconOverlayIdentifiers"
                foreach ($o in Get-RegKeys $s.Root $overlays) {
                    if ($ctx.Clsids.Contains([string](Get-Reg $s.Root "$overlays\$o"))) { Add-Key $found $s.Root "$overlays\$o" }
                }
                foreach ($list in "$cv\Shell Extensions\Approved", "$cv\PreviewHandlers") {
                    foreach ($v in Get-RegNames $s.Root $list) { if ($ctx.Clsids.Contains($v)) { Add-Value $found $s.Root $list $v } }
                }
                foreach ($n in Get-RegKeys $s.Root "$cv\Explorer\SyncRootManager") {
                    if ($n -match '^(WPS|Kingsoft|KSO)') { Add-Key $found $s.Root "$cv\Explorer\SyncRootManager\$n" }
                }
            }
        }
    }
    function Find-Files($found) {
        Set-Spinner 'Scanning folders'
        $paths = @(
            "$env:ProgramFiles\Kingsoft\WPS Office", "${env:ProgramFiles(x86)}\Kingsoft\WPS Office",
            "$env:ProgramFiles\WPS Office", "${env:ProgramFiles(x86)}\WPS Office",
            "$env:ProgramData\Kingsoft\office6", "$env:ProgramData\Kingsoft\WPS Office", "$env:ProgramData\Kingsoft\wps",
            "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\WPS Office")
        foreach ($u in $ctx.Users) {
            foreach ($rel in 'AppData\Local\Kingsoft\WPS Office', 'AppData\Local\Kingsoft\WPSOffice', 'AppData\Local\Kingsoft\office6',
                             'AppData\Local\Kingsoft\wps', 'AppData\Roaming\kingsoft\office6', 'AppData\Roaming\kingsoft\wps',
                             'AppData\Roaming\kingsoft\WPS Office', 'AppData\Local\Temp\wps',
                             'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\WPS Office') {
                $paths += "$($u.Path)\$rel"
            }
        }
        foreach ($p in @($paths) + @($ctx.Roots)) {
            try {
                if ((Test-SafePath $p) -and -not $ctx.Keep.Contains($p) -and (Test-Path -LiteralPath $p)) {
                    Add-Find $found 'File' $p $p @{ Path = $p }
                }
            } catch { Write-Log "[scan] cannot read $p : $($_.Exception.Message)" }
        }
        Find-Safely 'shortcuts' {
            $wsh = New-Object -ComObject WScript.Shell
            $dirs = @("$env:PUBLIC\Desktop", "$env:ProgramData\Microsoft\Windows\Start Menu")
            foreach ($u in $ctx.Users) {
                $dirs += "$($u.Path)\Desktop", "$($u.Path)\AppData\Roaming\Microsoft\Windows\Start Menu",
                         "$($u.Path)\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch"
                foreach ($od in Get-ChildItem -LiteralPath $u.Path -Directory -Filter 'OneDrive*' -ErrorAction SilentlyContinue) {
                    $dirs += "$($od.FullName)\Desktop"
                }
            }
            foreach ($dir in $dirs) {
                if (-not (Test-Path -LiteralPath $dir)) { continue }
                foreach ($lnk in Get-ChildItem -LiteralPath $dir -Filter *.lnk -Recurse -Force -File -ErrorAction SilentlyContinue) {
                    try { $to = $wsh.CreateShortcut($lnk.FullName).TargetPath } catch { continue }
                    if ($to -match '\.exe$' -and (Test-WpsPath $to)) {
                        $full = $lnk.FullName
                        Add-Find $found 'File' $full $full @{ Path = $full }
                    }
                }
            }
        }
    }
    function Find-System($found) {
        Find-Safely 'firewall rules' {
            foreach ($filter in Get-NetFirewallApplicationFilter) {
                if (-not (Test-WpsPath $filter.Program)) { continue }
                foreach ($rule in @($filter | Get-NetFirewallRule)) {
                    Add-Find $found 'Firewall' $rule.Name "Firewall rule $($rule.DisplayName)" @{ Name = $rule.Name }
                }
            }
        }
        Find-Safely 'Store apps' {
            if ($PSVersionTable.PSEdition -eq 'Core') { Import-Module Appx -UseWindowsPowerShell }
            foreach ($a in Get-AppxPackage -AllUsers) {
                if ($a.Name -match 'Kingsoft|WPSOffice' -or $a.Publisher -match 'Kingsoft') {
                    Add-Find $found 'Appx' $a.PackageFullName $a.PackageFullName @{ Name = $a.PackageFullName }
                }
            }
        }
        Find-Safely 'preinstalled apps' {
            foreach ($a in Get-AppxProvisionedPackage -Online) {
                if ($a.DisplayName -match 'Kingsoft|WPSOffice') {
                    Add-Find $found 'Provisioned' $a.PackageName $a.PackageName @{ Name = $a.PackageName }
                }
            }
        }
    }
    function Get-Inventory {
        $found = [ordered]@{}
        # Swallow stray cmdlet output so only real targets reach the removal list.
        $null = & {
            Find-Programs $found
            Find-Runtime  $found
            Find-Classes  $found
            Find-Shell    $found
            Find-Files    $found
            Find-System   $found
        }
        $found.Values
    }

    # ============================================================ REMOVAL
    function Backup-Registry([string]$Key) {
        if ($ctx.BackedUp.Contains($Key)) { return $true }
        $part = "$($ctx.RegBackup).part"
        if ((Invoke-Native 'reg.exe' @('export', $Key, $part, '/y', '/reg:64')) -ne 0) { return $false }
        $text = [IO.File]::ReadAllText($part)
        [IO.File]::AppendAllText($ctx.RegBackup, $text.Substring($text.IndexOf("`n") + 1), [Text.Encoding]::Unicode)
        [IO.File]::Delete($part)
        [void]$ctx.BackedUp.Add($Key)
        return $true
    }
    function Remove-Registry($t) {
        if (-not (Test-Reg $t.Root $t.Path)) { return 'gone' }
        if (-not (Backup-Registry "$($t.Root)\$($t.Path)")) { throw 'backup failed, so it was left in place' }
        if ($t.Kind -eq 'RegKey') {
            $cut = $t.Path.LastIndexOf('\')
            $leaf = $t.Path.Substring($cut + 1)
            $parent = $Hives[$t.Root].OpenSubKey($t.Path.Substring(0, $cut), $true)
            try {
                if ($leaf -eq 'UserChoice') { $parent.DeleteSubKey($leaf, $false) } else { $parent.DeleteSubKeyTree($leaf, $false) }
            } finally { $parent.Close() }
        } else {
            $key = $Hives[$t.Root].OpenSubKey($t.Path, $true)
            try {
                if ($t.Kind -eq 'RegValue') { $key.DeleteValue($t.Name, $false) }
                elseif ($t.Value)           { $key.SetValue('', $t.Value) }
                else                        { $key.DeleteValue('', $false) }
            } finally { $key.Close() }
        }
        return 'done'
    }
    # Own recursion: never follows junctions, never goes through cmd.exe quoting.
    function Remove-Tree([string]$Path) {
        try {
            if ([IO.File]::Exists($Path)) { [IO.File]::SetAttributes($Path, 'Normal'); [IO.File]::Delete($Path); return }
            $dir = [IO.DirectoryInfo]::new($Path)
            if (-not ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                foreach ($child in $dir.GetFileSystemInfos()) { Remove-Tree $child.FullName }
            }
            $dir.Delete()
        } catch { }   # locked items are handled by the caller
    }
    function Remove-Hard([string]$Path) {
        if (-not (Test-Path -LiteralPath $Path)) { return 'gone' }
        if (-not (Test-SafePath $Path)) { throw 'refused: protected location' }
        Remove-Tree $Path
        if (-not (Test-Path -LiteralPath $Path)) { return 'done' }
        $item = Get-Item -LiteralPath $Path -Force
        if (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            [void](Invoke-Native 'icacls.exe' @($Path, '/grant', '*S-1-5-32-544:(F)', '/T', '/C', '/L', '/Q'))
        }
        Remove-Tree $Path
        if (-not (Test-Path -LiteralPath $Path)) { return 'done' }
        if (-not ('WpsNuke.Native' -as [type])) { throw 'file is in use' }
        # Still locked: ask Windows to delete it during the next boot, children first.
        $left = @(Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue |
                  ForEach-Object { $_.FullName } | Sort-Object { $_.Length } -Descending)
        foreach ($f in @($left) + $Path) {
            if (-not [WpsNuke.Native]::MoveFileEx($f, [NullString]::Value, 4)) { throw 'file is in use and could not be queued for reboot' }
        }
        return 'reboot'
    }
    function Remove-Target($t) {
        switch ($t.Kind) {
            'Process' {
                $live = Get-Process -Id $t.Id -ErrorAction SilentlyContinue
                # Guard against Windows having reused the PID for something else.
                if (-not $live -or $live.ProcessName -ne ($t.Name -replace '\.exe$')) { return 'gone' }
                Stop-Process -Id $t.Id -Force
                return 'done'
            }
            'Service' {
                try { Stop-Service -Name $t.Name -Force } catch { }
                $code = Invoke-Native 'sc.exe' @('delete', $t.Name)
                if ($code -eq 0)    { return 'done' }
                if ($code -eq 1060) { return 'gone' }
                if ($code -eq 1072) { return 'reboot' }
                throw "sc.exe failed with code $code"
            }
            'Task'        { Unregister-ScheduledTask -TaskName $t.Name -TaskPath $t.TaskPath -Confirm:$false; return 'done' }
            'File'        { return Remove-Hard $t.Path }
            'Firewall'    { Remove-NetFirewallRule -Name $t.Name; return 'done' }
            'Appx'        { [void](Remove-AppxPackage -Package $t.Name -AllUsers); return 'done' }
            'Provisioned' { [void](Remove-AppxProvisionedPackage -Online -PackageName $t.Name); return 'done' }
            default       { return Remove-Registry $t }
        }
    }
    function Invoke-Uninstaller($t) {
        $cmd = [Environment]::ExpandEnvironmentVariables([string]$t.Command)
        if ($cmd -match 'msiexec' -and $t.Key -match '^\{[0-9A-F-]{36}\}$') {
            $file = "$env:SystemRoot\System32\msiexec.exe"
            $argLine = "/x $($t.Key) /qn /norestart"
        } else {
            $file = $null
            if ($cmd -match '^\s*"([^"]+\.exe)"') { $file = $Matches[1] } elseif ($cmd -match '^\s*(.+?\.exe)\b') { $file = $Matches[1] }
            if (-not $file -or -not (Test-Path -LiteralPath $file)) { return 'gone' }
            # We run elevated: only start a signed binary from inside the WPS folder.
            if (-not (Test-WpsPath $file)) { throw 'uninstaller is outside the WPS folder, not running it' }
            if ((Get-AuthenticodeSignature -LiteralPath $file).Status -ne 'Valid') { throw 'uninstaller signature not valid, cleaning up manually instead' }
            $argLine = '/S'
        }
        if (-not $ctx.Ran.Add("$file $argLine")) { return 'gone' }
        $proc = Start-Process -FilePath $file -ArgumentList $argLine -PassThru
        $timer = [Diagnostics.Stopwatch]::StartNew()
        if (-not $animate) { Say '      Uninstaller started. Finish any WPS window that appears.' 'DarkGray' }
        # Drop typed-ahead keys so an old keypress cannot skip the uninstaller.
        if ($draw) { try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { } }
        while ($timer.Elapsed.TotalSeconds -lt 240) {
            $busy = -not $proc.HasExited
            if (-not $busy) { $busy = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($proc.Id)").Count -gt 0 }
            if (-not $busy) { return 'done' }
            Set-Spinner "Uninstaller running $([int]$timer.Elapsed.TotalSeconds)s. Finish any WPS window, or press S to skip"
            if ($draw) {
                try { if ([Console]::KeyAvailable -and [Console]::ReadKey($true).Key -eq 'S') { break } } catch { }
            }
            Start-Sleep -Milliseconds 400
        }
        if (-not $proc.HasExited) { try { $proc.Kill() } catch { } }
        throw 'uninstaller skipped or timed out, cleaning up manually instead'
    }
    function Restart-Explorer {
        $session = (Get-Process -Id $PID).SessionId
        Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session } |
            Stop-Process -Force -ErrorAction SilentlyContinue
        $back = $false
        for ($i = 0; $i -lt 20 -and -not $back; $i++) {
            Start-Sleep -Milliseconds 300
            $back = [bool](Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session })
        }
        if (-not $back) { Start-Process explorer.exe }
        if ('WpsNuke.Native' -as [type]) { [WpsNuke.Native]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero) }
    }
    function Remove-EmptyLeftovers {
        foreach ($s in $ctx.Scopes) {
            foreach ($soft in $s.Software) {
                $k = Open-Reg $s.Root "$soft\Kingsoft"
                if (-not $k) { continue }
                $empty = -not $k.SubKeyCount -and -not $k.ValueCount
                $k.Close()
                if ($empty) { try { $p = Open-Reg $s.Root $soft $true; $p.DeleteSubKey('Kingsoft', $false); $p.Close() } catch { } }
            }
        }
        # "Kingsoft" may hold other products, so it only goes when it is empty.
        $dirs = @("$env:ProgramFiles\Kingsoft", "${env:ProgramFiles(x86)}\Kingsoft", "$env:ProgramData\Kingsoft")
        foreach ($u in $ctx.Users) { $dirs += "$($u.Path)\AppData\Local\Kingsoft", "$($u.Path)\AppData\Roaming\kingsoft" }
        foreach ($d in $dirs) {
            if ((Test-Path -LiteralPath $d) -and -not @(Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue).Count) {
                try { [IO.Directory]::Delete($d) } catch { }
            }
        }
    }

    # ============================================================ REPORTING
    function Show-Findings($Items) {
        Say ''
        Say '  What WPS has on this PC' 'White'
        foreach ($name in $Categories.Keys) {
            $n = @($Items | Where-Object { $Categories[$name] -contains $_.Kind }).Count
            $color = 'DarkGray'; if ($n) { $color = 'Yellow' }
            Say ('    {0,-24}{1,6}' -f $name, $n) $color
            Wait-Frame 50
        }
        Say "    Accounts checked: $(@($ctx.Users | ForEach-Object { $_.Name }) -join ', ')" 'DarkGray'
        if ($ctx.Notes) { Say "    Could not check: $($ctx.Notes -join ', ')" 'Yellow' }
        if (@($Items | Where-Object { $_.Kind -eq 'Process' })) {
            Say ''
            Say '  WPS is running. Save your work now: it will be force-closed.' 'Red'
            Say '  Using WPS Cloud? Let it finish syncing first.' 'Yellow'
        }
    }
    function Show-Details($Items) {
        foreach ($name in $Categories.Keys) {
            $group = @($Items | Where-Object { $Categories[$name] -contains $_.Kind })
            if (-not $group.Count) { continue }
            Say ''
            Say "  $name" 'White'
            foreach ($i in $group) { Say "    $($i.Label)" 'DarkGray' }
        }
    }

    # ============================================================ MAIN
    try {
        Show-Banner
        Say ''
        Start-Spinner 'Scanning your PC'
        Initialize-Users
        $items = @(Get-Inventory)
        Stop-Spinner

        if (-not $items.Count) {
            Say "  $($Glyph.Ok) No trace of WPS Office found. Nothing to do." 'Green'
            if ($ctx.Notes) { Say "  Could not check: $($ctx.Notes -join ', ')" 'Yellow' }
            return
        }
        Show-Findings $items

        if ($DryRun) {
            Show-Details $items
            $plan = Join-Path $env:TEMP "wps-nuke-plan-$stamp.txt"
            $items | ForEach-Object { '{0,-12}{1}' -f $_.Kind, $_.Label } | Set-Content -LiteralPath $plan -Encoding UTF8
            Say ''
            Say "  Dry run finished, nothing removed. List saved to $plan" 'Cyan'
            return
        }
        if (-not $Force) {
            while ($true) {
                Say ''
                $answer = ([string](Read-Host '  Type NUKE to remove it all, L to list it, or Enter to quit')).Trim()
                if ($answer -eq 'NUKE') { break }
                if ($answer -ne 'L') { Say '  Cancelled. Nothing was removed.' 'Yellow'; return }
                Show-Details $items
            }
        }
        Show-Countdown

        $folder = Join-Path (Join-Path "$env:SystemDrive\" 'WPSNuke-Backup') $stamp
        [void](New-Item -ItemType Directory -Path $folder -Force)
        $ctx.Log = Join-Path $folder 'wps-nuke.log'
        $ctx.RegBackup = Join-Path $folder 'registry-backup.reg'
        [IO.File]::WriteAllText($ctx.RegBackup, "Windows Registry Editor Version 5.00`r`n", [Text.Encoding]::Unicode)
        if (-not ('WpsNuke.Native' -as [type])) {
            try {
                Add-Type -Namespace WpsNuke -Name Native -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern bool MoveFileEx(string existing, string replacement, int flags);
[DllImport("shell32.dll")]
public static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
'@
            } catch { Write-Log "[warn] native helpers unavailable: $($_.Exception.Message)" }
        }
        $clock = [Diagnostics.Stopwatch]::StartNew()

        # 1
        Invoke-Phase 'Safety net' @([pscustomobject]@{ Label = 'System restore point' }) -Verb 'restore point requested' -Action {
            $r = Invoke-CimMethod -Namespace 'root/default' -ClassName SystemRestore -MethodName CreateRestorePoint -Arguments @{
                Description = 'Before WPS Nuke'; RestorePointType = [uint32]12; EventType = [uint32]100 }
            if ($r.ReturnValue -ne 0) { throw "System Restore is off (code $($r.ReturnValue)). Registry backup still applies." }
            'done'
        }
        # 2: tasks first, so nothing relaunches what we are about to close
        $live = @(foreach ($kind in 'Task', 'Service', 'Process') { $items | Where-Object { $_.Kind -eq $kind } })
        Invoke-Phase 'Stopping WPS' $live -Verb 'stopped' -Action {
            param($t)
            switch ($t.Kind) {
                'Task'    { [void](Disable-ScheduledTask -TaskName $t.Name -TaskPath $t.TaskPath); 'done' }
                'Service' {
                    try { Set-Service -Name $t.Name -StartupType Disabled } catch { }
                    try { Stop-Service -Name $t.Name -Force } catch { }
                    'done'
                }
                'Process' { Remove-Target $t }
            }
        }
        # 3: copy auto-backups out before anything can delete them
        $drafts = @(foreach ($u in $ctx.Users) {
            $src = "$($u.Path)\AppData\Roaming\kingsoft\office6\backup"
            if ((Test-Path -LiteralPath $src) -and @(Get-ChildItem -LiteralPath $src -Recurse -Force -File -ErrorAction SilentlyContinue).Count) {
                [pscustomobject]@{ Label = "$($u.Name): WPS auto-backups"; Source = $src; Home = $u.Path }
            }
        })
        Invoke-Phase 'Rescuing your drafts' $drafts -Verb 'draft folder(s) saved' -Action {
            param($t)
            $dest = "$($t.Home)\WPS-Rescued-$stamp"
            try { Copy-Item -LiteralPath $t.Source -Destination $dest -Recurse -Force }
            catch {
                [void]$ctx.Keep.Add(($t.Source -replace '\\backup$'))
                throw "copy failed, original kept: $($_.Exception.Message)"
            }
            $ctx.Rescued += $dest
            'done'
        }
        # 4
        $programs = @($items | Where-Object { $_.Kind -eq 'Program' })
        Invoke-Phase 'WPS uninstaller' $programs -Verb 'uninstaller(s) finished' -Action { param($t) Invoke-Uninstaller $t }

        Start-Spinner 'Looking for what the uninstaller left behind'
        $items = @(Get-Inventory)
        Stop-Spinner

        # 5
        $live = @(foreach ($kind in 'Task', 'Service', 'Process') { $items | Where-Object { $_.Kind -eq $kind } })
        Invoke-Phase 'Services, tasks, processes' $live -Action { param($t) Remove-Target $t }
        # 6
        $reg = @($items | Where-Object { $_.Kind -like 'Reg*' })
        Invoke-Phase 'Registry' $reg -Action { param($t) Remove-Target $t }
        # 7: after the registry, so Explorer reloads without the WPS DLLs locked
        Invoke-Phase 'Restarting Explorer' @([pscustomobject]@{ Label = 'Taskbar blinks, open folder windows close' }) -Verb 'shell refreshed' -Action {
            Restart-Explorer; 'done'
        }
        # 8
        $rest = @($items | Where-Object { 'File', 'Firewall', 'Appx', 'Provisioned' -contains $_.Kind })
        Invoke-Phase 'Files, shortcuts, apps' $rest -Action { param($t) Remove-Target $t }
        Remove-EmptyLeftovers

        # 9
        Show-Phase 'Double-checking'
        Start-Spinner 'Scanning again'
        $after = @(Get-Inventory)
        Stop-Spinner
        $left = @($after | Where-Object {
            $item = $_
            -not @($ctx.Pending | Where-Object { $item.Label -eq $_ -or $item.Label.StartsWith("$_\", [StringComparison]::OrdinalIgnoreCase) }).Count
        })
        if ($left.Count) { Say "      $($Glyph.Bad) $($left.Count) item(s) still present" 'Yellow' }
        else { Say "      $($Glyph.Ok) no leftovers found" 'Green' }
        foreach ($l in $left) { Write-Log "[LEFT] $($l.Label)" }

        $title = 'WPS is gone.'; $color = 'Green'
        if ($left.Count)     { $title = 'Some traces survived.'; $color = 'Yellow' }
        elseif ($ctx.Reboot) { $title = 'Almost gone. Restart to finish.'; $color = 'Yellow' }
        else                 { Show-Boom }
        Show-Card $title $color ([ordered]@{
            'Items removed' = $ctx.Removed; 'Queued for reboot' = $ctx.Reboot; 'Errors' = $ctx.Failed
            'Still present' = $left.Count; 'Seconds' = [int]$clock.Elapsed.TotalSeconds })
        foreach ($l in @($left | Select-Object -First 8)) { Say "  $($Glyph.Bad) $(Format-Fit $l.Label ($Width - 6))" 'Yellow' }
        Say ''
        foreach ($d in $ctx.Rescued) { Say "  Your WPS drafts: $d" 'Cyan' }
        foreach ($u in $ctx.Users) {
            foreach ($cloud in "$($u.Path)\WPS Cloud Files", "$($u.Path)\Documents\WPS Cloud Files") {
                if (Test-Path -LiteralPath $cloud) { Say "  Left untouched: $cloud" 'Cyan' }
            }
        }
        if ($ctx.OfficeHijack) { Say '  WPS had taken over Office entries. Run Quick Repair: Settings > Apps > Office > Modify.' 'Yellow' }
        Say "  Registry backup and log: $folder" 'DarkGray'
        Say '  Restart your PC to finish.' 'White'
        Say ''
        Say '  Stop it coming back:' 'White'
        Say "  iex (irm 'https://raw.githubusercontent.com/rhshourav/Windows-Scripts/main/WPS-Remover/wps-block.ps1')" 'Cyan'
        Say '  Windows Scripts by rhshourav - github.com/rhshourav/Windows-Scripts' 'DarkGray'
    }
    catch {
        Stop-Spinner
        Say ''
        Say "  Stopped: $($_.Exception.Message)" 'Red'
        Say "  Line $($_.InvocationInfo.ScriptLineNumber). Running it again is safe." 'DarkGray'
        Write-Log "[FATAL] $($_.Exception.Message) $($_.ScriptStackTrace)"
    }
    finally {
        Stop-Spinner
        Dismount-Hives
        if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch { } }
        if ($Relaunched) { [void](Read-Host "`n  Press Enter to close") }
    }
}

Invoke-WpsNuke -DryRun:$DryRun -Force:$Force -NoAnimation:$NoAnimation
Remove-Item -LiteralPath Function:\Invoke-WpsNuke -ErrorAction SilentlyContinue
