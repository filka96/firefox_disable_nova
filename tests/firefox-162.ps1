$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path ([IO.Path]::GetTempPath()) ('firefox-162-test-' + [Guid]::NewGuid().ToString('N'))

try {
    [void][IO.Directory]::CreateDirectory($work)
    $archive = Join-Path $work 'Firefox Setup 162.0.exe'
    $extract = Join-Path $work 'extracted'
    $profile = Join-Path $work 'profile'
    $url = 'https://archive.mozilla.org/pub/firefox/releases/162.0/win64/en-US/Firefox%20Setup%20162.0.exe'
    Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing
    & 7z x -y "-o$extract" $archive | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not extract Mozilla Firefox 162.0.' }

    $firefox = Join-Path $extract 'core\firefox.exe'
    if (-not (Test-Path -LiteralPath $firefox -PathType Leaf)) {
        throw "Firefox executable not found: $firefox"
    }
    [void][IO.Directory]::CreateDirectory($profile)
    $env:FIREFOX_NOVA_EXECUTABLE = $firefox
    $installer = Join-Path $root 'dist\install-firefox-nova-windows.cmd'
    & $env:ComSpec /d /c "call `"$installer`" < nul"
    if ($LASTEXITCODE -ne 0) { throw "Installer failed: $LASTEXITCODE" }

    $process = Start-Process -FilePath $firefox -WorkingDirectory $work -PassThru -ArgumentList @(
        '--headless', '--no-remote', '--profile', "`"$profile`"", '--screenshot', 'about:blank'
    )
    if (-not $process.WaitForExit(120000)) {
        $process.Kill()
        throw 'Firefox did not exit after taking a headless screenshot.'
    }
    if ($process.ExitCode -ne 0) { throw "Firefox failed: $($process.ExitCode)" }
    $prefs = Get-Content -LiteralPath (Join-Path $profile 'prefs.js') -Raw
    foreach ($name in @('browser.nova.enabled', 'browser.newtabpage.activity-stream.nova.enabled')) {
        if ($prefs -notmatch [regex]::Escape("user_pref(`"$name`", false);")) {
            throw "Firefox did not save $name=false in the isolated test profile."
        }
    }
    Write-Host 'Firefox 162.0 applied both AutoConfig preferences.'
} finally {
    Remove-Item Env:\FIREFOX_NOVA_EXECUTABLE -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $work) {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
