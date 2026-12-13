[CmdletBinding()]
param(
    [switch]$VerboseOutput,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$projectDir = Split-Path -Parent $PSScriptRoot
$configDir = Join-Path $projectDir 'config'
$autoconfigSource = Join-Path $configDir 'autoconfig.js'
$cfgSource = Join-Path $configDir 'mozilla.cfg'
$exitCode = 0
$installed = $false
if ($VerboseOutput) { $VerbosePreference = 'Continue' }

function Write-Status([string]$Message) {
    Write-Host $Message
}

function Test-SameFile([string]$First, [string]$Second) {
    if (-not (Test-Path -LiteralPath $First -PathType Leaf) -or
        -not (Test-Path -LiteralPath $Second -PathType Leaf)) {
        return $false
    }
    $a = [System.IO.File]::ReadAllBytes($First)
    $b = [System.IO.File]::ReadAllBytes($Second)
    if ($a.Length -ne $b.Length) { return $false }
    for ($i = 0; $i -lt $a.Length; $i++) {
        if ($a[$i] -ne $b[$i]) { return $false }
    }
    return $true
}

function Add-Candidate([System.Collections.ArrayList]$List, [string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path.Trim('"'))
    if (Test-Path -LiteralPath $expanded -PathType Leaf) {
        $full = (Get-Item -LiteralPath $expanded).FullName
        if (-not $List.Contains($full)) {
            [void]$List.Add($full)
            Write-Verbose "Discovered Firefox executable: $full"
        }
    }
}

function Get-FirefoxCandidates {
    $list = New-Object System.Collections.ArrayList
    if ($env:FIREFOX_NOVA_EXECUTABLE) {
        Add-Candidate $list $env:FIREFOX_NOVA_EXECUTABLE
        return ,$list
    }
    foreach ($root in @(
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:LOCALAPPDATA
    )) {
        if ($root) {
            Add-Candidate $list (Join-Path $root 'Mozilla Firefox\firefox.exe')
        }
    }
    foreach ($entry in ($env:PATH -split ';')) {
        if ($entry) { Add-Candidate $list (Join-Path $entry 'firefox.exe') }
    }
    foreach ($keyPath in @(
        'HKLM:\SOFTWARE\Mozilla\Mozilla Firefox',
        'HKLM:\SOFTWARE\WOW6432Node\Mozilla\Mozilla Firefox',
        'HKCU:\SOFTWARE\Mozilla\Mozilla Firefox'
    )) {
        if (Test-Path $keyPath) {
            $key = Get-ItemProperty -LiteralPath $keyPath
            $version = $key.CurrentVersion
            if ($version) {
                $versionKey = Join-Path $keyPath $version
                foreach ($subkey in @('Main', '')) {
                    $candidateKey = if ($subkey) { Join-Path $versionKey $subkey } else { $versionKey }
                    if (Test-Path $candidateKey) {
                        $properties = Get-ItemProperty -LiteralPath $candidateKey
                        Add-Candidate $list $properties.PathToExe
                        if ($properties.InstallDirectory) {
                            Add-Candidate $list (Join-Path $properties.InstallDirectory 'firefox.exe')
                        }
                    }
                }
            }
        }
    }
    foreach ($uninstallRoot in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )) {
        if (Test-Path $uninstallRoot) {
            foreach ($subkey in Get-ChildItem -LiteralPath $uninstallRoot -ErrorAction SilentlyContinue) {
                $entry = Get-ItemProperty -LiteralPath $subkey.PSPath -ErrorAction SilentlyContinue
                if ($entry.DisplayName -match 'Mozilla Firefox') {
                    Add-Candidate $list $entry.InstallLocation
                    if ($entry.InstallLocation) {
                        Add-Candidate $list (Join-Path $entry.InstallLocation 'firefox.exe')
                    }
                }
            }
        }
    }
    foreach ($process in Get-Process -Name firefox -ErrorAction SilentlyContinue) {
        try { Add-Candidate $list $process.Path } catch { }
    }
    return ,$list
}

function Test-WriteAccess([string]$Directory) {
    $probe = Join-Path $Directory ('.nova-write-test-' + [Guid]::NewGuid().ToString('N'))
    try {
        [System.IO.File]::WriteAllText($probe, '')
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch {
        if (Test-Path -LiteralPath $probe) {
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        }
        return $false
    }
}

function Install-One([string]$Target, [string]$Source) {
    $backup = "$Target.nova-backup"
    $marker = "$Target.nova-created"
    $managed = "$Target.nova-managed"
    if (Test-Path -LiteralPath $managed) {
        if (-not (Test-Path -LiteralPath $backup) -or -not (Test-SameFile $Target $Source)) {
            throw "Managed file or backup is missing/modified; refusing to overwrite $Target"
        }
        return $false
    }
    if (Test-Path -LiteralPath $backup) {
        throw "Unclaimed backup already exists; refusing to overwrite $Target or use $backup"
    }
    if (Test-Path -LiteralPath $marker) {
        if (-not (Test-SameFile $Target $Source)) {
            throw "Managed file was modified; refusing to overwrite $Target"
        }
        return $false
    }
    if (Test-Path -LiteralPath $Target) {
        Copy-Item -LiteralPath $Target -Destination $backup
    } else {
        New-Item -ItemType File -Path $marker | Out-Null
    }
    $temp = "$Target.nova-tmp-$([Guid]::NewGuid().ToString('N'))"
    try {
        Copy-Item -LiteralPath $Source -Destination $temp
        Move-Item -LiteralPath $temp -Destination $Target -Force
        if (Test-Path -LiteralPath $backup) {
            New-Item -ItemType File -Path $managed | Out-Null
        }
    } catch {
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $backup) {
            Copy-Item -LiteralPath $backup -Destination $Target -Force
            Remove-Item -LiteralPath $backup, $managed -Force -ErrorAction SilentlyContinue
        } else {
            Remove-Item -LiteralPath $Target, $marker -Force -ErrorAction SilentlyContinue
        }
        throw
    }
    return $true
}

function Restore-One([string]$Target, [string]$Source) {
    $backup = "$Target.nova-backup"
    $marker = "$Target.nova-created"
    $managed = "$Target.nova-managed"
    if ((Test-Path -LiteralPath $backup) -and (Test-Path -LiteralPath $managed)) {
        if (-not (Test-SameFile $Target $Source)) {
            throw "Refusing to overwrite modified or missing managed file $Target"
        }
        Copy-Item -LiteralPath $backup -Destination $Target -Force
        Remove-Item -LiteralPath $backup, $managed -Force
    } elseif (Test-Path -LiteralPath $backup) {
        throw "Unclaimed backup found; refusing to restore it automatically: $backup"
    } elseif (Test-Path -LiteralPath $managed) {
        throw "Managed-file marker has no backup; refusing to remove it automatically: $managed"
    } elseif (Test-Path -LiteralPath $marker) {
        if (-not (Test-SameFile $Target $Source)) {
            throw "Refusing to remove modified or missing managed file $Target"
        }
        Remove-Item -LiteralPath $Target, $marker -Force
    } elseif ($VerboseOutput) {
        Write-Host "No managed file to restore: $Target"
    }
}

if (-not $Uninstall -and
    (-not (Test-Path -LiteralPath $autoconfigSource) -or -not (Test-Path -LiteralPath $cfgSource))) {
    Write-Error 'Expected shared config/autoconfig.js and config/mozilla.cfg beside this script.'
    exit 1
}
if ($Uninstall -and
    (-not (Test-Path -LiteralPath $autoconfigSource) -or -not (Test-Path -LiteralPath $cfgSource))) {
    Write-Error 'The shared config files are required to safely verify managed files before uninstalling.'
    exit 1
}

$candidates = Get-FirefoxCandidates
if ($candidates.Count -eq 0) {
    Write-Error 'Firefox was not found. No files were changed.'
    exit 1
}

foreach ($executable in $candidates) {
    $installRoot = Split-Path -Parent $executable
    $prefDir = Join-Path $installRoot 'defaults\pref'
    $autoconfigTarget = Join-Path $prefDir 'autoconfig.js'
    $cfgTarget = Join-Path $installRoot 'mozilla.cfg'
    Write-Host "Firefox executable: $executable"
    Write-Verbose "AutoConfig target: $autoconfigTarget and $cfgTarget"

    try {
        $versionOutput = (& $executable --version 2>&1 | Out-String).Trim()
        $match = [regex]::Match($versionOutput, 'Firefox\s+([0-9]+(?:\.[0-9]+)*(?:[a-zA-Z]+\d*)?)')
        if (-not $match.Success) {
            throw "Could not determine Firefox version from: $versionOutput"
        }
        $version = $match.Groups[1].Value
        $major = [int]($version -replace '^([0-9]+).*$', '$1')
        Write-Status "Detected Firefox $version at $installRoot"
        if (-not $Uninstall -and $version -match '(?i)esr') {
            throw 'ESR preference support is not verified; no changes made.'
        }
        if (-not (Test-Path -LiteralPath $prefDir -PathType Container)) {
            throw "Unsupported installation layout: $prefDir does not exist."
        }
        if (-not $Uninstall -and $major -ge 163) {
            throw 'Firefox 163+ has not been verified; no changes made.'
        }
        if (-not (Test-WriteAccess $prefDir) -or -not (Test-WriteAccess $installRoot)) {
            throw "Write access is required for $prefDir and $installRoot. Right-click the .cmd file and choose Run as administrator, or run PowerShell as an administrator."
        }

        if ($Uninstall) {
            Restore-One $autoconfigTarget $autoconfigSource
            Restore-One $cfgTarget $cfgSource
            Write-Status 'Status: restored/removed AutoConfig files.'
            continue
        }

        $changed = New-Object System.Collections.ArrayList
        try {
            if (Install-One $autoconfigTarget $autoconfigSource) { [void]$changed.Add($autoconfigTarget) }
            if (Install-One $cfgTarget $cfgSource) { [void]$changed.Add($cfgTarget) }
            $installed = $true
            Write-Status 'Status: installed. Restart Firefox to apply the change.'
        } catch {
            foreach ($target in $changed) {
                $backup = "$target.nova-backup"
                $marker = "$target.nova-created"
                if (Test-Path -LiteralPath $backup) {
                    Copy-Item -LiteralPath $backup -Destination $target -Force
                    Remove-Item -LiteralPath $backup, "$target.nova-managed" -Force
                } else {
                    Remove-Item -LiteralPath $target, $marker, "$target.nova-managed" -Force -ErrorAction SilentlyContinue
                }
            }
            throw
        }
    } catch {
        Write-Status "Status: $($_.Exception.Message)"
        $exitCode = 1
    }
}
if (-not $Uninstall -and $installed) { Write-Host 'Restart Firefox for changes to take effect.' }
exit $exitCode
