<#
================================================================================
  WPS BLOCK - stops WPS Office from running or being downloaded again
  Part of Windows Scripts Repository
================================================================================
  Author        : rhshourav
  Repository    : https://github.com/rhshourav/Windows-Scripts
  Version       : 1.0.1
  Compatibility : Windows 10 (2004+) and Windows 11, Windows PowerShell 5.1+
  Execute via   : iex (irm 'https://raw.githubusercontent.com/rhshourav/Windows-Scripts/main/WPS-Remover/wps-block.ps1')
================================================================================
  Blocks
    Programs : any .exe with "wps" in its path, and the WPS install folder (AppLocker)
    Domains  : *.wps.com  *.wpscdn.com  *.wps.cn  *.wpscdn.cn
  A startup task re-applies both at every boot.

  Options: & ([scriptblock]::Create((irm '<url>'))) -Status | -Remove | -DryRun
           add -Force to skip the confirmation, -NoAnimation for plain output

  Keep this file ASCII and saved without BOM, or 'irm | iex' can fail.
================================================================================
#>
param([switch]$Status, [switch]$Remove, [switch]$DryRun, [switch]$Force, [switch]$NoAnimation)

function Invoke-WpsBlock {
    param([switch]$Status, [switch]$Remove, [switch]$DryRun, [switch]$Force, [switch]$NoAnimation,
          [switch]$Startup, [switch]$Relaunched)

    Set-StrictMode -Off
    $ErrorActionPreference = 'Stop'
    $ProgressPreference    = 'SilentlyContinue'
    $WarningPreference     = 'SilentlyContinue'

    # ============================================================ SETTINGS
    $Version   = '1.0.1'
    $Url       = 'https://raw.githubusercontent.com/rhshourav/Windows-Scripts/main/WPS-Remover/wps-block.ps1'
    $Tag       = 'rhshourav WPS block'
    $NameRules = '*\*wps*.exe', '*\W.P.S*.exe'        # W.P.S*.exe is the Chinese installer
    $FolderRule = '*\Kingsoft\WPS Office\*'
    $Uninstall  = '*\utility\uninst.exe'              # WPS must still be able to uninstall
    $Domains   = 'wps.com', 'wpscdn.com', 'wps.cn', 'wpscdn.cn'
    $HostNames = 'wps.com', 'www.wps.com', 'wpscdn.com', 'wdl1.pcfg.cache.wpscdn.com', 'wps.cn', 'www.wps.cn'
    $BrowserKeys = @{
        'SOFTWARE\Policies\Google\Chrome\URLBlocklist'          = 'Chrome'
        'SOFTWARE\Policies\Microsoft\Edge\URLBlocklist'         = 'Edge'
        'SOFTWARE\Policies\BraveSoftware\Brave\URLBlocklist'    = 'Brave'
        'SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter\Block' = 'Firefox'
    }
    $VendorRx  = 'Kingsoft|\u91D1\u5C71'
    $WpsRx     = '\\(Kingsoft\\(WPS Office|WPSOffice|office6|wps)|WPS Office)(\\|$)'
    $WpsNames  = 'wps.exe','et.exe','wpp.exe','wpspdf.exe','wpsoffice.exe','wpscloudsvr.exe','wpscenter.exe','wpsupdate.exe','wpsnotify.exe','ksolaunch.exe'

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
        $call = 'Invoke-WpsBlock -Relaunched'
        if ($Status)      { $call += ' -Status' }
        if ($Remove)      { $call += ' -Remove' }
        if ($DryRun)      { $call += ' -DryRun' }
        if ($Force)       { $call += ' -Force' }
        if ($NoAnimation) { $call += ' -NoAnimation' }
        # Write the function to a temp file and pin its hash for the elevated run.
        $code  = "function Invoke-WpsBlock {`n" + ${function:Invoke-WpsBlock}.ToString() + "`n}`n$call"
        $bytes = [Text.Encoding]::UTF8.GetBytes($code)
        $file  = Join-Path $env:TEMP ('blk-' + [guid]::NewGuid().ToString('N') + '.ps1')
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

    $WorkDir    = Join-Path $env:ProgramData 'rhshourav\wps-block'
    $ConfigFile = Join-Path $WorkDir 'config.json'
    $ScriptCopy = Join-Path $WorkDir 'wps-block.ps1'
    $LogFile    = Join-Path $WorkDir 'wps-block.log'
    $HostsFile  = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    $HostsBegin = '# >>> wps-block (github.com/rhshourav/Windows-Scripts) >>>'
    $HostsEnd   = '# <<< wps-block <<<'
    $HKLM = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
    $ctx  = @{ Spinner = $null; Step = 0; Steps = 5 }

    # ============================================================ TERMINAL UI
    $draw    = -not $Startup -and $Host.Name -eq 'ConsoleHost' -and -not [Console]::IsOutputRedirected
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

    function Say([string]$Text = '', [string]$Color = 'Gray') { if (-not $Startup) { Write-Host $Text -ForegroundColor $Color } }
    function Wait-Frame([int]$Ms) { if ($animate) { Start-Sleep -Milliseconds $Ms } }
    function Start-Spinner([string]$Text) {
        if (-not $animate) { return }
        $sync = [hashtable]::Synchronized(@{ Stop = $false; Text = $Text })
        $shell = [powershell]::Create()
        [void]$shell.AddScript({
            param($sync, $frames, $width)
            $i = 0
            while (-not $sync.Stop) {
                $text = [string]$sync.Text
                if ($text.Length -gt $width - 9) { $text = $text.Substring(0, $width - 9) }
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
__        ______  ____    ____  _     ___   ____ _  __
\ \      / /  _ \/ ___|  | __ )| |   / _ \ / ___| |/ /
 \ \ /\ / /| |_) \___ \  |  _ \| |  | | | | |   | ' /
  \ V  V / |  __/ ___) | | |_) | |__| |_| | |___| . \
   \_/\_/  |_|   |____/  |____/|_____\___/ \____|_|\_\
'@ -split '\r?\n'
        Say ''
        $i = 0
        foreach ($line in $art) {
            $color = 'Red'; if ($i++ -lt 3) { $color = 'Yellow' }
            Say "  $line" $color
            Wait-Frame 60
        }
        Say ('  ' + ('/' * [Math]::Min(56, $Width - 2))) 'DarkYellow'
        Say '  Keeps WPS Office off this PC.' 'White'
        Say "  by rhshourav  |  github.com/rhshourav/Windows-Scripts  |  v$Version" 'DarkGray'
        if ($DryRun) { Say '  DRY RUN: looking only, changing nothing.' 'Cyan' }
    }
    function Show-Card([string]$Title, [string]$Color, [Collections.IDictionary]$Rows) {
        $inner = [Math]::Min(46, $Width - 4)
        Say ''
        Say ('  ' + $Glyph.TL + ($Glyph.H * $inner) + $Glyph.TR) $Color
        Say ('  ' + $Glyph.V + ('  ' + $Title).PadRight($inner) + $Glyph.V) $Color
        Say ('  ' + $Glyph.V + (' ' * $inner) + $Glyph.V) $Color
        foreach ($key in $Rows.Keys) {
            Say ('  ' + $Glyph.V + ('  {0,-18}{1,14}' -f $key, $Rows[$key]).PadRight($inner) + $Glyph.V) $Color
            Wait-Frame 70
        }
        Say ('  ' + $Glyph.BL + ($Glyph.H * $inner) + $Glyph.BR) $Color
    }
    function Write-Log([string]$Text) {
        if (Test-Path -LiteralPath $WorkDir) {
            try { [IO.File]::AppendAllText($LogFile, ('{0:yyyy-MM-dd HH:mm:ss}  {1}{2}' -f (Get-Date), $Text, [Environment]::NewLine)) } catch { }
        }
    }
    # One step: header with progress bar, spinner, then a single result line.
    function Invoke-Step([string]$Title, [scriptblock]$Action) {
        $ctx.Step++
        $fill = [int][Math]::Floor(20 * $ctx.Step / $ctx.Steps)
        if (-not $Startup) {
            Say ''
            Write-Host (('  {0}/{1}  {2}' -f $ctx.Step, $ctx.Steps, $Title).PadRight([Math]::Max(0, $Width - 22)) + ' ') -ForegroundColor White -NoNewline
            Write-Host ($Glyph.Full * $fill) -ForegroundColor Yellow -NoNewline
            Write-Host ($Glyph.Empty * (20 - $fill)) -ForegroundColor DarkGray
        }
        Start-Spinner $Title
        try {
            $note = [string](@(& $Action)[-1])
            Stop-Spinner
            Say "      $($Glyph.Ok) $note" 'Green'
            Write-Log "[ok] $Title - $note"
            return $true
        } catch {
            Stop-Spinner
            Say "      $($Glyph.Bad) $($_.Exception.Message)" 'Red'
            Write-Log "[FAILED] $Title - $($_.Exception.Message)"
            return $false
        }
    }
    function Invoke-Native([string]$Exe, [string[]]$ArgList) {
        $ErrorActionPreference = 'SilentlyContinue'
        & $Exe @ArgList *> $null
        return $LASTEXITCODE
    }

    # ============================================================ APPLOCKER
    # XML objects are enumerable in PowerShell: the leading commas stop them unrolling.
    function Assert-AppLocker {
        if ($PSVersionTable.PSEdition -eq 'Core') { $null = Import-Module AppLocker -UseWindowsPowerShell }
        if (-not (Get-Command Set-AppLockerPolicy -ErrorAction SilentlyContinue)) { throw 'AppLocker is not available on this copy of Windows.' }
    }
    function Get-Policy([switch]$Effective) {
        if ($Effective) { return , ([xml](Get-AppLockerPolicy -Effective -Xml)) }
        return , ([xml](Get-AppLockerPolicy -Local -Xml))
    }
    function Get-Collection($Doc, [string]$Type) {
        $node = $Doc.SelectSingleNode("/AppLockerPolicy/RuleCollection[@Type='$Type']")
        if (-not $node) {
            $node = $Doc.CreateElement('RuleCollection')
            $node.SetAttribute('Type', $Type)
            $node.SetAttribute('EnforcementMode', 'NotConfigured')
            [void]$Doc.DocumentElement.AppendChild($node)
        }
        return , $node
    }
    # Rules that are not ours: a company policy we must not weaken or remove.
    function Test-ForeignRules($Doc, [string]$Type) {
        $rules = @($Doc.SelectNodes("/AppLockerPolicy/RuleCollection[@Type='$Type']/*") |
                   Where-Object { $_.LocalName -like '*Rule' -and $_.GetAttribute('Name') -notlike "$Tag*" })
        return $rules.Count -gt 0
    }
    function Remove-OurRules($Doc) {
        foreach ($rule in @($Doc.SelectNodes('/AppLockerPolicy/RuleCollection/*'))) {
            if ($rule.GetAttribute('Name') -like "$Tag*") { [void]$rule.ParentNode.RemoveChild($rule) }
        }
        foreach ($set in @($Doc.SelectNodes('/AppLockerPolicy/RuleCollection'))) {
            if (-not $set.SelectSingleNode('*')) { $set.SetAttribute('EnforcementMode', 'NotConfigured') }
        }
    }
    function Protect-Xml([string]$Text) { [Security.SecurityElement]::Escape($Text) }
    function Get-PathXml([string]$Path) { "<FilePathCondition Path=`"$(Protect-Xml $Path)`" />" }
    function Get-PublisherXml([string]$Name) {
        "<FilePublisherCondition PublisherName=`"$(Protect-Xml $Name)`" ProductName=`"*`" BinaryName=`"*`">" +
        "<BinaryVersionRange LowSection=`"*`" HighSection=`"*`" /></FilePublisherCondition>"
    }
    function Add-Rule($Collection, [string]$Kind, [string]$Name, [string]$Action, [string]$Condition, [string]$Exceptions) {
        $xml = "<$Kind Id=`"$([guid]::NewGuid())`" Name=`"$(Protect-Xml "$Tag - $Name")`" Description=`"github.com/rhshourav/Windows-Scripts`" " +
               "UserOrGroupSid=`"S-1-1-0`" Action=`"$Action`"><Conditions>$Condition</Conditions>"
        if ($Exceptions) { $xml += "<Exceptions>$Exceptions</Exceptions>" }
        $fragment = $Collection.OwnerDocument.CreateDocumentFragment()
        $fragment.InnerXml = $xml + "</$Kind>"
        [void]$Collection.AppendChild($fragment)
    }
    function ConvertTo-RulePath([string]$Path) {
        foreach ($pair in @("$env:SystemRoot\System32", '%SYSTEM32%'), @($env:SystemRoot, '%WINDIR%'),
                          @(${env:ProgramFiles(x86)}, '%PROGRAMFILES%'), @($env:ProgramFiles, '%PROGRAMFILES%'),
                          @($env:SystemDrive, '%OSDRIVE%')) {
            if ($pair[0] -and $Path.StartsWith("$($pair[0])\", [StringComparison]::OrdinalIgnoreCase)) {
                return $pair[1] + $Path.Substring($pair[0].Length)
            }
        }
        return $Path
    }
    function Save-Policy($Doc) {
        $file = Join-Path $WorkDir ('policy-' + [guid]::NewGuid().ToString('N') + '.xml')
        $Doc.Save($file)
        try { Set-AppLockerPolicy -XmlPolicy $file } finally { Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue }
    }
    function Set-ProgramBlock($Config) {
        Assert-AppLocker
        $local = Get-Policy
        $effective = Get-Policy -Effective
        Remove-OurRules $local
        $foreign = @('Exe', 'Msi', 'Script', 'Dll', 'Appx' | Where-Object { Test-ForeignRules $effective $_ })
        if ($foreign -and -not $Startup -and (Get-Service -Name AppIDSvc).Status -ne 'Running') {
            throw 'another AppLocker policy exists but is switched off. Turning it on could block other programs, so program rules were skipped'
        }
        $openExe  = -not (Test-ForeignRules $effective 'Exe')
        $openAppx = -not (Test-ForeignRules $effective 'Appx')
        $exeRules = Get-Collection $local 'Exe'

        # Name rules skip Microsoft-signed files and what the safety scan found.
        $skip = (Get-PublisherXml 'O=MICROSOFT CORPORATION, L=REDMOND, S=WASHINGTON, C=US') + (Get-PathXml $Uninstall)
        foreach ($p in @($Config.exceptions)) { if ($p) { $skip += Get-PathXml (ConvertTo-RulePath $p) } }

        if ($openExe) {
            # AppLocker blocks everything not allowed, so allow all, then deny WPS (deny wins).
            Add-Rule $exeRules 'FilePathRule' 'allow everything else' 'Allow' (Get-PathXml '*') ''
            $exeRules.SetAttribute('EnforcementMode', 'Enabled')
        }
        foreach ($pattern in $NameRules) { Add-Rule $exeRules 'FilePathRule' "deny $pattern" 'Deny' (Get-PathXml $pattern) $skip }
        Add-Rule $exeRules 'FilePathRule' 'deny WPS folder' 'Deny' (Get-PathXml $FolderRule) (Get-PathXml $Uninstall)
        if ($Config.publisher -match $VendorRx) {
            Add-Rule $exeRules 'FilePublisherRule' 'deny Kingsoft signature' 'Deny' (Get-PublisherXml $Config.publisher) (Get-PathXml $Uninstall)
        }
        if ($openExe -and $openAppx) {
            # Without this, enforcing program rules blocks the Start menu and every Store app.
            $store = Get-Collection $local 'Appx'
            Add-Rule $store 'FilePublisherRule' 'allow Store apps' 'Allow' (Get-PublisherXml '*') ''
            $store.SetAttribute('EnforcementMode', 'Enabled')
        }
        Save-Policy $local

        # AppLocker only enforces while the Application Identity service runs.
        $auto = (Invoke-Native 'sc.exe' @('config', 'appidsvc', 'start=', 'auto')) -eq 0
        Start-Service -Name AppIDSvc
        $mode = (Get-Policy -Effective).SelectSingleNode("/AppLockerPolicy/RuleCollection[@Type='Exe']")
        if ($mode -and $mode.GetAttribute('EnforcementMode') -eq 'AuditOnly') { return 'rules added, but a company policy only logs them (nothing is blocked)' }
        if (-not $auto) { return 'program rules in place (the startup task starts the service each boot)' }
        return 'program rules in place'
    }
    function Remove-ProgramBlock($Config) {
        Assert-AppLocker
        $local = Get-Policy
        Remove-OurRules $local
        Save-Policy $local
        # Put the service back unless another AppLocker policy still needs it.
        if ($Config.appIdWasManual -and -not (Test-ForeignRules (Get-Policy -Effective) 'Exe')) {
            [void](Invoke-Native 'sc.exe' @('config', 'appidsvc', 'start=', 'demand'))
        }
        return 'program rules removed'
    }

    # ============================================================ DOMAINS
    # NRPT is the only built-in way to block *.domain; hosts and browsers back it up.
    function Set-DnsRules([bool]$On) {
        foreach ($rule in @(Get-DnsClientNrptRule | Where-Object { $_.Comment -eq $Tag })) { Remove-DnsClientNrptRule -Name $rule.Name -Force }
        if (-not $On) { return }
        foreach ($d in $Domains) {
            try   { Add-DnsClientNrptRule -Namespace ".$d", $d -NameServers '0.0.0.0' -Comment $Tag }
            catch { Add-DnsClientNrptRule -Namespace ".$d", $d -NameServers '127.0.0.1' -Comment $Tag }
        }
    }
    function Set-HostsBlock([bool]$On) {
        $latin1 = [Text.Encoding]::GetEncoding(28591)    # keeps every existing byte as it was
        $text = ''
        if (Test-Path -LiteralPath $HostsFile) {
            $text = $latin1.GetString([IO.File]::ReadAllBytes($HostsFile))
            $item = Get-Item -LiteralPath $HostsFile -Force
            if ($item.IsReadOnly) { $item.IsReadOnly = $false }
        }
        $ours = [regex]::Escape($HostsBegin) + '[\s\S]*?' + [regex]::Escape($HostsEnd) + '(\r?\n)?'
        $text = [regex]::Replace($text, $ours, '').TrimEnd()
        if ($On) {
            $lines = @($HostNames | ForEach-Object { "0.0.0.0 $_" }) -join "`r`n"
            $text += "`r`n`r`n$HostsBegin`r`n$lines`r`n$HostsEnd"
        }
        [IO.File]::WriteAllBytes($HostsFile, $latin1.GetBytes("$text`r`n"))
    }
    function Set-BrowserPolicy([bool]$On) {
        foreach ($path in $BrowserKeys.Keys) {
            $wanted = @($Domains)
            if ($BrowserKeys[$path] -eq 'Firefox') { $wanted = @($Domains | ForEach-Object { "*://*.$_/*" }) }
            if ($On) { $key = $HKLM.CreateSubKey($path) } else { $key = $HKLM.OpenSubKey($path, $true) }
            if (-not $key) { continue }
            try {
                $have = @{}
                foreach ($name in $key.GetValueNames()) { $have[[string]$key.GetValue($name)] = $name }
                foreach ($entry in $wanted) {
                    if ($On -and -not $have.ContainsKey($entry)) {
                        $i = 1; while ($null -ne $key.GetValue("$i")) { $i++ }
                        $key.SetValue("$i", $entry, [Microsoft.Win32.RegistryValueKind]::String)
                    } elseif (-not $On -and $have.ContainsKey($entry)) { $key.DeleteValue($have[$entry], $false) }
                }
            } finally { $key.Close() }
        }
    }
    function Set-DomainBlock([bool]$On) {
        $problems = @()
        try { Set-DnsRules $On }      catch { $problems += "DNS rule: $($_.Exception.Message)" }
        try { Set-HostsBlock $On }    catch { $problems += "hosts file: $($_.Exception.Message)" }
        try { Set-BrowserPolicy $On } catch { $problems += "browser policy: $($_.Exception.Message)" }
        try { Clear-DnsClientCache } catch { }
        if ($problems.Count -ge 3) { throw ($problems -join '; ') }
        if ($problems) { return "partly done ($($problems -join '; '))" }
        if ($On) { return "$($Domains.Count) domains and all their subdomains blocked" }
        return 'domain blocks removed'
    }

    # ============================================================ STARTUP TASK
    # The task runs a script from this folder as SYSTEM: only admins may write here.
    function Initialize-WorkDir {
        $parent = Split-Path $WorkDir -Parent
        foreach ($dir in $parent, $WorkDir) {
            if ((Test-Path -LiteralPath $dir) -and ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                [IO.Directory]::Delete($dir)     # a planted junction: remove the link only
            }
            [void](New-Item -ItemType Directory -Path $dir -Force)
            [void](Invoke-Native 'icacls.exe' @($dir, '/setowner', '*S-1-5-32-544', '/Q'))
        }
        [void](Invoke-Native 'icacls.exe' @($parent, '/reset', '/Q'))
        [void](Invoke-Native 'icacls.exe' @($WorkDir, '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-32-545:(OI)(CI)RX', '/Q'))
        # Old files could carry their own permissions, so they are recreated, not reused.
        foreach ($f in $ConfigFile, $ScriptCopy, $LogFile) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
    }
    function Save-Config($Config) { $Config | ConvertTo-Json | Set-Content -LiteralPath $ConfigFile -Encoding UTF8 }
    function Read-Config {
        if (Test-Path -LiteralPath $ConfigFile) { try { return (Get-Content -LiteralPath $ConfigFile -Raw | ConvertFrom-Json) } catch { } }
    }
    function Install-StartupTask {
        $code = "function Invoke-WpsBlock {`r`n" + ${function:Invoke-WpsBlock}.ToString() + "`r`n}`r`nInvoke-WpsBlock -Startup`r`n"
        [IO.File]::WriteAllText($ScriptCopy, $code, [Text.UTF8Encoding]::new($true))
        $ps      = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $action  = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptCopy`""
        $trigger = New-ScheduledTaskTrigger -AtStartup
        $account = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $options = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
        $null = Register-ScheduledTask -TaskName 'WPS Block' -TaskPath '\rhshourav\' -Action $action -Trigger $trigger -Principal $account `
                    -Settings $options -Description 'Keeps WPS Office blocked (github.com/rhshourav/Windows-Scripts)' -Force
    }
    function Remove-StartupTask {
        if (Get-ScheduledTask -TaskName 'WPS Block' -TaskPath '\rhshourav\' -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName 'WPS Block' -TaskPath '\rhshourav\' -Confirm:$false
        }
        foreach ($f in $ScriptCopy, $ConfigFile) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
        return 'startup task removed'
    }
    function Remove-StoreApp {
        if ($PSVersionTable.PSEdition -eq 'Core') { $null = Import-Module Appx -UseWindowsPowerShell }
        $apps = @(Get-AppxPackage -AllUsers | Where-Object { $_.Name -match 'Kingsoft|WPSOffice' -or $_.Publisher -match 'Kingsoft' })
        foreach ($a in $apps) { Remove-AppxPackage -Package $a.PackageFullName -AllUsers }
        return $apps.Count
    }

    # ============================================================ SAFETY SCAN
    function Get-UserDirs {
        $list = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
        $root = $HKLM.OpenSubKey($list)
        if (-not $root) { return }
        foreach ($sid in $root.GetSubKeyNames()) {
            if ($sid -notmatch '^S-1-(5-21|12-1)-[\d-]+$') { continue }
            $key = $HKLM.OpenSubKey("$list\$sid")
            if (-not $key) { continue }
            $dir = [string]$key.GetValue('ProfileImagePath')
            $key.Close()
            if ($dir -and (Test-Path -LiteralPath $dir)) { $dir.TrimEnd('\') }
        }
        $root.Close()
    }
    # Installed programs that "*wps*" would catch by accident (ViewPSD.exe, for one).
    function Find-Collateral([string[]]$Users) {
        $paths = @()
        foreach ($root in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
            if ($root -and (Test-Path -LiteralPath $root)) {
                $paths += @(Get-ChildItem -LiteralPath $root -Filter *.exe -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
            }
        }
        $paths += @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $_.Path })
        try {
            $wsh = New-Object -ComObject WScript.Shell
            $menus = @(Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu') +
                     @($Users | ForEach-Object { Join-Path $_ 'AppData\Roaming\Microsoft\Windows\Start Menu' })
            foreach ($menu in $menus) {
                if (-not (Test-Path -LiteralPath $menu)) { continue }
                foreach ($lnk in Get-ChildItem -LiteralPath $menu -Filter *.lnk -Recurse -File -ErrorAction SilentlyContinue) {
                    try { $paths += $wsh.CreateShortcut($lnk.FullName).TargetPath } catch { }
                }
            }
        } catch { Write-Log "[scan] shortcuts: $($_.Exception.Message)" }

        foreach ($p in @($paths | Where-Object { $_ -like '*wps*.exe' } | Sort-Object -Unique)) {
            $leaf = Split-Path $p -Leaf
            if ($p -match $WpsRx -or $WpsNames -contains $leaf -or $leaf -match 'wps.?(office|setup|inst)|W\.P\.S') { continue }
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $signer = [string](Get-AuthenticodeSignature -LiteralPath $p).SignerCertificate.Subject
            if ($signer -notmatch $VendorRx) { $p }
        }
    }
    # A signature rule also stops renamed installers; learn it from any Kingsoft file here.
    function Find-Publisher([string[]]$Users) {
        try { $null = Assert-AppLocker } catch { return }
        $dirs = @(Join-Path $env:ProgramFiles 'Kingsoft')
        if (${env:ProgramFiles(x86)}) { $dirs += Join-Path ${env:ProgramFiles(x86)} 'Kingsoft' }
        foreach ($u in $Users) { $dirs += (Join-Path $u 'AppData\Local\Kingsoft'), (Join-Path $u 'Downloads') }
        foreach ($d in $dirs) {
            if (-not (Test-Path -LiteralPath $d)) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter *wps*.exe -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 3)) {
                try { $name = [string](Get-AppLockerFileInformation -Path $f.FullName).Publisher.PublisherName } catch { continue }
                if ($name -match $VendorRx) { return $name }
            }
        }
    }

    # ============================================================ PROOF
    function Test-Launch([string]$Exe) {
        try {
            $proc = Start-Process -FilePath $Exe -ArgumentList '/?' -WindowStyle Hidden -PassThru
            if ($proc) { [void]$proc.WaitForExit(5000) }
            return $true
        } catch { return $false }
    }
    # Build two harmless programs: one Windows must refuse, one it must still run.
    function Test-ProgramBlock([int]$Seconds) {
        $lab = Join-Path $env:TEMP ('blocktest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void](New-Item -ItemType Directory -Path $lab -Force)
        try {
            $bait = Join-Path $lab 'wps-selftest.exe'
            $control = Join-Path $lab 'allowed-check.exe'
            $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
            if (Test-Path -LiteralPath $csc) {
                $source = Join-Path $lab 'selftest.cs'
                Set-Content -LiteralPath $source -Value 'class SelfTest { static void Main() { } }'
                [void](Invoke-Native $csc @('/nologo', "/out:$bait", $source))
            }
            if (-not (Test-Path -LiteralPath $bait)) { Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\where.exe') -Destination $bait }
            Copy-Item -LiteralPath $bait -Destination $control
            $timer = [Diagnostics.Stopwatch]::StartNew()
            do {
                $blocked = -not (Test-Launch $bait)
                if (-not $blocked -and $Seconds) { Start-Sleep -Milliseconds 1500 }
            } while (-not $blocked -and $timer.Elapsed.TotalSeconds -lt $Seconds)
            return @{ Blocked = $blocked; ControlRuns = (Test-Launch $control) }
        } finally { Remove-Item -LiteralPath $lab -Recurse -Force -ErrorAction SilentlyContinue }
    }
    function Resolve-Blocked([string]$Name) {
        try { $ips = [Net.Dns]::GetHostAddresses($Name) } catch { return $true }
        return @($ips | Where-Object { "$_" -notin '0.0.0.0', '::', '127.0.0.1', '::1' }).Count -eq 0
    }
    function Test-DomainBlock {
        if (Resolve-Blocked 'www.microsoft.com') { return 'offline' }
        if (-not (Resolve-Blocked 'www.wps.com')) { return 'open' }
        if (@(Get-DnsClientNrptPolicy -Effective -ErrorAction SilentlyContinue | Where-Object { $_.Namespace -eq '.wps.com' }).Count) { return 'blocked' }
        return 'partial'     # hosts file works, but another DNS policy overrides the wildcard
    }
    function Show-Row([string]$Label, [string]$Value, [bool]$Good) {
        $color = 'Red'; $mark = $Glyph.Bad
        if ($Good) { $color = 'Green'; $mark = $Glyph.Ok }
        Say ('    {0} {1,-22}{2}' -f $mark, $Label, $Value) $color
        Wait-Frame 60
    }
    function Show-Status {
        Start-Spinner 'Running live tests'
        $rules = 0
        try {
            Assert-AppLocker
            $rules = @((Get-Policy -Effective).SelectNodes('/AppLockerPolicy/RuleCollection/*') |
                       Where-Object { $_.GetAttribute('Name') -like "$Tag*" -and $_.GetAttribute('Action') -eq 'Deny' }).Count
        } catch { Write-Log "[status] $($_.Exception.Message)" }
        $service = [string](Get-Service -Name AppIDSvc -ErrorAction SilentlyContinue).Status
        $program = Test-ProgramBlock 3
        $domain  = Test-DomainBlock
        $task    = Get-ScheduledTask -TaskName 'WPS Block' -TaskPath '\rhshourav\' -ErrorAction SilentlyContinue
        Stop-Spinner
        Say ''
        Say '  Current protection' 'White'
        Show-Row 'Block rules' "$rules active" ($rules -gt 0)
        Show-Row 'Enforcement service' $service ($service -eq 'Running')
        Show-Row 'Test program' $(if ($program.Blocked) { 'refused by Windows' } else { 'STILL RUNS' }) $program.Blocked
        Show-Row 'wps.com lookup' $domain ($domain -eq 'blocked')
        Show-Row 'Startup task' $(if ($task) { [string]$task.State } else { 'missing' }) ([bool]$task)
    }

    # ============================================================ MAIN
    try {
        if ($Startup) {
            $config = Read-Config
            if (-not $config) { Write-Log '[startup] no config, nothing to do'; return }
            $ctx.Steps = 3
            if ($config.programRules -ne $false) { $null = Invoke-Step 'Program block' { Set-ProgramBlock $config } }
            else { $ctx.Step++ }
            $null = Invoke-Step 'Domain block'  { Set-DomainBlock $true }
            $null = Invoke-Step 'Store app'     { "removed $(Remove-StoreApp) WPS Store package(s)" }
            return
        }
        Show-Banner

        if ($Status) { Show-Status; return }

        if ($Remove) {
            $config = Read-Config
            if (-not $Force) {
                Say ''
                if ("$(Read-Host '  Type UNBLOCK to remove the block, or Enter to quit')".Trim() -ne 'UNBLOCK') { Say '  Nothing changed.' 'Yellow'; return }
            }
            [void](New-Item -ItemType Directory -Path $WorkDir -Force)
            $ctx.Steps = 3
            $a = Invoke-Step 'Removing program rules' { Remove-ProgramBlock $config }
            $b = Invoke-Step 'Removing domain blocks' { Set-DomainBlock $false }
            $c = Invoke-Step 'Removing startup task'  { Remove-StartupTask }
            $color = 'Green'; $title = 'Block removed.'
            if (-not ($a -and $b -and $c)) { $color = 'Yellow'; $title = 'Partly removed (see above).' }
            Show-Card $title $color ([ordered]@{ 'Restart' = 'recommended' })
            return
        }

        # ---- apply the block
        Start-Spinner 'Checking installed programs'
        $old = Read-Config
        $users = @(Get-UserDirs)
        $keep = @(Find-Collateral $users)
        # A user folder with "wps" in its name would have every program in it blocked.
        foreach ($u in $users) { if (($u -split '\\')[-1] -match 'wps') { $keep += "$u\*" } }
        # "$()" is always a string. [string] on an empty lookup gives null, and .Trim() then fails.
        $publisher = "$(@(Find-Publisher $users) | Where-Object { $_ } | Select-Object -Last 1)".Trim()
        if (-not $publisher) { $publisher = [string]$old.publisher }
        $installed = @(@($env:ProgramFiles, ${env:ProgramFiles(x86)} | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Kingsoft\WPS Office' }) +
                       @($users | ForEach-Object { Join-Path $_ 'AppData\Local\Kingsoft\WPS Office' }) | Where-Object { Test-Path -LiteralPath $_ })
        Stop-Spinner

        Say ''
        Say '  Will be blocked' 'White'
        Say '    Programs   any .exe with "wps" in its path, plus the WPS folder' 'Yellow'
        if ($publisher) { Say '    Signature  anything signed by Kingsoft, even if renamed' 'Yellow' }
        else { Say '    Signature  no Kingsoft file here to learn it from (names still blocked)' 'DarkGray' }
        Say "    Domains    $(@($Domains | ForEach-Object { "*.$_" }) -join '  ')" 'Yellow'
        if ($keep) {
            Say ''
            Say '  Matched by accident, so these stay allowed' 'White'
            foreach ($k in $keep) { Say "    $k" 'Cyan' }
        }
        if ($installed) {
            Say ''
            Say '  WPS is still installed. This stops new launches; run wps-nuke.ps1 to remove it.' 'Yellow'
        }
        if ($DryRun) { Say ''; Say '  Dry run finished. Nothing changed.' 'Cyan'; return }
        if (-not $Force) {
            Say ''
            if ("$(Read-Host '  Type BLOCK to apply, or Enter to quit')".Trim() -ne 'BLOCK') { Say '  Nothing changed.' 'Yellow'; return }
        }

        $wasManual = $old.appIdWasManual
        if ($null -eq $wasManual) { $wasManual = (Get-CimInstance Win32_Service -Filter "Name='AppIDSvc'").StartMode -ne 'Auto' }
        $config = [pscustomobject]@{ version = $Version; publisher = $publisher; exceptions = @($keep); appIdWasManual = [bool]$wasManual; programRules = $true }

        $result = @{ program = 'failed'; domain = 'offline'; normalRan = $false }
        $ready = Invoke-Step 'Preparing a protected folder and backup' {
            $result.normalRan = (Test-ProgramBlock 0).ControlRuns     # baseline, before any change
            Initialize-WorkDir
            Save-Config $config
            Assert-AppLocker
            $backup = Join-Path $WorkDir ('applocker-before-{0:yyyyMMdd-HHmmss}.xml' -f (Get-Date))
            (Get-Policy).Save($backup)
            "previous AppLocker policy saved"
        }
        $programs = $false
        if ($ready) { $programs = Invoke-Step 'Blocking WPS programs' { Set-ProgramBlock $config } }
        else { $ctx.Step++ }
        if ($ready -and -not $programs) { $config.programRules = $false; Save-Config $config }
        $domains = Invoke-Step 'Blocking WPS domains' { Set-DomainBlock $true }
        $task = Invoke-Step 'Installing the startup task' {
            Install-StartupTask
            $n = 0
            try { $n = Remove-StoreApp } catch { Write-Log "[store] $($_.Exception.Message)" }
            "runs at every boot$(if ($n) { ", removed $n Store package(s)" })"
        }
        $null = Invoke-Step 'Testing the block' {
            $result.domain = Test-DomainBlock
            if (-not $programs) { $result.program = 'not applied'; throw 'program rules were not applied, so they were not tested' }
            $test = Test-ProgramBlock 20
            if ($result.normalRan -and -not $test.ControlRuns) {
                # Never leave a PC where normal programs stopped starting.
                $null = Remove-ProgramBlock $config
                $config.programRules = $false; Save-Config $config
                $result.program = 'undone'
                throw 'a normal program was refused too, so the program rules were undone'
            }
            if ($test.Blocked -and $test.ControlRuns) { $result.program = 'blocked'; 'Windows refused the test program; normal programs still run' }
            elseif ($test.Blocked) { $result.program = 'blocked'; 'Windows refused the test program (your existing policy was already strict)' }
            else { $result.program = 'after restart'; 'not enforced yet: restart, then run this with -Status' }
        }

        $good = $result.program -eq 'blocked' -and $domains -and $task
        $title = 'WPS is blocked.'; $color = 'Green'
        if (-not $good) { $title = 'Check the notes above.'; $color = 'Yellow' }
        Show-Card $title $color ([ordered]@{
            'Programs' = $result.program
            'Domains' = $(if (-not $domains) { 'failed' } elseif ($result.domain -eq 'offline') { 'not tested' } else { @{ blocked = 'blocked'; partial = 'partly'; open = 'NOT blocked' }[$result.domain] })
            'Startup task' = $(if ($task) { 'installed' } else { 'failed' }) })
        Say ''
        Say '  Browsers may now say "Managed by your organization". That is this block.' 'DarkGray'
        Say "  Check:  & ([scriptblock]::Create((irm '$Url'))) -Status" 'DarkGray'
        Say "  Undo:   & ([scriptblock]::Create((irm '$Url'))) -Remove" 'DarkGray'
        Say '  Windows Scripts by rhshourav - github.com/rhshourav/Windows-Scripts' 'DarkGray'
    }
    catch {
        Stop-Spinner
        Say ''
        Say "  Stopped: $($_.Exception.Message)" 'Red'
        Say "  Line $($_.InvocationInfo.ScriptLineNumber): $("$($_.InvocationInfo.Line)".Trim())" 'DarkGray'
        Say '  Running it again is safe.' 'DarkGray'
        Write-Log "[FATAL] $($_.Exception.Message) $($_.ScriptStackTrace)"
    }
    finally {
        Stop-Spinner
        if ($oldEncoding) { try { [Console]::OutputEncoding = $oldEncoding } catch { } }
        if ($Relaunched) { [void](Read-Host "`n  Press Enter to close") }
    }
}

Invoke-WpsBlock -Status:$Status -Remove:$Remove -DryRun:$DryRun -Force:$Force -NoAnimation:$NoAnimation
Remove-Item -LiteralPath Function:\Invoke-WpsBlock -ErrorAction SilentlyContinue
