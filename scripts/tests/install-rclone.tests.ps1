#Requires -Version 5.1
<#
.SYNOPSIS
  Integration tests for scripts/install-rclone.ps1.

.DESCRIPTION
  Runs the Windows installer against a loopback fixture server, so the suite
  needs no GitHub access, administrator rights, Pester, or Python. Each case
  starts the real installer as a child process and asserts on the exit code,
  stdout/stderr, and the files it produced.

  Run from the repository root:

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/tests/install-rclone.tests.ps1
    pwsh -NoProfile -File scripts/tests/install-rclone.tests.ps1

  Options:
    -Keep    Keep the temporary workspace after the run.
    -Filter  Run only cases whose name matches the regular expression.
#>
[CmdletBinding()]
param(
  [switch]$Keep,
  [string]$Filter = ''
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'installer-test-helpers.ps1')

$repoRoot = Split-Path -Parent (Split-Path -Parent $here)
$installer = Join-Path (Join-Path $repoRoot 'scripts') 'install-rclone.ps1'
if (-not (Test-Path -LiteralPath $installer)) {
  throw "installer not found: $installer"
}

$work = New-TestWorkspace 'rclone-installer'
$fixtures = Join-Path $work 'fixtures'
$arch = Get-TestArch
$server = $null
$baseArgs = @()

function Write-FixtureText {
  param([string]$Path, [string]$Text)
  $parent = Split-Path -Parent $Path
  if (-not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding -ArgumentList $false))
}

function New-ReleaseAsset {
  param(
    [string]$Tag,
    [string]$AssetName,
    [string]$Binary
  )
  $directory = Join-Path (Join-Path $fixtures 'assets') $Tag
  New-Item -ItemType Directory -Path $directory -Force | Out-Null
  $destination = Join-Path $directory $AssetName

  $stage = Join-Path $work ('stage-' + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $stage -Force | Out-Null
  try {
    Copy-Item -LiteralPath $Binary -Destination (Join-Path $stage 'rclone.exe') -Force
    # The real zip also ships rclone.1 beside the binary. The Windows
    # installer must ignore it (no manpage is installed on Windows).
    Write-FixtureText (Join-Path $stage 'rclone.1') ".TH RCLONE 1`n"
    New-FixtureZip $stage $destination
  } finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
  }
  return $destination
}

function Add-Sha256Sums {
  param([string]$Tag, [string[]]$Paths)
  $directory = Join-Path (Join-Path $fixtures 'assets') $Tag
  $lines = @(
    '-----BEGIN PGP SIGNED MESSAGE-----',
    'Hash: SHA256',
    ''
  )
  foreach ($path in $Paths) {
    $lines += ((Get-Sha256Hex $path) + '  ' + [IO.Path]::GetFileName($path))
  }
  $lines += @('', '-----BEGIN PGP SIGNATURE-----', '', 'iQIzBAABCAAdFiEEZmFrZQ==', '=abcd', '-----END PGP SIGNATURE-----')
  Write-FixtureText (Join-Path $directory 'SHA256SUMS') (($lines -join "`n") + "`n")
}

function Write-ReleaseJson {
  param([string]$Tag, [hashtable[]]$Assets)
  $path = Join-Path (Join-Path $fixtures 'api') ($Tag + '.json')
  $payload = @{ tag_name = $Tag; assets = $Assets }
  Write-FixtureText $path ($payload | ConvertTo-Json -Depth 6)
}

function Invoke-Rclone {
  param(
    [string[]]$Arguments = @(),
    [hashtable]$Environment = @{},
    [string[]]$BaseArguments = @()
  )
  $saved = @{}
  foreach ($key in @($Environment.Keys)) {
    $saved[$key] = [Environment]::GetEnvironmentVariable($key)
    [Environment]::SetEnvironmentVariable($key, [string]$Environment[$key])
  }
  try {
    $all = @($baseArgs)
    if ($BaseArguments.Count -gt 0) { $all = @($BaseArguments) }
    $all += @($Arguments)
    # Keep the fixture cases OS-independent. Cases that exercise the Windows 7
    # gate pass their own -TestOs value.
    if ($all -notcontains '-TestOs') { $all += @('-TestOs', 'modern') }
    return Invoke-InstallerScript -ScriptPath $installer -Arguments $all -WorkDirectory $work
  } finally {
    foreach ($key in @($Environment.Keys)) {
      if ($null -eq $saved[$key]) {
        Remove-Item -Path ('Env:' + $key) -ErrorAction SilentlyContinue
      } else {
        [Environment]::SetEnvironmentVariable($key, $saved[$key])
      }
    }
  }
}

function Invoke-RcloneInMemory {
  param([string[]]$Arguments = @())
  $all = @($baseArgs) + @($Arguments)
  if ($all -notcontains '-TestOs') { $all += @('-TestOs', 'modern') }
  return Invoke-InstallerScript -ScriptPath $installer -Arguments $all -WorkDirectory $work -InMemory
}

function Case {
  param([string]$Name, [scriptblock]$Body)
  if (-not [string]::IsNullOrEmpty($Filter) -and $Name -notmatch $Filter) {
    return
  }
  Test-Case $Name $Body
}

function Assert-ExitCode {
  param($Result, [int]$Expected = 0)
  if ($Result.ExitCode -ne $Expected) {
    throw "expected exit code $Expected, got $($Result.ExitCode). Output:`n$($Result.Output)"
  }
}

function New-InstallDir {
  param([string]$Name)
  $path = Join-Path $work $Name
  if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
  return $path
}

# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

$bin1761 = Join-Path $work 'fake-rclone-1.76.1.exe'
New-FakeRcloneExe $bin1761 '1.76.1'
$assets1761 = @()
$assets1761 += New-ReleaseAsset 'v1.76.1' "rclone-v1.76.1-windows-$arch.zip" $bin1761
Add-Sha256Sums 'v1.76.1' $assets1761
Write-ReleaseJson 'v1.76.1' @(
  @{ name = "rclone-v1.76.1-windows-$arch.zip"; digest = 'sha256:' + (Get-Sha256Hex $assets1761[0]) }
)

$bin1642 = Join-Path $work 'fake-rclone-1.64.2.exe'
New-FakeRcloneExe $bin1642 '1.64.2'
$asset1642 = New-ReleaseAsset 'v1.64.2' "rclone-v1.64.2-windows-$arch.zip" $bin1642
Add-Sha256Sums 'v1.64.2' @($asset1642)

$bin1650 = Join-Path $work 'fake-rclone-1.65.0.exe'
New-FakeRcloneExe $bin1650 '1.65.0'
$asset1650 = New-ReleaseAsset 'v1.65.0' "rclone-v1.65.0-windows-$arch.zip" $bin1650
Add-Sha256Sums 'v1.65.0' @($asset1650)

$bin140 = Join-Path $work 'fake-rclone-1.40.0.exe'
New-FakeRcloneExe $bin140 '1.40.0'
$asset140 = New-ReleaseAsset 'v1.40' "rclone-v1.40-windows-$arch.zip" $bin140
Add-Sha256Sums 'v1.40' @($asset140)

$bin1762 = Join-Path $work 'fake-rclone-1.76.2.exe'
New-FakeRcloneExe $bin1762 '1.76.2'
$asset1762 = New-ReleaseAsset 'v1.76.2' "rclone-v1.76.2-windows-$arch.zip" $bin1762
Write-FixtureText (Join-Path (Join-Path (Join-Path $fixtures 'assets') 'v1.76.2') 'SHA256SUMS') `
  (('0' * 64) + '  ' + [IO.Path]::GetFileName($asset1762) + "`n")

$bin1763 = Join-Path $work 'fake-rclone-1.76.3.exe'
New-FakeRcloneExe $bin1763 '1.76.3'
$asset1763 = New-ReleaseAsset 'v1.76.3' "rclone-v1.76.3-windows-$arch.zip" $bin1763
Write-ReleaseJson 'v1.76.3' @(
  @{ name = "rclone-v1.76.3-windows-$arch.zip"; digest = 'sha256:' + (Get-Sha256Hex $asset1763) }
)

$bin1764 = Join-Path $work 'fake-rclone-1.76.4.exe'
New-FakeRcloneExe $bin1764 '1.76.4'
$asset1764 = New-ReleaseAsset 'v1.76.4' "rclone-v1.76.4-windows-$arch.zip" $bin1764
Write-ReleaseJson 'v1.76.4' @(
  @{ name = "rclone-v1.76.4-windows-$arch.zip"; digest = 'sha256:' + ('0' * 64) }
)

$bin1390 = Join-Path $work 'fake-rclone-1.39.0.exe'
New-FakeRcloneExe $bin1390 '1.39.0'
$null = New-ReleaseAsset 'v1.39.0' "rclone-v1.39.0-windows-$arch.zip" $bin1390

$brokenBin = Join-Path $work 'broken-rclone.exe'
Write-FixtureText $brokenBin 'this is not a Windows executable'
$assetBroken = New-ReleaseAsset 'v1.76.5' "rclone-v1.76.5-windows-$arch.zip" $brokenBin
Add-Sha256Sums 'v1.76.5' @($assetBroken)

# A valid Rclone binary whose PE header declares a subsystem newer than any
# current Windows release. The installer must reject it from the header
# instead of launching it (Windows 7 would block on a loader dialog).
$binNewerWindows = Join-Path $work 'fake-rclone-1.76.6.exe'
New-FakeRcloneExe $binNewerWindows '1.76.6'
Set-PeSubsystemVersion $binNewerWindows '99.0'
$assetNewerWindows = New-ReleaseAsset 'v1.76.6' "rclone-v1.76.6-windows-$arch.zip" $binNewerWindows
Add-Sha256Sums 'v1.76.6' @($assetNewerWindows)

$bin1630 = Join-Path $work 'fake-rclone-1.63.0.exe'
New-FakeRcloneExe $bin1630 '1.63.0' -LegacyCompletion
$asset1630 = New-ReleaseAsset 'v1.63.0' "rclone-v1.63.0-windows-$arch.zip" $bin1630
Add-Sha256Sums 'v1.63.0' @($asset1630)

$zipSlip = Join-Path (Join-Path (Join-Path $fixtures 'assets') 'v1.76.7') "rclone-v1.76.7-windows-$arch.zip"
New-Item -ItemType Directory -Path (Split-Path -Parent $zipSlip) -Force | Out-Null
New-ZipSlipFixture $zipSlip
Add-Sha256Sums 'v1.76.7' @($zipSlip)

$notZip = Join-Path (Join-Path (Join-Path $fixtures 'assets') 'v1.76.8') "rclone-v1.76.8-windows-$arch.zip"
Write-FixtureText $notZip 'this is not a zip archive'
Add-Sha256Sums 'v1.76.8' @($notZip)

# Proxy-only releases: these tags do not exist on the real GitHub, so a
# successful install through the loopback proxy proves the proxy was used.
$bin999 = Join-Path $work 'fake-rclone-9.9.9.exe'
New-FakeRcloneExe $bin999 '9.9.9'
$asset999 = New-ReleaseAsset 'v9.9.9' "rclone-v9.9.9-windows-$arch.zip" $bin999
Add-Sha256Sums 'v9.9.9' @($asset999)

$bin998 = Join-Path $work 'fake-rclone-9.9.8.exe'
New-FakeRcloneExe $bin998 '9.9.8'
$asset998 = New-ReleaseAsset 'v9.9.8' "rclone-v9.9.8-windows-$arch.zip" $bin998
Write-ReleaseJson 'v9.9.8' @(
  @{ name = "rclone-v9.9.8-windows-$arch.zip"; digest = 'sha256:' + (Get-Sha256Hex $asset998) }
)

# Beta channel fixtures.
$binBeta = Join-Path $work 'fake-rclone-beta.exe'
New-FakeRcloneExe $binBeta '1.77.0-beta.10940.test'
$betaZip = Join-Path $fixtures ("beta\rclone-beta-latest-windows-$arch.zip")
New-Item -ItemType Directory -Path (Split-Path -Parent $betaZip) -Force | Out-Null
$betaStage = Join-Path $work ('stage-beta-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $betaStage -Force | Out-Null
try {
  Copy-Item -LiteralPath $binBeta -Destination (Join-Path $betaStage 'rclone.exe') -Force
  New-FixtureZip $betaStage $betaZip
} finally {
  Remove-Item -LiteralPath $betaStage -Recurse -Force -ErrorAction SilentlyContinue
}
Write-FixtureText (Join-Path $fixtures 'beta\version.txt') "rclone v1.77.0-beta.10940.test`n"

# A release tag that exists but publishes no Windows archive.
$emptyRelease = Join-Path (Join-Path (Join-Path $fixtures 'assets') 'v1.76.9') 'README.txt'
Write-FixtureText $emptyRelease 'no Windows assets in this release'

# ---------------------------------------------------------------------------
# Server
# ---------------------------------------------------------------------------

try {
  $server = Start-FixtureServer -Root $fixtures -WorkDirectory $work -LatestTag 'v1.76.1'
  $baseArgs = @(
    '-RepoUrl', $server.BaseUrl,
    '-ApiBase', ($server.BaseUrl + '/api'),
    '-ReleaseBase', ($server.BaseUrl + '/releases/download'),
    '-DownloadsBase', $server.BaseUrl,
    '-BetaBase', $server.BaseUrl
  )

  $isAdmin = $false
  try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal -ArgumentList $identity
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { }

  $elevationUnavailable = (-not $isAdmin) -and (
    [Console]::IsInputRedirected -or -not [Environment]::UserInteractive -or -not [string]::IsNullOrEmpty($env:CI)
  )

  # -------------------------------------------------------------------------
  # CLI and validation
  # -------------------------------------------------------------------------

  Case 'help prints usage and exits zero' {
    $result = Invoke-Rclone @('-Help')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'install-rclone.ps1'
    Assert-Contains $result.Output '-InstallDir DIR'
    Assert-Contains $result.Output '-Beta'
  }

  Case 'rejects an invalid version' {
    $result = Invoke-Rclone @('-Version', 'abc', '-DryRun')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output "invalid Rclone version: 'abc'"
  }

  Case 'rejects -User with -System' {
    $result = Invoke-Rclone @('-User', '-System', '-DryRun')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'cannot combine -User with -System'
  }

  Case 'rejects -User with -InstallDir' {
    $result = Invoke-Rclone @('-User', '-InstallDir', (Join-Path $work 'nope'), '-DryRun')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'cannot combine -User with -InstallDir'
  }

  Case 'rejects -System with -NoElevate (canonical and deprecated alias)' {
    $result = Invoke-Rclone @('-System', '-NoEscalate', '-DryRun')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'cannot combine -System with -NoElevate'
  }

  Case 'rejects the deb, rpm, and pkg methods on Windows' {
    foreach ($method in @('deb', 'rpm', 'pkg')) {
      $result = Invoke-Rclone @('-Method', $method, '-DryRun')
      Assert-ExitCode $result 1
      Assert-Contains $result.Output 'not available on Windows'
    }
  }

  Case 'rejects POSIX elevation tools on Windows' {
    foreach ($tool in @('sudo', 'run0', 'doas', 'pfexec')) {
      $result = Invoke-Rclone @('-ElevationTool', $tool, '-DryRun')
      Assert-ExitCode $result 1
      Assert-Contains $result.Output 'is not available on Windows'
    }
  }

  Case 'rejects -ElevationTool with -NoElevate' {
    $result = Invoke-Rclone @('-ElevationTool', 'uac', '-NoElevate', '-DryRun')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'cannot combine -ElevationTool with -NoElevate'
  }

  Case 'rejects -Beta with a pinned version' {
    $result = Invoke-Rclone @('-Beta', '-Version', '1.76.1', '-DryRun')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'cannot combine -Beta with a pinned version'
  }

  Case 'rejects an unknown completion shell' {
    $result = Invoke-Rclone @('-Completions', 'bogus', '-DryRun')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output "unknown completion shell: 'bogus'"
  }

  Case 'rejects an unknown downloader' {
    $downloaderDir = New-InstallDir 'install-bad-downloader'
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $downloaderDir, '-Downloader', 'no-such-downloader', '-Yes', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output "downloader 'no-such-downloader' is not installed"
  }

  Case 'rejects -Uninstall with -PrintEnv' {
    $result = Invoke-Rclone @('-Uninstall', '-PrintEnv')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'cannot combine -Uninstall with -PrintEnv'
  }

  Case 'rejects a version with -Uninstall' {
    $result = Invoke-Rclone @('-Uninstall', '-Version', '1.76.1', '-Yes')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'version arguments are not valid with -Uninstall'
  }

  Case '-Man is rejected as an unknown parameter on Windows' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-Man', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'A parameter cannot be found that matches parameter name ''Man''.'
  }

  if ($elevationUnavailable) {
    Case 'fails -System when UAC is unavailable' {
      $result = Invoke-Rclone @('-Version', '1.76.1', '-System', '-DryRun', '-NoCompletions')
      Assert-ExitCode $result 1
      Assert-Contains $result.Output 'cannot install into'
    }
  } else {
    Skip-Case 'fails -System when UAC is unavailable' 'UAC or an elevated shell is available'
  }

  # -------------------------------------------------------------------------
  # Dry-run resolution
  # -------------------------------------------------------------------------

  Case 'resolves latest through the releases redirect' {
    $result = Invoke-Rclone @('-User', '-DryRun', '-NoCompletions')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'version=1.76.1'
    Assert-Contains $result.Output "asset=rclone-v1.76.1-windows-$arch.zip"
  }

  Case 'pins latest to v1.65.0 on legacy Windows' {
    $result = Invoke-Rclone @('-User', '-DryRun', '-NoCompletions', '-TestOs', 'legacy')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'version=1.65.0'
    Assert-Contains $result.Output 'newest release tested there, v1.65.0'
  }

  Case 'refuses an unsupported version on legacy Windows' {
    $result = Invoke-Rclone @('-Version', '1.65.1', '-User', '-DryRun', '-NoCompletions', '-TestOs', 'legacy')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'Rclone v1.65.1 is not supported'
    Assert-Contains $result.Output '-AllowUnsupported'
  }

  Case '-AllowUnsupported permits a newer version on legacy Windows' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-NoCompletions', '-TestOs', 'legacy', '-AllowUnsupported')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'version=1.76.1'
    Assert-Contains $result.Output 'expected to fail to start'
  }

  Case 'rejects -Beta on legacy Windows by default' {
    $result = Invoke-Rclone @('-Beta', '-User', '-DryRun', '-NoCompletions', '-TestOs', 'legacy')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'beta channel is not supported on Windows 7'
  }

  Case 'resolves the rolling beta build' {
    $result = Invoke-Rclone @('-Beta', '-User', '-DryRun', '-NoCompletions')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'version=1.77.0-beta.10940.test'
    Assert-Contains $result.Output "asset=rclone-beta-latest-windows-$arch.zip"
    Assert-Contains $result.Output 'beta=1'
  }

  Case 'resolves the two-component v1.40 tag for 1.40.0' {
    $result = Invoke-Rclone @('-Version', '1.40.0', '-User', '-DryRun', '-NoCompletions')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'version=1.40'
    Assert-Contains $result.Output "asset=rclone-v1.40-windows-$arch.zip"
  }

  Case 'reports a missing release asset' {
    $result = Invoke-Rclone @('-Version', '1.76.9', '-User', '-DryRun', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'no matching Rclone release asset'
  }

  Case 'reports a version that does not exist' {
    $result = Invoke-Rclone @('-Version', '9.9.7', '-User', '-DryRun', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'does not exist'
  }

  Case 'dry-run prints the completion targets and no manpage target' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-Completions', 'bash,powershell')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'completion.bash='
    Assert-Contains $result.Output 'completion.powershell='
    Assert-NotContains $result.Output 'completion.zsh='
    Assert-NotContains $result.Output 'manpages='
  }

  Case 'dry-run honors -Completions none' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-Completions', 'none')
    Assert-ExitCode $result
    Assert-NotContains $result.Output 'completion.'
  }

  Case 'dry-run prints RCLONE_VERSION, RCLONE_BIN, and RCLONE_DIR' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-PrintEnv', '-NoCompletions')
    Assert-ExitCode $result
    Assert-Match $result.StdOut '(?m)^RCLONE_VERSION=1\.76\.1\r?$'
    Assert-Match $result.StdOut '(?m)^RCLONE_BIN=.*rclone\.exe\r?$'
    Assert-Match $result.StdOut '(?m)^RCLONE_DIR=.+\r?$'
    Assert-NotContains $result.StdOut 'version='
  }

  Case 'dry-run prints only the directory with -PrintPath' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-PrintPath', '-NoCompletions')
    Assert-ExitCode $result
    $lines = @($result.StdOut -split "`r?`n" | Where-Object { $_ })
    Assert-Equal $lines.Count 1 'line count'
    Assert-Match $lines[0] 'Programs\\Rclone$'
  }

  Case 'reads RCLONE_VERSION from the environment' {
    $result = Invoke-Rclone @('-User', '-DryRun', '-NoCompletions') @{ RCLONE_VERSION = '1.64.2' }
    Assert-ExitCode $result
    Assert-Contains $result.Output 'version=1.64.2'
  }

  Case 'reads RCLONE_INSTALL_DIR from the environment' {
    $target = Join-Path $work 'env-install-dir'
    $result = Invoke-Rclone @('-Version', '1.76.1', '-DryRun', '-NoCompletions') @{ RCLONE_INSTALL_DIR = $target }
    Assert-ExitCode $result
    Assert-Contains $result.Output "install_dir=$target"
  }

  # -------------------------------------------------------------------------
  # Install
  # -------------------------------------------------------------------------

  $mainDir = New-InstallDir 'install-main'
  Case 'installs the binary and verifies the checksum' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $mainDir, '-Yes', '-Completions', 'bash,powershell')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $mainDir 'rclone.exe')
    Assert-Contains $result.Output 'checksum verification succeeded'
    Assert-Contains $result.Output 'smoke test passed'
    Assert-Contains $result.Output 'Rclone v1.76.1 installed at'
  }

  Case 'installs the completions under share and no manpage' {
    Assert-FileExists (Join-Path $mainDir 'share\bash-completion\completions\rclone')
    Assert-FileExists (Join-Path $mainDir 'share\powershell\completions\rclone.ps1')
    Assert-FileMissing (Join-Path $mainDir 'share\man\man1\rclone.1.gz')
    $ps1 = [IO.File]::ReadAllText((Join-Path $mainDir 'share\powershell\completions\rclone.ps1'))
    # Build the needle from a code point: PowerShell 5.1 reads BOM-less
    # scripts as ANSI, so a literal accented character would mojibake.
    Assert-Contains $ps1 ('caf' + [char]0x00e9)
  }

  Case 'scrubs RCLONE_VERSION from every rclone child process' {
    $dir = New-InstallDir 'install-scrubbed'
    # The fake rclone fails any invocation that inherits RCLONE_VERSION,
    # exactly like real rclone. Installing with the variable set to
    # "latest" (an invalid boolean flag value for rclone itself) and
    # generating completions must still succeed.
    $result = Invoke-Rclone @('-InstallDir', $dir, '-Yes', '-Completions', 'powershell') @{ RCLONE_VERSION = 'latest' }
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    Assert-FileExists (Join-Path $dir 'share\powershell\completions\rclone.ps1')
    Assert-NotContains $result.Output 'Invalid value when setting --version'
  }

  Case 'downloads through an explicit GitHub proxy' {
    $proxyDir = New-InstallDir 'install-proxy'
    $proxyArgs = @(
      '-RepoUrl', 'https://github.com/rclone/rclone',
      '-ApiBase', 'https://api.github.com',
      '-ReleaseBase', 'https://github.com/rclone/rclone/releases/download'
    )
    $result = Invoke-Rclone @(
      '-Version', '9.9.9', '-InstallDir', $proxyDir, '-Yes', '-NoCompletions',
      '-GitHubProxy', ($server.BaseUrl + '/proxy')
    ) @{} $proxyArgs
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $proxyDir 'rclone.exe')
    Assert-Contains $result.Output 'checksum verification succeeded'
  }

  Case 'uses the API proxy when the official API has no release' {
    $proxyDir = New-InstallDir 'install-api-proxy'
    $proxyArgs = @(
      '-RepoUrl', 'https://github.com/rclone/rclone',
      '-ApiBase', 'http://127.0.0.1:1/api',
      '-ReleaseBase', 'https://github.com/rclone/rclone/releases/download'
    )
    $result = Invoke-Rclone @(
      '-Version', '9.9.8', '-InstallDir', $proxyDir, '-Yes', '-NoCompletions',
      '-GitHubProxy', ($server.BaseUrl + '/proxy'),
      '-GitHubApiProxy', ($server.BaseUrl + '/proxy')
    ) @{} $proxyArgs
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $proxyDir 'rclone.exe')
    Assert-Contains $result.Output 'GitHub release asset digest'
  }

  Case 'does not use an automatic API proxy when a token is set' {
    $proxyDir = New-InstallDir 'install-api-proxy-token-auto'
    $proxyArgs = @(
      '-RepoUrl', 'https://github.com/rclone/rclone',
      '-ApiBase', 'http://127.0.0.1:1/api',
      '-ReleaseBase', 'https://github.com/rclone/rclone/releases/download'
    )
    $result = Invoke-Rclone @(
      '-Version', '9.9.8', '-InstallDir', $proxyDir, '-Yes', '-NoCompletions',
      '-GitHubToken', 'test-token',
      '-GitHubProxy', ($server.BaseUrl + '/proxy'),
      '-GitHubApiProxy', 'auto'
    ) @{} $proxyArgs
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $proxyDir 'rclone.exe')
    Assert-Contains $result.Output 'skipping verification'
    Assert-NotContains $result.Output 'GitHub release asset digest'
  }

  Case 'uses an explicit API proxy with a token but never forwards the token' {
    $proxyDir = New-InstallDir 'install-api-proxy-token-explicit'
    $proxyArgs = @(
      '-RepoUrl', 'https://github.com/rclone/rclone',
      '-ApiBase', 'http://127.0.0.1:1/api',
      '-ReleaseBase', 'https://github.com/rclone/rclone/releases/download'
    )
    $result = Invoke-Rclone @(
      '-Version', '9.9.8', '-InstallDir', $proxyDir, '-Yes', '-NoCompletions',
      '-GitHubToken', 'test-token',
      '-GitHubProxy', ($server.BaseUrl + '/proxy'),
      '-GitHubApiProxy', ($server.BaseUrl + '/proxy')
    ) @{} $proxyArgs
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $proxyDir 'rclone.exe')
    Assert-Contains $result.Output 'GitHub release asset digest'
    Assert-NotContains $result.Output 'a proxy received an Authorization header'
  }

  Case 'rejects a download-only service for the API proxy' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-GitHubApiProxy', 'ghfast')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output "does not proxy the GitHub API"
  }

  Case 'rejects an invalid GitHub proxy URL' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-User', '-DryRun', '-GitHubProxy', 'ftp://example.test')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'invalid GitHub proxy value'
  }

  Case 'falls back to the downloads.rclone.org mirror' {
    $mirrorDir = New-InstallDir 'install-mirror'
    $mirrorArgs = @(
      '-RepoUrl', $server.BaseUrl,
      '-ApiBase', ($server.BaseUrl + '/api'),
      '-ReleaseBase', 'http://127.0.0.1:1/releases/download',
      '-DownloadsBase', $server.BaseUrl,
      '-BetaBase', $server.BaseUrl
    )
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $mirrorDir, '-Yes', '-NoCompletions') @{} $mirrorArgs
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $mirrorDir 'rclone.exe')
  }

  Case 'installs the rolling beta build without verification' {
    $betaDir = New-InstallDir 'install-beta'
    $result = Invoke-Rclone @('-Beta', '-InstallDir', $betaDir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $betaDir 'rclone.exe')
    Assert-Contains $result.Output 'beta channel publishes no checksum file'
  }

  Case 'keeps a working install when the staged smoke test fails' {
    $dir = New-InstallDir 'install-staged-smoke'
    $good = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $good
    $result = Invoke-Rclone @('-Version', '1.76.5', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'failed to execute'
    Assert-Contains $result.Output 'existing installation was not changed'
    $version = & (Join-Path $dir 'rclone.exe') version 2>&1 | Out-String
    Assert-Contains $version 'rclone v1.76.1'
  }

  Case 'newer-Windows PE image is rejected before it runs' {
    $dir = New-InstallDir 'install-pe'
    $result = Invoke-Rclone @('-Version', '1.76.6', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'targets Windows 99.0'
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  Case 'skips an already installed version' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $mainDir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'already installed'
  }

  Case 'reinstalls with -Force' {
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $mainDir, '-Yes', '-Force', '-NoCompletions')
    Assert-ExitCode $result
    Assert-NotContains $result.Output 'already installed'
    Assert-FileExists (Join-Path $mainDir 'rclone.exe')
  }

  Case 'requires -Yes to replace another version' {
    $dir = New-InstallDir 'install-replace'
    $first = Invoke-Rclone @('-Version', '1.64.2', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $first
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'pass -Yes to replace it'
  }

  Case 'replaces another version with -Yes' {
    $dir = Join-Path $work 'install-replace'
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result
    $version = & (Join-Path $dir 'rclone.exe') version 2>&1 | Out-String
    Assert-Contains $version 'rclone v1.76.1'
  }

  Case 'skips PowerShell completion on releases without it' {
    $dir = New-InstallDir 'install-legacy-completion'
    $result = Invoke-Rclone @('-Version', '1.63.0', '-InstallDir', $dir, '-Yes', '-Completions', 'powershell')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    Assert-FileMissing (Join-Path $dir 'share\powershell\completions\rclone.ps1')
    Assert-Contains $result.Output 'no usable powershell completion file'
  }

  Case 'installs without completions' {
    $dir = New-InstallDir 'install-no-extras'
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    Assert-FileMissing (Join-Path $dir 'share\powershell\completions\rclone.ps1')
  }

  Case 'skips verification with -NoVerify' {
    $dir = New-InstallDir 'install-noverify'
    $result = Invoke-Rclone @('-Version', '1.76.2', '-InstallDir', $dir, '-Yes', '-NoVerify', '-NoCompletions')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    Assert-Contains $result.Output 'verification is disabled'
  }

  Case 'installs into a custom share directory' {
    $dir = New-InstallDir 'install-custom-share-target'
    $share = Join-Path $work 'custom-share-target'
    if (Test-Path -LiteralPath $share) { Remove-Item -LiteralPath $share -Recurse -Force }
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-ShareDir', $share, '-Yes', '-Completions', 'bash')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $share 'bash-completion\completions\rclone')
  }

  Case 'installs into a path with spaces and Unicode characters' {
    $name = 'install spasi ' + [char]0x00e4 + [char]0x00f6 + [char]0x00fc + ' ' + [char]0x4e2d + [char]0x6587
    $dir = Join-Path $work $name
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    $version = & (Join-Path $dir 'rclone.exe') version 2>&1 | Out-String
    Assert-Contains $version 'rclone v1.76.1'
    $remove = Invoke-Rclone @('-Uninstall', '-InstallDir', $dir, '-Yes', '-NoPath')
    Assert-ExitCode $remove
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  Case 'falls back to the GitHub digest when SHA256SUMS is missing' {
    $dir = New-InstallDir 'install-digest'
    $result = Invoke-Rclone @('-Version', '1.76.3', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    Assert-Contains $result.Output 'GitHub release asset digest'
  }

  Case 'installs a pre-SHA256SUMS release with a warning' {
    $dir = New-InstallDir 'install-old'
    $result = Invoke-Rclone @('-Version', '1.39.0', '-InstallDir', $dir, '-Yes', '-NoCompletions', '-GitHubApiProxy', 'off')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    Assert-Contains $result.Output 'predates SHA256SUMS'
  }

  Case 'aborts on a checksum mismatch' {
    $dir = New-InstallDir 'install-checksum-mismatch'
    $result = Invoke-Rclone @('-Version', '1.76.2', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'checksum mismatch'
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  Case 'aborts on a digest mismatch' {
    $dir = New-InstallDir 'install-digest-mismatch'
    $result = Invoke-Rclone @('-Version', '1.76.4', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'SHA-256 mismatch'
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  Case 'refuses a zip-slip archive entry' {
    $dir = New-InstallDir 'install-zip-slip'
    $result = Invoke-Rclone @('-Version', '1.76.7', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'failed to extract'
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  Case 'retries a transient 500 response' {
    $dir = New-InstallDir 'install-flaky'
    $flakyArgs = @(
      '-RepoUrl', $server.BaseUrl,
      '-ApiBase', ($server.BaseUrl + '/api'),
      '-ReleaseBase', ($server.BaseUrl + '/flaky-zip/500/1/releases/download'),
      '-DownloadsBase', 'http://127.0.0.1:1',
      '-BetaBase', $server.BaseUrl
    )
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions') @{} $flakyArgs
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $dir 'rclone.exe')
  }

  Case 'gives up after two failed download attempts' {
    $dir = New-InstallDir 'install-flaky-fail'
    $flakyArgs = @(
      '-RepoUrl', $server.BaseUrl,
      '-ApiBase', ($server.BaseUrl + '/api'),
      '-ReleaseBase', ($server.BaseUrl + '/flaky-zip/500/9/releases/download'),
      '-DownloadsBase', 'http://127.0.0.1:1',
      '-BetaBase', $server.BaseUrl
    )
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions') @{} $flakyArgs
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'failed to download'
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  Case 'warns when a .zip download is not a zip and aborts on extraction' {
    $dir = New-InstallDir 'install-not-zip'
    $result = Invoke-Rclone @('-Version', '1.76.8', '-InstallDir', $dir, '-Yes', '-NoCompletions')
    Assert-ExitCode $result 1
    Assert-Contains $result.Output 'does not look like a zip archive'
    Assert-Contains $result.Output 'failed to extract'
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  Case 'writes GITHUB_OUTPUT and GITHUB_PATH' {
    $ciDir = New-InstallDir 'install-ci'
    $outputFile = Join-Path $work 'github-output.txt'
    $pathFile = Join-Path $work 'github-path.txt'
    Remove-Item -LiteralPath $outputFile, $pathFile -Force -ErrorAction SilentlyContinue
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $ciDir, '-Yes', '-NoCompletions') @{
      RCLONE_NO_PATH = '0'
      GITHUB_OUTPUT = $outputFile
      GITHUB_PATH = $pathFile
    }
    Assert-ExitCode $result
    Assert-FileExists $outputFile
    Assert-FileExists $pathFile
    $output = [IO.File]::ReadAllText($outputFile)
    Assert-Contains $output 'rclone-version=1.76.1'
    Assert-Contains $output 'rclone-path='
    $pathText = [IO.File]::ReadAllText($pathFile)
    Assert-Contains $pathText $ciDir
  }

  Case '-PrintEnv without -DryRun installs fully and writes GitHub outputs' {
    $dir = New-InstallDir 'install-printenv'
    $outputFile = Join-Path $work 'github-output-printenv.txt'
    Remove-Item -LiteralPath $outputFile -Force -ErrorAction SilentlyContinue
    $savedPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    try {
      $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions', '-PrintEnv') @{
        GITHUB_OUTPUT = $outputFile
      }
      Assert-ExitCode $result
      Assert-FileExists (Join-Path $dir 'rclone.exe')
      Assert-Match $result.StdOut '(?m)^RCLONE_VERSION=1\.76\.1\r?$'
      Assert-FileExists $outputFile
      Assert-Contains ([IO.File]::ReadAllText($outputFile)) 'rclone-version=1.76.1'
      Assert-False (Test-UserPathEntry $dir) 'print mode must skip the persistent PATH update'
    } finally {
      [Environment]::SetEnvironmentVariable('Path', $savedPath, 'User')
    }
  }

  # -------------------------------------------------------------------------
  # PATH handling
  # -------------------------------------------------------------------------

  Case 'dry-run reports the PATH scope' {
    $dir = New-InstallDir 'install-path-scope'
    $result = Invoke-Rclone -Arguments @('-Version', '1.76.1', '-InstallDir', $dir, '-DryRun', '-PathScope', 'Process') -Environment @{ RCLONE_NO_PATH = '0' }
    Assert-ExitCode $result
    Assert-Contains $result.Output 'path_scope=Process'
  }

  Case 'dry-run with -NoPath disables the PATH update' {
    $dir = New-InstallDir 'install-path-nopath'
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-DryRun', '-NoPath')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'path_update=disabled'
  }

  Case '-NoPath suppresses GITHUB_PATH' {
    $dir = New-InstallDir 'install-path-gha-nopath'
    $pathFile = Join-Path $work 'github-path-nopath.txt'
    Remove-Item -LiteralPath $pathFile -Force -ErrorAction SilentlyContinue
    $result = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions', '-NoPath') @{ GITHUB_PATH = $pathFile }
    Assert-ExitCode $result
    if (Test-Path -LiteralPath $pathFile) {
      Assert-NotContains ([IO.File]::ReadAllText($pathFile)) $dir
    }
  }

  Case 'install adds the PATH entry and uninstall removes it' {
    $dir = New-InstallDir 'install-path-entry'
    $savedPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    try {
      $install = Invoke-Rclone -Arguments @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions', '-PathScope', 'User') -Environment @{ RCLONE_NO_PATH = '0' }
      Assert-ExitCode $install
      Assert-Contains $install.Output "added $dir to the User PATH"
      Assert-True (Test-UserPathEntry $dir) "expected the User PATH to contain $dir"

      $remove = Invoke-Rclone -Arguments @('-Uninstall', '-InstallDir', $dir, '-Yes', '-NoCompletions', '-PathScope', 'User') -Environment @{ RCLONE_NO_PATH = '0' }
      Assert-ExitCode $remove
      Assert-Contains $remove.Output "removed $dir from the User PATH"
      Assert-False (Test-UserPathEntry $dir) "expected the User PATH to not contain $dir"
      Assert-FileMissing (Join-Path $dir 'rclone.exe')

      $reinstall = Invoke-Rclone -Arguments @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions', '-PathScope', 'User') -Environment @{ RCLONE_NO_PATH = '0' }
      Assert-ExitCode $reinstall
      Assert-Contains $reinstall.Output "added $dir to the User PATH"
      Assert-NotContains $reinstall.Output 'already on the User PATH'

      $again = Invoke-Rclone -Arguments @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoCompletions', '-PathScope', 'User') -Environment @{ RCLONE_NO_PATH = '0' }
      Assert-ExitCode $again
      Assert-Contains $again.Output "already on the User PATH"
    } finally {
      [Environment]::SetEnvironmentVariable('Path', $savedPath, 'User')
    }
  }

  # -------------------------------------------------------------------------
  # In-memory execution and elevation
  # -------------------------------------------------------------------------

  Case 'in-memory dry-run keeps the host alive' {
    $result = Invoke-RcloneInMemory @('-User', '-DryRun', '-Version', '1.76.1', '-NoCompletions')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'version=1.76.1'
    Assert-Contains $result.Output 'IN-MEMORY-SENTINEL'
  }

  Case 'in-memory elevation helper installs and uninstalls without UAC' {
    $dir = New-InstallDir 'install-inmemory-elevation'
    $install = Invoke-RcloneInMemory @('-Version', '1.76.1', '-InstallDir', $dir, '-Yes', '-NoPath', '-TestElevation')
    Assert-ExitCode $install
    Assert-Contains $install.Output 'IN-MEMORY-SENTINEL'
    Assert-Contains $install.Output 'test elevation mode'
    Assert-FileExists (Join-Path $dir 'rclone.exe')
    Assert-NotContains $install.Output "-File ''"
    Assert-NotContains $install.Output 'The path is empty'
    Assert-NotContains $install.Output 'the privileged write failed'

    $remove = Invoke-RcloneInMemory @('-Uninstall', '-InstallDir', $dir, '-Yes', '-NoPath', '-TestElevation')
    Assert-ExitCode $remove
    Assert-Contains $remove.Output 'IN-MEMORY-SENTINEL'
    Assert-Contains $remove.Output 'test elevation mode'
    Assert-FileMissing (Join-Path $dir 'rclone.exe')
  }

  # -------------------------------------------------------------------------
  # Uninstall
  # -------------------------------------------------------------------------

  # A legacy manpage from another install must still be cleaned up.
  $legacyManDir = New-Item -ItemType Directory -Path (Join-Path $mainDir 'share\man\man1') -Force
  [IO.File]::WriteAllText((Join-Path $legacyManDir.FullName 'rclone.1.gz'), 'legacy')

  Case 'uninstall dry-run lists the files' {
    $result = Invoke-Rclone @('-Uninstall', '-InstallDir', $mainDir, '-DryRun', '-Yes')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'uninstall=1'
    Assert-Contains $result.Output "remove=$(Join-Path $mainDir 'rclone.exe')"
    $man = Join-Path $mainDir 'share\man\man1\rclone.1.gz'
    $completion = Join-Path $mainDir 'share\powershell\completions\rclone.ps1'
    Assert-Contains $result.Output "remove=$man"
    Assert-Contains $result.Output "remove=$completion"
    Assert-True ($result.Output.IndexOf("remove=$man") -lt $result.Output.IndexOf("remove=$(Join-Path $mainDir 'rclone.exe')")) 'expected the legacy manpage before the binary'
    Assert-True ($result.Output.IndexOf("remove=$completion") -lt $result.Output.IndexOf("remove=$(Join-Path $mainDir 'rclone.exe')")) 'expected the completions before the binary'
    Assert-Contains $result.Output "remove_empty=$(Join-Path $mainDir 'share\powershell\completions')"
  }

  Case 'uninstall removes the binary, extras, legacy manpage, and empty directories' {
    $result = Invoke-Rclone @('-Uninstall', '-InstallDir', $mainDir, '-Yes')
    Assert-ExitCode $result
    Assert-FileMissing (Join-Path $mainDir 'rclone.exe')
    Assert-FileMissing (Join-Path $mainDir 'share\man\man1\rclone.1.gz')
    Assert-FileMissing (Join-Path $mainDir 'share\powershell\completions\rclone.ps1')
    Assert-FileMissing $mainDir
    Assert-Contains $result.Output 'Rclone removed from'
    Assert-Contains $result.Output "removed the empty $mainDir directory"
  }

  Case 'uninstall is a no-op when nothing is installed' {
    $empty = New-InstallDir 'install-empty'
    $result = Invoke-Rclone @('-Uninstall', '-InstallDir', $empty, '-Yes')
    Assert-ExitCode $result
    Assert-Contains $result.Output 'nothing to remove'
  }

  Case 'uninstall honors a custom share directory' {
    $target = Join-Path $work 'install-custom-share-target'
    $share = Join-Path $work 'custom-share-target'
    $result = Invoke-Rclone @('-Uninstall', '-InstallDir', $target, '-ShareDir', $share, '-Yes')
    Assert-ExitCode $result
    Assert-FileMissing (Join-Path $target 'rclone.exe')
    Assert-FileMissing (Join-Path $share 'bash-completion\completions\rclone')
    Assert-FileMissing $target
    Assert-FileMissing $share
  }

  Case 'uninstall removes empty installer directories left behind' {
    $leftover = New-InstallDir 'install-empty-leftover'
    New-Item -ItemType Directory -Path (Join-Path $leftover 'share\powershell\completions') -Force | Out-Null
    $result = Invoke-Rclone @('-Uninstall', '-InstallDir', $leftover, '-Yes')
    Assert-ExitCode $result
    Assert-FileMissing $leftover
    Assert-Contains $result.Output 'removed the empty installer directories'
  }

  Case 'uninstall keeps directories that contain unrelated files' {
    $keep = New-InstallDir 'install-unrelated'
    New-Item -ItemType Directory -Path $keep -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $keep 'notes.txt') -Value 'keep'
    $result = Invoke-Rclone @('-Uninstall', '-InstallDir', $keep, '-Yes')
    Assert-ExitCode $result
    Assert-FileExists (Join-Path $keep 'notes.txt')
    Assert-Contains $result.Output 'nothing to remove'
  }

  Case 'uninstall with -NoCompletions keeps the completions' {
    $keepDir = New-InstallDir 'install-keep-completions'
    $install = Invoke-Rclone @('-Version', '1.76.1', '-InstallDir', $keepDir, '-Yes', '-Completions', 'bash')
    Assert-ExitCode $install
    $completion = Join-Path $keepDir 'share\bash-completion\completions\rclone'
    Assert-FileExists $completion
    $remove = Invoke-Rclone @('-Uninstall', '-InstallDir', $keepDir, '-Yes', '-NoCompletions')
    Assert-ExitCode $remove
    Assert-FileMissing (Join-Path $keepDir 'rclone.exe')
    Assert-FileExists $completion
  }
} finally {
  Stop-FixtureServer $server
  if (-not $Keep) {
    Remove-TestWorkspace $work
  } else {
    Write-Host "kept workspace: $work"
  }
}

Exit-TestRun 'install-rclone.ps1'
