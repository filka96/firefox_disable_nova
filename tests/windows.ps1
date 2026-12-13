$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$work = Join-Path ([IO.Path]::GetTempPath()) ('firefox-nova-test-' + [Guid]::NewGuid().ToString('N'))

try {
    $firefoxDir = Join-Path $work 'Firefox with spaces'
    $prefDir = Join-Path $firefoxDir 'defaults\pref'
    [void][IO.Directory]::CreateDirectory($prefDir)
    $firefox = Join-Path $firefoxDir 'firefox.exe'
    Add-Type -TypeDefinition @'
using System;
public class FirefoxFixture {
    public static void Main(string[] args) {
        string version = Environment.GetEnvironmentVariable("NOVA_FIXTURE_VERSION") ?? "162.0";
        Console.WriteLine("Mozilla Firefox " + version);
    }
}
'@ -OutputAssembly $firefox -OutputType ConsoleApplication
    $env:FIREFOX_NOVA_EXECUTABLE = $firefox
    $target = Join-Path $prefDir 'autoconfig.js'
    [IO.File]::WriteAllText($target, 'original configuration')

    foreach ($action in @('install', 'uninstall')) {
        $cmd = Join-Path $dist "$action-firefox-nova-windows.cmd"
        $data = [IO.File]::ReadAllText($cmd)
        $match = [regex]::Match($data, '(?m)^#===NOVA_PAYLOAD===\r?$')
        if (-not $match.Success) { throw "Payload missing in $cmd" }
        $tokens = $null
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseInput(
            $data.Substring($match.Index + $match.Length),
            [ref]$tokens, [ref]$errors)
        if ($errors.Count -ne 0) { throw "Invalid PowerShell payload in $cmd : $errors" }
    }

    $installer = Join-Path $dist 'install-firefox-nova-windows.cmd'
    & $env:ComSpec /d /c "call `"$installer`" < nul"
    if ($LASTEXITCODE -ne 0) { throw "Installer failed: $LASTEXITCODE" }
    $expected = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root 'config\mozilla.cfg')))
    $actual = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $firefoxDir 'mozilla.cfg')))
    if ($expected -ne $actual) { throw 'Installed configuration does not match the source.' }
    & $env:ComSpec /d /c "call `"$installer`" < nul"
    if ($LASTEXITCODE -ne 0) { throw "Repeated installation failed: $LASTEXITCODE" }

    $uninstaller = Join-Path $dist 'uninstall-firefox-nova-windows.cmd'
    & $env:ComSpec /d /c "call `"$uninstaller`" < nul"
    if ($LASTEXITCODE -ne 0) { throw "Uninstaller failed: $LASTEXITCODE" }
    if ([IO.File]::ReadAllText($target) -ne 'original configuration') {
        throw 'Original configuration was not restored.'
    }
    if (Test-Path -LiteralPath (Join-Path $firefoxDir 'mozilla.cfg')) {
        throw 'The installed mozilla.cfg was not removed.'
    }

    $env:NOVA_FIXTURE_VERSION = '163.0'
    & $env:ComSpec /d /c "call `"$installer`" < nul"
    $unsupportedExitCode = $LASTEXITCODE
    $global:LASTEXITCODE = 0
    if ($unsupportedExitCode -eq 0) { throw 'Unverified Firefox 163 should not be modified.' }
    if (Test-Path -LiteralPath (Join-Path $firefoxDir 'mozilla.cfg')) {
        throw 'Unverified Firefox 163 was modified.'
    }
    Write-Host 'Windows standalone tests passed.'
} finally {
    Remove-Item Env:\FIREFOX_NOVA_EXECUTABLE -ErrorAction SilentlyContinue
    Remove-Item Env:\NOVA_FIXTURE_VERSION -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $work) {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
