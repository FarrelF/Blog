<#
.SYNOPSIS
  Install, update, or remove the Dart Sass CLI on Windows.

.DESCRIPTION
  Standalone PowerShell installer for the official Dart Sass release archives.
  It is the Windows counterpart of scripts/install-dart-sass.sh and needs no
  Git Bash, MSYS, Cygwin, 7-Zip, or repository checkout.

  The script targets Windows PowerShell 5.1 (the baseline) and PowerShell 7.x.
  It installs into %ProgramFiles%\Dart Sass when that directory is writable or
  can be reached through one UAC prompt, and otherwise into
  %LOCALAPPDATA%\Programs\Dart Sass. An explicit -InstallDir is never replaced
  silently.

  Downloads are verified against the SHA-256 digest that GitHub publishes for
  the release asset (Dart Sass 1.89.1 and newer). The Windows 7-tested 1.77.1
  archive predates that field, so its official SHA-256 is embedded in this
  script for each published Windows architecture. A mismatch aborts before
  extraction. The staged sass.bat is smoke tested on this OS before it replaces
  an existing install.

.PARAMETER Version
  Dart Sass version, with or without the "v" prefix. Default: latest
  (or $env:DART_SASS_VERSION).

.PARAMETER InstallDir
  Directory that receives sass.bat, sass, and src\. Default: Program Files or
  %LOCALAPPDATA%. $env:DART_SASS_INSTALL_DIR is the environment equivalent.

.PARAMETER NoEscalate
  Never request UAC; install into a writable user directory instead.

.PARAMETER System
  Require a system-wide install. Fails when Program Files cannot be written
  and UAC is unavailable or declined.

.PARAMETER User
  Install into %LOCALAPPDATA%\Programs\Dart Sass and never request UAC.
  Cannot be combined with -System, -InstallDir, or -Escalate.

.PARAMETER Escalate
  Require a system-wide install through UAC and fail instead of falling back
  to the user directory (DART_SASS_ESCALATE=always).

.PARAMETER Libc
  Only "auto" is valid on Windows. The other POSIX values are rejected with an
  explanation.

.PARAMETER Verify
  Verify the SHA-256 digest (default).

.PARAMETER NoVerify
  Skip SHA-256 digest verification. The smoke test still runs.

.PARAMETER AllowUnsupported
  On Windows 7 (and other pre-Windows 10 releases), allow an explicit Dart Sass
  version newer than the newest one tested there. Without this switch the
  installer pins "latest" to 1.77.1 and refuses a newer explicit version. The
  staged binary is still smoke tested, so an incompatible build cannot replace
  a working installation.

.PARAMETER Force
  Reinstall even when the requested version is already installed.

.PARAMETER NoForce
  Disable a force request inherited from $env:DART_SASS_FORCE.

.PARAMETER Yes
  Replace an installed version or remove it without asking for confirmation.
  $env:DART_SASS_YES is the environment equivalent.

.PARAMETER Uninstall
  Remove the Dart Sass files installed by this script (sass, sass.bat, src\,
  .dart-sass, and the package-manager marker), then remove the install
  directory when it becomes empty. Use -InstallDir or -User to select the
  location; -DryRun lists the files without removing them.

.PARAMETER DryRun
  Resolve and print what would be installed without downloading, writing, or
  requesting UAC. Version and asset resolution still uses read-only HTTP
  requests, matching the POSIX installer.

.PARAMETER PrintEnv
  Print DART_SASS_VERSION, DART_SASS_BIN, and DART_SASS_DIR.

.PARAMETER PrintPath
  Print only the install directory, for PATH.

.PARAMETER NoPath
  Do not add the install directory to PATH (persistent, or $env:GITHUB_PATH in
  GitHub Actions). A manual snippet is printed instead. $env:DART_SASS_NO_PATH
  is the environment equivalent.

.PARAMETER Quiet
  Suppress progress notes. Warnings still print.

.PARAMETER Downloader
  auto (default), httpclient, curl, aria2, wget, axel, or mwget. The native
  HttpClient downloader is used unless another one is requested and available.

.PARAMETER DownloaderArgs
  Extra arguments for an external downloader. Prefer an array:
  -DownloaderArgs '-x','16'. $env:DOWNLOADER_ARGS is split on whitespace.

.PARAMETER GitHubToken
  GitHub API token for latest/digest lookups. $env:GITHUB_TOKEN is used when
  this parameter is omitted. The token is never written to logs, passed to a
  proxy, or passed to an elevated child process.

.PARAMETER GitHubProxy
  Release download proxy: auto (default), off, a known service name, or an
  https:// base URL. auto tries GitHub directly first and falls back to the
  built-in proxy list when a download fails. An explicit service or URL is
  tried first. $env:DART_SASS_GITHUB_PROXY is the environment equivalent.

.PARAMETER GitHubApiProxy
  GitHub API proxy: auto (default), off, an API-capable service name, or an
  https:// base URL. The official API is always tried first. With
  $env:GITHUB_TOKEN set, auto does not use an API proxy at all; an explicit
  proxy is then used only after the official API fails. The token is never sent
  to a proxy. $env:DART_SASS_GITHUB_API_PROXY is the environment equivalent.

.PARAMETER Help
  Show the full usage text.

.EXAMPLE
  .\install-dart-sass.ps1

.EXAMPLE
  .\install-dart-sass.ps1 -Version 1.108.2 -User

.EXAMPLE
  .\install-dart-sass.ps1 -Uninstall -DryRun -User

.NOTES
  Exit status: 0 on success, 1 on error. A declined UAC prompt or a cancelled
  update exits 0 when a usable user directory remains.

  The script supports in-memory execution (irm ... | iex, Invoke-Expression,
  and [scriptblock]::Create). The elevated helper is generated in the temp
  directory, so it does not rely on $PSCommandPath, and the script does not
  call exit in that mode, which would close the user's PowerShell window.

  Windows 7 is best effort: Dart Sass 1.77.1 is the newest release tested
  there; 1.77.2 and newer fail to start because their Dart SDK 3.4 runtime
  requires Windows 10 or newer. On pre-Windows 10 systems the installer pins
  "latest" to 1.77.1 and refuses a newer explicit version unless
  -AllowUnsupported is passed. The staged binary is smoke tested before an
  existing installation is replaced.
#>
[CmdletBinding()]
param(
  [Parameter(Position = 0)]
  [string]$Version = '',

  [string]$InstallDir = '',

  [switch]$NoEscalate,
  [switch]$System,
  [switch]$User,
  [switch]$Escalate,

  [string]$Libc = '',

  [switch]$Verify,
  [switch]$NoVerify,
  [switch]$AllowUnsupported,
  [switch]$Force,
  [switch]$NoForce,
  [switch]$Yes,
  [switch]$Uninstall,
  [switch]$DryRun,
  [switch]$PrintEnv,
  [switch]$PrintPath,
  [switch]$NoPath,
  [switch]$Quiet,

  [string]$Downloader = '',
  [string[]]$DownloaderArgs = @(),
  [string]$GitHubToken = '',
  [string]$GitHubProxy = '',
  [string]$GitHubApiProxy = '',

  [switch]$Help,

  # Internal hooks used by the elevated write helper and the test harness.
  [Parameter(DontShow = $true)][string]$ElevatedManifest = '',
  [Parameter(DontShow = $true)][string]$ElevatedResult = '',
  [Parameter(DontShow = $true)][switch]$TestElevation,
  [Parameter(DontShow = $true)][string]$PromptResponse = '',
  [Parameter(DontShow = $true)][string]$PathScope = '',
  [Parameter(DontShow = $true)][string]$RepoUrl = '',
  [Parameter(DontShow = $true)][string]$ApiBase = '',
  [Parameter(DontShow = $true)][string]$ReleaseBase = '',
  [Parameter(DontShow = $true)][ValidateSet('auto', 'legacy', 'modern')][string]$TestOs = 'auto'
)

$ErrorActionPreference = 'Stop'

$script:ToolName = 'dart-sass'
$script:DisplayName = 'Dart Sass'
$script:Repo = 'sass/dart-sass'
$script:RepoUrl = if ($RepoUrl) { $RepoUrl.TrimEnd('/') } else { 'https://github.com/sass/dart-sass' }
$script:ApiBase = if ($ApiBase) { $ApiBase.TrimEnd('/') } else { 'https://api.github.com' }
$script:ReleaseBase = if ($ReleaseBase) { $ReleaseBase.TrimEnd('/') } else { "$script:RepoUrl/releases/download" }

# Environment-derived options are resolved by Initialize-Options, which runs
# from Invoke-Main after the helper functions below have been defined.
$script:VerifyFile = $true
$script:ForceInstall = $false
$script:AssumeYes = $Yes.IsPresent
$script:DownloaderArgs = @($DownloaderArgs)
$script:QuietMode = $Quiet.IsPresent
$script:WorkDir = ''
$script:SystemOnly = $System.IsPresent
$script:UserOnly = $User.IsPresent
$script:NeedsElevation = $false
$script:TestElevationMode = $false
$script:ResolvedVersion = ''
$script:ResolvedAsset = ''
$script:DownloadProxyPlan = $null
$script:ApiProxyPlan = $null
$script:ActiveDownloadBase = ''
$script:LastUrlStatus = ''
$script:CrossArch = $false
$script:StageDir = ''
$script:PrintEnvMode = $false
$script:PrintPathMode = $false
$script:NoPathMode = $false
$script:PathScopeOverride = ''
$script:DryRunMode = $false
$script:NoEscalateMode = $false
$script:InstallDirArg = ''
$script:EscalateMode = 'auto'
$script:LibcArg = 'auto'
$script:DownloaderName = 'auto'
$script:InstallDirExplicit = $false
$script:VersionExplicit = $false
$script:AllowUnsupported = $AllowUnsupported.IsPresent
$script:LegacyWindows = $false
$script:LegacyWindowsLastSupported = '1.77.1'
$script:LegacyWindowsFirstUnsupported = '1.77.2'

# GitHub started publishing release-asset digests after Dart Sass 1.77.1, and
# the project publishes no checksum file. Embed the official archive hashes for
# the newest release tested on Windows 7 so the pinned legacy install is still
# verified when the API is unavailable (or has no digest for this release).
$script:KnownAssetDigests = @{
  'dart-sass-1.77.1-windows-x64.zip' = '60c11d4d7600d2b074e3e17f20a2b1db5ca99c006bd64444e02f902a127bc49a'
  'dart-sass-1.77.1-windows-ia32.zip' = '6ecc15ad9901770b6f40576698aa7f8b9781f6f588f15a535ebce1a8ff9fc9fb'
  'dart-sass-1.77.1-windows-arm64.zip' = 'da8a307b6c338328f3dea6fa8a26251a06bf35ed88494551ee9497e6828e9ddd'
}

$script:Usage = @'
install-dart-sass.ps1 -- install the Dart Sass CLI on Windows.

Usage:
  .\install-dart-sass.ps1 [options] [version]

Options:
  -Version VERSION       Dart Sass version, with or without the "v" prefix.
                         Default: latest (or $env:DART_SASS_VERSION).
  -InstallDir DIR        Directory that receives sass.bat, sass, and src\.
                         Default: Program Files\Dart Sass when writable or
                         reachable through one UAC prompt, otherwise
                         %LOCALAPPDATA%\Programs\Dart Sass.
                         $env:DART_SASS_INSTALL_DIR is the environment
                         equivalent. An explicit directory is never silently
                         replaced when it cannot be written.
  -NoEscalate            Never request UAC; install into a writable user
                         directory instead.
  -System                Require a system-wide install; fail when Program Files
                         cannot be written and UAC is unavailable or declined.
  -User                  Install into %LOCALAPPDATA%\Programs\Dart Sass and
                         never request UAC. Cannot be combined with -System,
                         -InstallDir, or -Escalate.
  -Escalate              Require a system-wide install through UAC and fail
                         instead of falling back to the user directory.
  -Libc LIBC             Only "auto" is valid on Windows.
  -NoVerify              Skip SHA-256 digest verification. The smoke test
                         still runs.
  -AllowUnsupported      On Windows 7 (and other pre-Windows 10 releases),
                         allow an explicit version newer than 1.77.1, the
                         newest release tested there. Without this switch,
                         "latest" is pinned to 1.77.1.
  -Force                 Reinstall even when the version matches.
  -Yes                   Replace an installed version or remove it without
                         asking for confirmation. $env:DART_SASS_YES is the
                         environment equivalent.
  -Uninstall             Remove the files installed by this script, then the
                         install directory when it becomes empty. Use
                         -InstallDir or -User to select the location;
                         -DryRun lists the files without removing them.
  -DryRun                Resolve and print what would be installed without
                         downloading, writing, or requesting UAC.
  -PrintEnv              Print DART_SASS_VERSION, DART_SASS_BIN, and
                         DART_SASS_DIR.
  -PrintPath             Print only the install directory (for PATH).
  -NoPath                Do not add the install directory to PATH (persistent,
                         or $env:GITHUB_PATH in GitHub Actions); print a manual
                         snippet instead. $env:DART_SASS_NO_PATH is the
                         environment equivalent.
  -Quiet                 Suppress progress notes (warnings still print).
  -Downloader NAME       auto, httpclient, curl, aria2, wget, axel, or mwget.
  -DownloaderArgs ARGS   Extra arguments for an external downloader. Prefer an
                         array; $env:DOWNLOADER_ARGS is split on whitespace.
  -GitHubToken TOKEN     GitHub API token for latest/digest lookups. Prefer
                         $env:GITHUB_TOKEN so the token is not in the command
                         line. The token is never sent to a proxy.
  -GitHubProxy VALUE     Release download proxy: auto (default), off, a known
                         service name, or an https:// base URL. auto tries
                         GitHub directly first, then the built-in list.
  -GitHubApiProxy VALUE  GitHub API proxy: auto (default), off, an
                         API-capable service name, or an https:// base URL.
                         The official API is always tried first, and auto
                         never uses a proxy when GITHUB_TOKEN is set.
  Proxy services: gh-proxy, gh-proxy-org, gh-proxy-cc, nxnow, cnxiaobai,
  yylx, jiashu, dpik, and geekertao-file proxy the API; ghfast, chjina,
  monlor, fastgit, ghproxy-net, xzhouqd, mlmle, and boringhex are download
  only. Any service name may also be given as an https:// base URL.
  -Help                  Show this help.

Environment:
  DART_SASS_ESCALATE (auto|never|always), DART_SASS_VERSION,
  DART_SASS_INSTALL_DIR, DART_SASS_LIBC, DART_SASS_VERIFY, DART_SASS_FORCE,
  DART_SASS_YES, DART_SASS_NO_PATH, GITHUB_TOKEN, DART_SASS_GITHUB_PROXY,
  DART_SASS_GITHUB_API_PROXY, DOWNLOADER, DOWNLOADER_ARGS.

Windows notes:
  The archive is extracted into the install directory as-is (sass.bat and
  src\), and a POSIX "sass" wrapper is written beside it for Git Bash/MSYS.
  Hugo resolves sass.bat through PATHEXT. No 7-Zip is required.

  The install directory is appended to the persistent machine PATH for a
  system-wide install, or to the persistent user PATH otherwise (idempotent;
  no duplicates). -NoPath prints a manual snippet instead. In GitHub Actions
  the script appends to $env:GITHUB_PATH instead of the persistent PATH, and
  writes dart-sass-style step outputs to $env:GITHUB_OUTPUT.

  When Program Files is used, a single UAC prompt elevates only the file copy;
  downloading, verification, and extraction stay in the non-elevated parent.
  Declining UAC falls back to the user directory unless -System or -Escalate
  was requested.

  When the script is piped to Invoke-Expression (irm ... | iex), the elevated
  helper is generated in the temp directory and launched through
  -EncodedCommand, so it does not depend on $PSCommandPath. The script also
  avoids exit in that mode, so the PowerShell window stays open.

  Windows 7 is best effort: Dart Sass 1.77.1 is the newest release tested
  there; 1.77.2 and newer fail to start because the Dart SDK 3.4 runtime no
  longer works on Windows 7. The installer pins "latest" to 1.77.1 on
  pre-Windows 10 systems instead of downloading a release that cannot run.
  Pass -AllowUnsupported to try a newer explicit version; the staged binary is
  smoke tested before an existing installation is replaced.

Exit status: 0 on success, 1 on error.
'@

# ---------------------------------------------------------------------------
# Logging and small helpers
# ---------------------------------------------------------------------------

function Get-EnvValue {
  param([string]$Name, [string]$Default)
  $value = [Environment]::GetEnvironmentVariable($Name)
  if ([string]::IsNullOrEmpty($value)) { return $Default }
  return $value
}

# ---------------------------------------------------------------------------
# GitHub proxies
# ---------------------------------------------------------------------------
# Public GitHub proxies are prefix services: a GitHub URL is appended to the
# service base. Only API-capable services may be selected for -GitHubApiProxy.
# The token is never forwarded to any of them; see Get-GitHubApiCandidates.
$script:GitHubProxyServices = [ordered]@{
  'gh-proxy'       = @{ Base = 'https://gh-proxy.com'; Api = $true }
  'gh-proxy-org'   = @{ Base = 'https://gh-proxy.org'; Api = $true }
  'gh-proxy-cc'    = @{ Base = 'https://gh-proxy.cc'; Api = $true }
  'nxnow'          = @{ Base = 'https://gh.nxnow.top'; Api = $true }
  'cnxiaobai'      = @{ Base = 'https://github.cnxiaobai.com'; Api = $true }
  'yylx'           = @{ Base = 'https://git.yylx.win'; Api = $true }
  'jiashu'         = @{ Base = 'https://jiashu.1win.eu.org'; Api = $true }
  'dpik'           = @{ Base = 'https://gh.dpik.top'; Api = $true }
  'geekertao-file' = @{ Base = 'https://ghfile.geekertao.top'; Api = $true }
  'ghfast'         = @{ Base = 'https://ghfast.top'; Api = $false }
  'chjina'         = @{ Base = 'https://gh.chjina.com'; Api = $false }
  'monlor'         = @{ Base = 'https://gh.monlor.com'; Api = $false }
  'fastgit'        = @{ Base = 'https://fastgit.cc'; Api = $false }
  'ghproxy-net'    = @{ Base = 'https://ghproxy.net'; Api = $false }
  'xzhouqd'        = @{ Base = 'https://ghproxy.xzhouqd.com'; Api = $false }
  'mlmle'          = @{ Base = 'https://github.mlmle.cn'; Api = $false }
  'boringhex'      = @{ Base = 'https://github.boringhex.top'; Api = $false }
}

# Fallback order for "auto". The API list only contains services that proxy
# the GitHub API; the download list may use download-only services.
$script:DefaultApiProxies = @('gh-proxy', 'gh-proxy-org', 'nxnow', 'cnxiaobai', 'jiashu', 'yylx')
$script:DefaultDownloadProxies = @('gh-proxy', 'ghfast', 'chjina', 'monlor', 'fastgit', 'dpik', 'nxnow', 'ghproxy-net')

function Test-GitHubProxyUrl {
  param([string]$Value)
  $uri = $null
  if (-not [Uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri)) { return $false }
  if (-not [string]::IsNullOrEmpty($uri.UserInfo)) { return $false }
  if (-not [string]::IsNullOrEmpty($uri.Query) -or -not [string]::IsNullOrEmpty($uri.Fragment)) { return $false }
  if ($uri.Scheme -eq 'https') { return $true }
  # Plain HTTP is accepted only for a loopback test server, never for a public
  # proxy that could expose or modify the download in transit.
  if ($uri.Scheme -eq 'http' -and $uri.IsLoopback) { return $true }
  return $false
}

function Resolve-GitHubProxyPlan {
  param([string]$Value, [bool]$ForApi)

  $value = $Value
  if ([string]::IsNullOrEmpty($value)) { $value = 'auto' }
  $key = $value.Trim().ToLowerInvariant()
  switch ($key) {
    '' { $key = 'auto' }
    'none' { $key = 'off' }
    'direct' { $key = 'off' }
    'false' { $key = 'off' }
    '0' { $key = 'off' }
    'ghproxy' { $key = 'gh-proxy' }
    'gh-proxy.com' { $key = 'gh-proxy' }
    'ghproxy.com' { $key = 'gh-proxy' }
    'gh-proxy.org' { $key = 'gh-proxy-org' }
    'gh-proxy.cc' { $key = 'gh-proxy-cc' }
    'gh.nxnow.top' { $key = 'nxnow' }
    'github.cnxiaobai.com' { $key = 'cnxiaobai' }
    'git.yylx.win' { $key = 'yylx' }
    'jiashu.1win.eu.org' { $key = 'jiashu' }
    'geekertao' { $key = 'dpik' }
    'geekertao.top' { $key = 'dpik' }
    'gh.dpik.top' { $key = 'dpik' }
    'ghfile.geekertao.top' { $key = 'geekertao-file' }
    'ghfast.top' { $key = 'ghfast' }
    'gh.chjina.com' { $key = 'chjina' }
    'gh.monlor.com' { $key = 'monlor' }
    'fastgit.cc' { $key = 'fastgit' }
    'ghproxy.net' { $key = 'ghproxy-net' }
    'ghproxy.xzhouqd.com' { $key = 'xzhouqd' }
    'github.mlmle.cn' { $key = 'mlmle' }
    'github.boringhex.top' { $key = 'boringhex' }
  }

  if ($key -eq 'auto') {
    $names = if ($ForApi) { $script:DefaultApiProxies } else { $script:DefaultDownloadProxies }
    $bases = @()
    foreach ($name in $names) {
      $service = $script:GitHubProxyServices[$name]
      if ($null -ne $service -and (-not $ForApi -or $service.Api)) {
        $bases += $service.Base
      }
    }
    return @{ Mode = 'auto'; Bases = $bases }
  }
  if ($key -eq 'off') {
    return @{ Mode = 'off'; Bases = @() }
  }

  $service = $script:GitHubProxyServices[$key]
  if ($null -ne $service) {
    if ($ForApi -and -not $service.Api) {
      throw "the '$key' GitHub proxy does not proxy the GitHub API. Choose an API-capable service (gh-proxy, gh-proxy-org, gh-proxy-cc, nxnow, cnxiaobai, yylx, jiashu, dpik, or geekertao-file) or pass an https:// API proxy URL."
    }
    return @{ Mode = 'explicit'; Bases = @($service.Base) }
  }

  if (-not (Test-GitHubProxyUrl $value)) {
    throw "invalid GitHub proxy value: '$value' (use auto, off, a known service name, or an https:// base URL; http:// is accepted only for loopback test servers)"
  }
  return @{ Mode = 'explicit'; Bases = @($value.TrimEnd('/')) }
}

function Test-GitHubHost {
  param([string]$Url)
  $uri = $null
  if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri)) { return $false }
  return ($uri.Host -eq 'github.com' -or $uri.Host -eq 'api.github.com' -or
    $uri.Host -eq 'raw.githubusercontent.com' -or $uri.Host -eq 'objects.githubusercontent.com')
}

function Get-GitHubDownloadCandidates {
  param([string]$Url)

  $plan = $script:DownloadProxyPlan
  if ($null -eq $plan) { $plan = Resolve-GitHubProxyPlan 'auto' $false }
  $apply = ($plan.Mode -eq 'explicit') -or (Test-GitHubHost $Url)
  $urls = @()
  if ($plan.Mode -eq 'explicit') {
    foreach ($base in @($plan.Bases)) { $urls += "$base/$Url" }
    $urls += $Url
  } else {
    $urls += $Url
    if ($apply) {
      foreach ($base in @($plan.Bases)) { $urls += "$base/$Url" }
    }
  }

  if (-not [string]::IsNullOrEmpty($script:ActiveDownloadBase)) {
    $preferred = if ($script:ActiveDownloadBase -eq 'direct') { $Url } else { "$script:ActiveDownloadBase/$Url" }
    if ($urls -contains $preferred) {
      $urls = @($preferred) + @($urls | Where-Object { $_ -ne $preferred })
    }
  }
  return $urls
}

function Get-GitHubApiCandidates {
  param([string]$Url)

  $plan = $script:ApiProxyPlan
  if ($null -eq $plan) { $plan = Resolve-GitHubProxyPlan 'auto' $true }
  $urls = @($Url)
  $apply = ($plan.Mode -eq 'explicit') -or (Test-GitHubHost $Url)
  if ($apply) {
    foreach ($base in @($plan.Bases)) { $urls += "$base/$Url" }
  }
  return $urls
}

function Set-ActiveDownloadBase {
  param([string]$Url, [string]$Candidate)
  if ($Candidate -eq $Url) {
    $script:ActiveDownloadBase = 'direct'
    return
  }
  if ($Candidate.EndsWith('/' + $Url, [StringComparison]::Ordinal)) {
    $script:ActiveDownloadBase = $Candidate.Substring(0, $Candidate.Length - $Url.Length - 1)
  }
}

function Initialize-Options {
  $script:VersionExplicit = -not [string]::IsNullOrEmpty($Version)
  $script:Version = if ($Version) { $Version } else { Get-EnvValue 'DART_SASS_VERSION' 'latest' }
  $script:InstallDirArg = if ($InstallDir) { $InstallDir } else { Get-EnvValue 'DART_SASS_INSTALL_DIR' '' }
  $script:NoPathMode = $NoPath.IsPresent -or (Test-Truthy (Get-EnvValue 'DART_SASS_NO_PATH' '0'))
  $script:PathScopeOverride = $PathScope
  $script:EscalateMode = Get-EnvValue 'DART_SASS_ESCALATE' 'auto'
  $script:LibcArg = if ($Libc) { $Libc } else { Get-EnvValue 'DART_SASS_LIBC' 'auto' }
  $script:DownloaderName = if ($Downloader) { $Downloader } else { Get-EnvValue 'DOWNLOADER' 'auto' }
  $script:GitHubToken = if ($GitHubToken) { $GitHubToken } else { Get-EnvValue 'GITHUB_TOKEN' '' }
  $downloadProxy = if ($GitHubProxy) { $GitHubProxy } else { Get-EnvValue 'DART_SASS_GITHUB_PROXY' 'auto' }
  $apiProxy = if ($GitHubApiProxy) { $GitHubApiProxy } else { Get-EnvValue 'DART_SASS_GITHUB_API_PROXY' 'auto' }
  $script:DownloadProxyPlan = Resolve-GitHubProxyPlan $downloadProxy $false
  $script:ApiProxyPlan = Resolve-GitHubProxyPlan $apiProxy $true
  if (-not [string]::IsNullOrEmpty($script:GitHubToken) -and $script:ApiProxyPlan.Mode -eq 'auto') {
    # With a token the official API is preferred; auto must not fall back to a
    # third-party proxy. An explicit -GitHubApiProxy still falls back after a
    # failed direct request.
    $script:ApiProxyPlan = @{ Mode = 'auto'; Bases = @() }
  }
  $script:InstallDirExplicit = -not [string]::IsNullOrEmpty($script:InstallDirArg)

  if (@($script:DownloaderArgs).Count -eq 0) {
    $rawArgs = Get-EnvValue 'DOWNLOADER_ARGS' ''
    if (-not [string]::IsNullOrWhiteSpace($rawArgs)) {
      $script:DownloaderArgs = @($rawArgs -split '\s+' | Where-Object { $_ })
    }
  }

  if (-not [string]::IsNullOrEmpty((Get-EnvValue 'DART_SASS_PREFIX' ''))) {
    Write-Warn 'DART_SASS_PREFIX is no longer supported and will be ignored; set DART_SASS_INSTALL_DIR to the install directory instead.'
  }
}

function Write-Note {
  param([string]$Message)
  if ($script:QuietMode) { return }
  [Console]::Error.WriteLine("==> $Message")
}

function Write-Warn {
  param([string]$Message)
  [Console]::Error.WriteLine("warning: $Message")
}

function Write-DryLine {
  param([string]$Message)
  if ($script:PrintEnvMode -or $script:PrintPathMode) {
    [Console]::Error.WriteLine($Message)
  } else {
    [Console]::Out.WriteLine($Message)
  }
}

function Test-Truthy {
  param([string]$Value)
  if ($null -eq $Value) { return $false }
  return @('1', 'true', 'yes', 'on') -contains $Value.ToLowerInvariant()
}

function Get-VersionParts {
  param([string]$Value)
  $clean = $Value.Trim()
  if ($clean.StartsWith('v') -or $clean.StartsWith('V')) { $clean = $clean.Substring(1) }
  $parts = $clean -split '\.'
  $numbers = @()
  for ($i = 0; $i -lt 3; $i++) {
    $part = '0'
    if ($i -lt $parts.Count) { $part = $parts[$i] }
    $part = $part -replace '-.*$', ''
    if ($part -notmatch '^\d+$') { $part = '0' }
    $numbers += [int]$part
  }
  return $numbers
}

function Test-VersionGe {
  param([string]$Left, [string]$Right)
  $a = Get-VersionParts $Left
  $b = Get-VersionParts $Right
  for ($i = 0; $i -lt 3; $i++) {
    if ($a[$i] -gt $b[$i]) { return $true }
    if ($a[$i] -lt $b[$i]) { return $false }
  }
  return $true
}

function Test-LegacyWindows {
  try {
    return ([Environment]::OSVersion.Version.Major -lt 10)
  } catch {
    return $false
  }
}

function Set-InstallerErrorMode {
  param([uint32]$Mode)
  if (-not ('DartSassInstaller.NativeMethods' -as [type])) {
    Add-Type -Namespace DartSassInstaller -Name NativeMethods -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern uint SetErrorMode(uint uMode);
'@
  }
  return [DartSassInstaller.NativeMethods]::SetErrorMode($Mode)
}

function Get-PortableExecutableSubsystemVersion {
  param([string]$Path)

  # The Windows loader refuses an image whose subsystem version is newer than
  # the running OS and reports ERROR_BAD_EXE_FORMAT ("not a valid Win32
  # application"). Windows 7 shows that as a modal dialog, so read the header
  # first and never launch a binary the loader cannot start.
  $stream = $null
  try {
    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    if ($stream.Length -lt 64) { return $null }
    $reader = New-Object System.IO.BinaryReader($stream)
    $stream.Position = 0x3C
    $peOffset = $reader.ReadInt32()
    if ($peOffset -lt 0 -or ($peOffset + 84) -gt $stream.Length) { return $null }
    $stream.Position = $peOffset
    if ($reader.ReadUInt32() -ne 0x00004550) { return $null }
    $stream.Position = $peOffset + 24
    $magic = $reader.ReadUInt16()
    if ($magic -ne 0x010B -and $magic -ne 0x020B) { return $null }
    $stream.Position = $peOffset + 24 + 48
    $major = $reader.ReadUInt16()
    $minor = $reader.ReadUInt16()
    if ($major -eq 0) { return $null }
    return [version]::new([int]$major, [int]$minor)
  } catch {
    return $null
  } finally {
    if ($null -ne $stream) { $stream.Dispose() }
  }
}

function Get-SassImageProblem {
  param([string]$Bat)

  $dart = Join-Path (Split-Path -Parent $Bat) 'src\dart.exe'
  if (-not (Test-Path -LiteralPath $dart)) { return '' }
  $image = Get-PortableExecutableSubsystemVersion $dart
  if ($null -eq $image) { return '' }
  $os = [Environment]::OSVersion.Version
  if ($image.Major -gt $os.Major -or ($image.Major -eq $os.Major -and $image.Minor -gt $os.Minor)) {
    return "src\dart.exe targets Windows $($image.Major).$($image.Minor), but this system is Windows $($os.Major).$($os.Minor)"
  }
  return ''
}

function Get-PlatformArch {
  $runner = [Environment]::GetEnvironmentVariable('RUNNER_ARCH')
  if ($runner) {
    switch ($runner.ToUpperInvariant()) {
      'X64' { return 'amd64' }
      'X86' { return '386' }
      'ARM64' { return 'arm64' }
      'ARM' { return 'arm' }
    }
  }

  $native = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITEW6432')
  if ([string]::IsNullOrEmpty($native)) {
    $native = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE')
  }
  switch ($native) {
    'AMD64' { return 'amd64' }
    'ARM64' { return 'arm64' }
    'x86' { return '386' }
    'ARM' { return 'arm' }
  }
  throw "unsupported Windows architecture: '$native'"
}

function Test-IsAdmin {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal -ArgumentList $identity
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-IsCi {
  foreach ($name in @('CI', 'GITHUB_ACTIONS', 'GITLAB_CI', 'NETLIFY', 'CF_PAGES', 'BUILD_ID', 'TRAVIS', 'CIRCLECI')) {
    if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) { return $true }
  }
  return $false
}

function Test-IsInteractive {
  if (-not [Environment]::UserInteractive) { return $false }
  if ([Console]::IsInputRedirected) { return $false }
  if (Test-IsCi) { return $false }
  return $true
}

function Read-Confirmation {
  param([string]$Message)
  if (-not [string]::IsNullOrEmpty($PromptResponse)) {
    return ($PromptResponse -match '^(?i:y|yes)$')
  }
  if (-not (Test-IsInteractive)) { return $false }
  [Console]::Error.Write("$Message [y/N] ")
  $answer = [Console]::ReadLine()
  if ($null -eq $answer) { return $false }
  return ($answer -match '^(?i:y|yes)$')
}

function Resolve-UserPath {
  param([string]$PathValue)
  if ([string]::IsNullOrWhiteSpace($PathValue)) { throw 'an empty path was provided.' }
  $value = $PathValue.Trim()
  if ($value -eq '~') {
    $value = $HOME
  } elseif ($value.StartsWith('~/') -or $value.StartsWith('~\')) {
    $value = Join-Path $HOME $value.Substring(2)
  }
  $value = [Environment]::ExpandEnvironmentVariables($value)
  if (-not [IO.Path]::IsPathRooted($value)) {
    $value = Join-Path (Get-Location).Path $value
  }
  return [IO.Path]::GetFullPath($value)
}

function Test-CanWriteTo {
  param([string]$Directory)
  try {
    # Probe the nearest existing parent so a failed or cancelled install does
    # not leave an empty directory behind.
    $probeDir = $Directory
    while (-not (Test-Path -LiteralPath $probeDir)) {
      $parent = [IO.Path]::GetDirectoryName($probeDir)
      if ([string]::IsNullOrEmpty($parent) -or $parent -eq $probeDir) { return $false }
      $probeDir = $parent
    }
    if (-not (Test-Path -LiteralPath $probeDir -PathType Container)) { return $false }
    $probe = Join-Path $probeDir ('.install-dir-test.' + [Guid]::NewGuid().ToString('N'))
    [IO.File]::WriteAllText($probe, '')
    Remove-Item -LiteralPath $probe -Force
    return $true
  } catch {
    return $false
  }
}

function Get-SystemProgramFiles {
  param([string]$Arch)
  if ($Arch -eq '386') {
    $x86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if (-not [string]::IsNullOrEmpty($x86)) { return $x86 }
    return [Environment]::GetEnvironmentVariable('ProgramFiles')
  }
  $native = [Environment]::GetEnvironmentVariable('ProgramW6432')
  if (-not [string]::IsNullOrEmpty($native)) { return $native }
  return [Environment]::GetEnvironmentVariable('ProgramFiles')
}

function Get-UserProgramsDir {
  $local = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
  if ([string]::IsNullOrEmpty($local)) {
    $local = [Environment]::GetEnvironmentVariable('LOCALAPPDATA')
  }
  if ([string]::IsNullOrEmpty($local)) { throw 'LOCALAPPDATA is not set; use -InstallDir.' }
  return (Join-Path $local 'Programs')
}

function Test-CanElevate {
  if ($script:NoEscalateMode) { return $false }
  if ($script:EscalateMode -eq 'never') { return $false }
  if (Test-IsAdmin) { return $true }
  if (Test-IsCi) { return $false }
  if (-not [Environment]::UserInteractive) { return $false }
  if ([Console]::IsInputRedirected) { return $false }
  return $true
}

function Get-InstallDirPlan {
  param([string]$Arch)
  $result = @{ Path = ''; NeedsElevation = $false; Label = 'none' }

  if ($script:UserOnly) {
    $result.Path = Join-Path (Get-UserProgramsDir) 'Dart Sass'
    return $result
  }

  if ($script:InstallDirExplicit) {
    $explicit = Resolve-UserPath $script:InstallDirArg
    $result.Path = $explicit
    if (Test-CanWriteTo $explicit) { return $result }
    if ($script:DryRunMode) {
      if (Test-CanElevate) { $result.NeedsElevation = $true; $result.Label = 'uac' }
      return $result
    }
    if (Test-CanElevate) {
      $result.NeedsElevation = $true
      $result.Label = 'uac'
      return $result
    }
    throw "cannot write to $explicit (explicit -InstallDir); choose a writable directory or run from an elevated PowerShell."
  }

  $system = Join-Path (Get-SystemProgramFiles $Arch) 'Dart Sass'
  if (Test-CanWriteTo $system) {
    $result.Path = $system
    return $result
  }

  if ($script:SystemOnly -or $script:EscalateMode -eq 'always') {
    if ($script:DryRunMode) {
      $result.Path = $system
      if (Test-CanElevate) {
        $result.NeedsElevation = $true
        $result.Label = 'uac'
        return $result
      }
      throw "cannot install into $system for -System; run from an elevated PowerShell, allow the UAC prompt, or pass -InstallDir."
    }
    if (Test-CanElevate) {
      $result.Path = $system
      $result.NeedsElevation = $true
      $result.Label = 'uac'
      return $result
    }
    throw "cannot install into $system for -System; run from an elevated PowerShell, allow the UAC prompt, or pass -InstallDir."
  }

  if (Test-CanElevate) {
    $result.Path = $system
    $result.NeedsElevation = $true
    $result.Label = 'uac'
    return $result
  }

  $result.Path = Join-Path (Get-UserProgramsDir) 'Dart Sass'
  return $result
}

# ---------------------------------------------------------------------------
# HTTP and hashing
# ---------------------------------------------------------------------------

function Initialize-HttpAssemblies {
  try { Add-Type -AssemblyName System.Net.Http -ErrorAction Stop } catch { }
  try { Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop } catch { }
  try { Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop } catch { }
}

function New-HttpClient {
  param([bool]$WithToken)
  Initialize-HttpAssemblies
  $handler = New-Object System.Net.Http.HttpClientHandler
  $handler.AllowAutoRedirect = $true
  $client = New-Object System.Net.Http.HttpClient -ArgumentList $handler
  $client.Timeout = [TimeSpan]::FromSeconds(60)
  $client.DefaultRequestHeaders.UserAgent.ParseAdd('farrelf-blog-installer/1.0')
  if ($WithToken -and -not [string]::IsNullOrEmpty($script:GitHubToken)) {
    $client.DefaultRequestHeaders.Authorization =
      New-Object System.Net.Http.Headers.AuthenticationHeaderValue -ArgumentList 'Bearer', $script:GitHubToken
  }
  return $client
}

function Invoke-HttpText {
  param([string]$Url, [bool]$WithToken = $false)
  $client = New-HttpClient $WithToken
  try {
    $response = $client.GetAsync($Url).GetAwaiter().GetResult()
    if (-not $response.IsSuccessStatusCode) {
      throw "HTTP $([int]$response.StatusCode) for $Url"
    }
    return $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
  } finally {
    $client.Dispose()
  }
}

function Invoke-GitHubApiText {
  param([string]$Url)

  $candidates = @(Get-GitHubApiCandidates $Url)
  $lastError = ''
  for ($index = 0; $index -lt $candidates.Count; $index++) {
    $candidate = $candidates[$index]
    $isDirect = ($candidate -eq $Url)
    try {
      # The token is attached only to the official API request. A proxy gets
      # an unauthenticated request so a third party can never see the token.
      return (Invoke-HttpText $candidate $isDirect)
    } catch {
      $lastError = $_.Exception.Message
      if ($isDirect -and $candidates.Count -gt 1) {
        Write-Warn "the GitHub API request failed ($lastError); trying the configured proxy."
      }
    }
  }
  throw "the GitHub API could not be queried ($lastError)."
}

function Test-SingleUrlExists {
  param([string]$Url)
  $script:LastUrlStatus = ''
  $client = New-HttpClient $false
  try {
    $request = New-Object System.Net.Http.HttpRequestMessage -ArgumentList ([System.Net.Http.HttpMethod]::Head), $Url
    $response = $client.SendAsync($request).GetAwaiter().GetResult()
    $code = [int]$response.StatusCode
    $script:LastUrlStatus = $code
    if ($code -ge 200 -and $code -lt 400) { return $true }
    if ($code -eq 405 -or $code -eq 501) {
      $request2 = New-Object System.Net.Http.HttpRequestMessage -ArgumentList ([System.Net.Http.HttpMethod]::Get), $Url
      $request2.Headers.Range = New-Object System.Net.Http.Headers.RangeHeaderValue -ArgumentList 0, 0
      $response2 = $client.SendAsync($request2).GetAwaiter().GetResult()
      $code2 = [int]$response2.StatusCode
      $script:LastUrlStatus = $code2
      return ($code2 -ge 200 -and $code2 -lt 400)
    }
    return $false
  } catch {
    $script:LastUrlStatus = ''
    return $false
  } finally {
    $client.Dispose()
  }
}

function Test-UrlExists {
  param([string]$Url)
  foreach ($candidate in @(Get-GitHubDownloadCandidates $Url)) {
    if (Test-SingleUrlExists $candidate) {
      Set-ActiveDownloadBase $Url $candidate
      return $true
    }
    # A direct 404/410 is authoritative: the asset is absent. A proxy 404 may
    # just mean that the proxy does not serve this path, so keep trying.
    if ($candidate -eq $Url -and ($script:LastUrlStatus -eq 404 -or $script:LastUrlStatus -eq 410)) {
      return $false
    }
  }
  return $false
}

function Resolve-LatestTag {
  $redirectUrl = "$script:RepoUrl/releases/latest"
  foreach ($candidate in @(Get-GitHubDownloadCandidates $redirectUrl)) {
    try {
      $client = New-HttpClient $false
      try {
        $response = $client.GetAsync($candidate, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        $final = $response.RequestMessage.RequestUri.AbsoluteUri
        $match = [regex]::Match($final, '/tag/([^/?#]+)')
        if ($match.Success) {
          Set-ActiveDownloadBase $redirectUrl $candidate
          return $match.Groups[1].Value
        }
      } finally {
        $client.Dispose()
      }
    } catch { }
  }
  Write-Warn "could not resolve 'latest' through the releases redirect; falling back to the GitHub API"
  $json = Invoke-GitHubApiText "$script:ApiBase/repos/$script:Repo/releases/latest"
  $release = $json | ConvertFrom-Json
  if ([string]::IsNullOrEmpty($release.tag_name)) { throw 'the GitHub API returned no tag_name for the latest release.' }
  return $release.tag_name
}

function Get-ReleaseAssetDigest {
  param([string]$Tag, [string]$AssetName)
  $url = "$script:ApiBase/repos/$script:Repo/releases/tags/$Tag"
  $json = Invoke-GitHubApiText $url
  $release = $json | ConvertFrom-Json
  foreach ($asset in @($release.assets)) {
    if ($asset.name -eq $AssetName) {
      if ([string]::IsNullOrEmpty($asset.digest)) { return $null }
      if ($asset.digest -match '^sha256:(?<hex>[0-9a-fA-F]{64})$') { return $Matches['hex'].ToLowerInvariant() }
      return $null
    }
  }
  return $null
}

function Get-Sha256 {
  param([string]$File)
  $sha = [Security.Cryptography.SHA256]::Create()
  $stream = [IO.File]::OpenRead($File)
  try {
    $bytes = $sha.ComputeHash($stream)
  } finally {
    $stream.Dispose()
    $sha.Dispose()
  }
  return (([BitConverter]::ToString($bytes)) -replace '-', '').ToLowerInvariant()
}

function Test-Sha256 {
  param([string]$Expected, [string]$File)
  $actual = Get-Sha256 $File
  [Console]::Error.WriteLine("Expected SHA256: $Expected")
  [Console]::Error.WriteLine("Actual SHA256:   $actual")
  return ($Expected.ToLowerInvariant() -eq $actual)
}

function Resolve-Downloader {
  $name = $script:DownloaderName
  if ([string]::IsNullOrEmpty($name) -or $name -eq 'auto') { $name = 'httpclient' }
  switch ($name.ToLowerInvariant()) {
    'httpclient' { return 'httpclient' }
    'aria2' { $name = 'aria2c' }
    '2c' { $name = 'aria2c' }
  }
  $command = Get-Command $name -ErrorAction SilentlyContinue
  if ($null -eq $command) {
    if ($name -eq 'aria2c') {
      Write-Warn "'aria2c' is not installed; falling back to the native HttpClient downloader."
      return 'httpclient'
    }
    throw "downloader '$name' is not installed."
  }
  return $name
}

function Get-DefaultDownloaderArgs {
  param([string]$Name)
  switch ($Name) {
    'aria2c' { return @('-c', '-x16', '-s16', '-j16', '-U', 'Mozilla/5.0') }
    'curl' { return @('-L', '-f', '-sS', '--retry', '2', '--connect-timeout', '15', '-A', 'Mozilla/5.0') }
    'wget' { return @('-c', '-U', 'Mozilla/5.0') }
    'axel' { return @('-a', '-n', '16', '-U', 'Mozilla/5.0') }
    'mwget' { return @('-n', '16', '-c', '-U', 'Mozilla/5.0') }
  }
  return @()
}

function Get-RemoteFile {
  param([string]$Url, [string]$Destination, [bool]$WithToken = $false)

  if ((Test-Path -LiteralPath $Destination) -and ((Get-Item -LiteralPath $Destination).Length -gt 0)) {
    return
  }

  $downloader = Resolve-Downloader
  $extra = @($script:DownloaderArgs)
  if ($extra.Count -eq 0) { $extra = Get-DefaultDownloaderArgs $downloader }

  $candidates = @(Get-GitHubDownloadCandidates $Url)
  $lastError = ''
  $proxyWarned = $false
  $previousCandidate = ''
  foreach ($candidate in $candidates) {
    if ($candidate -ne $Url -and $previousCandidate -eq $Url -and -not $proxyWarned -and
      $null -ne $script:DownloadProxyPlan -and $script:DownloadProxyPlan.Mode -ne 'explicit') {
      $proxyBase = $candidate.Substring(0, $candidate.Length - $Url.Length - 1)
      Write-Warn "direct GitHub download failed; retrying through $proxyBase."
      $proxyWarned = $true
    }
    $attempt = 1
    while ($attempt -le 2) {
      try {
        if ($downloader -eq 'httpclient') {
          # A token is never sent to a proxy. Release assets are public, so the
          # direct request does not need one either.
          $useToken = $WithToken -and ($candidate -eq $Url)
          $client = New-HttpClient $useToken
          try {
            $response = $client.GetAsync($candidate, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
            if (-not $response.IsSuccessStatusCode) {
              throw "HTTP $([int]$response.StatusCode)"
            }
            $inputStream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
            $outputStream = [IO.File]::Create($Destination)
            try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose(); $inputStream.Dispose() }
          } finally {
            $client.Dispose()
          }
        } else {
          $arguments = @()
          if ($downloader -eq 'curl') {
            $arguments = @($extra) + @('-o', $Destination, $candidate)
          } elseif ($downloader -eq 'wget') {
            $arguments = @($extra) + @('-O', $Destination, $candidate)
          } elseif ($downloader -eq 'aria2c') {
            $arguments = @($extra) + @('-d', [IO.Path]::GetDirectoryName($Destination), '-o', [IO.Path]::GetFileName($Destination), $candidate)
          } else {
            $arguments = @($extra) + @('-o', $Destination, $candidate)
          }
          & $downloader @arguments
          if ($LASTEXITCODE -ne 0) { throw "downloader exited with code $LASTEXITCODE" }
        }

        if ((Test-Path -LiteralPath $Destination) -and ((Get-Item -LiteralPath $Destination).Length -gt 0)) {
          Set-ActiveDownloadBase $Url $candidate
          return
        }
        throw 'the downloaded file is empty.'
      } catch {
        $lastError = $_.Exception.Message
        Write-Warn "download attempt $attempt failed for $([IO.Path]::GetFileName($Destination)): $lastError"
        if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue }
        $attempt++
      }
    }
    $previousCandidate = $candidate
  }
  throw "failed to download $Url ($lastError)."
}

# ---------------------------------------------------------------------------
# Safe zip extraction and gzip
# ---------------------------------------------------------------------------

function Expand-ZipSafely {
  param([string]$ZipPath, [string]$Destination)

  Initialize-HttpAssemblies
  if (-not (Test-Path -LiteralPath $Destination)) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
  }
  $root = [IO.Path]::GetFullPath($Destination).TrimEnd('\', '/')
  $archive = [IO.Compression.ZipFile]::OpenRead($ZipPath)
  try {
    foreach ($entry in $archive.Entries) {
      $name = $entry.FullName -replace '\\', '/'
      if ([string]::IsNullOrEmpty($name)) { continue }
      if ($name.StartsWith('/') -or $name -match '^[A-Za-z]:' -or $name -match '(^|/)\.\.(/|$)') {
        throw "refusing to extract an unsafe archive entry: $name"
      }
      $target = [IO.Path]::GetFullPath((Join-Path $root ($name -replace '/', [IO.Path]::DirectorySeparatorChar)))
      if (-not ($target.Equals($root, [StringComparison]::OrdinalIgnoreCase) -or
        $target.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase))) {
        throw "refusing to extract an archive entry outside the destination: $name"
      }
      if ([string]::IsNullOrEmpty($entry.Name)) {
        if (-not (Test-Path -LiteralPath $target)) { New-Item -ItemType Directory -Path $target -Force | Out-Null }
        continue
      }
      $parent = [IO.Path]::GetDirectoryName($target)
      if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
      [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
    }
  } finally {
    $archive.Dispose()
  }
}

function Compress-GzipFile {
  param([string]$Source, [string]$Destination)
  $inputStream = [IO.File]::OpenRead($Source)
  $outputStream = [IO.File]::Create($Destination)
  $gzip = New-Object IO.Compression.GZipStream -ArgumentList $outputStream, ([IO.Compression.CompressionMode]::Compress)
  try {
    $inputStream.CopyTo($gzip)
  } finally {
    $gzip.Dispose()
    $outputStream.Dispose()
    $inputStream.Dispose()
  }
}

# ---------------------------------------------------------------------------
# Manifest execution (direct or elevated)
# ---------------------------------------------------------------------------

function Test-SafeRoot {
  param([string]$Root)
  $value = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
  if ($value -match '^[A-Za-z]:$') { return $false }
  $forbidden = @(
    [Environment]::GetEnvironmentVariable('SystemRoot'),
    [Environment]::GetEnvironmentVariable('ProgramFiles'),
    [Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),
    [Environment]::GetEnvironmentVariable('ProgramW6432')
  )
  foreach ($item in $forbidden) {
    if ([string]::IsNullOrEmpty($item)) { continue }
    if ($value.Equals([IO.Path]::GetFullPath($item).TrimEnd('\', '/'), [StringComparison]::OrdinalIgnoreCase)) {
      return $false
    }
  }
  return $true
}

function Test-PathUnder {
  param([string]$PathValue, [string]$Root)
  $path = [IO.Path]::GetFullPath($PathValue).TrimEnd('\', '/')
  $base = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
  if ($path.Equals($base, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  return $path.StartsWith($base + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
}

function Copy-FileAtomic {
  param([string]$Source, [string]$Destination)
  $parent = [IO.Path]::GetDirectoryName($Destination)
  if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
  $temporary = "$Destination.tmp.$PID"
  $attempt = 1
  while ($attempt -le 3) {
    try {
      [IO.File]::Copy($Source, $temporary, $true)
      if (Test-Path -LiteralPath $Destination) {
        $backup = "$Destination.bak.$PID"
        [IO.File]::Replace($temporary, $Destination, $backup, $true)
        if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue }
      } else {
        [IO.File]::Move($temporary, $Destination)
      }
      return
    } catch {
      if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
      if ($attempt -ge 3) { throw "cannot write ${Destination}: $($_.Exception.Message)" }
      Start-Sleep -Milliseconds 200
      $attempt++
    }
  }
}

function Copy-TreeSafe {
  param([string]$Source, [string]$Destination)
  $sourceRoot = [IO.Path]::GetFullPath($Source).TrimEnd('\', '/')
  $files = Get-ChildItem -LiteralPath $sourceRoot -Recurse -Force -File
  foreach ($file in $files) {
    $relative = $file.FullName.Substring($sourceRoot.Length).TrimStart('\', '/')
    if ($relative -match '(^|[\\/])\.\.([\\/]|$)') { throw "refusing to copy an unsafe relative path: $relative" }
    $target = Join-Path $Destination $relative
    Copy-FileAtomic $file.FullName $target
  }
}

function Invoke-ManifestOperations {
  param($Manifest, [bool]$Elevated)

  $roots = @()
  foreach ($root in @($Manifest.roots)) {
    $resolved = [IO.Path]::GetFullPath([string]$root).TrimEnd('\', '/')
    if (-not (Test-SafeRoot $resolved)) { throw "refusing to use an unsafe root: $resolved" }
    $roots += $resolved
  }
  if ($roots.Count -eq 0) { throw 'the manifest declares no destination root.' }

  $sourceRoot = ''
  if ($Manifest.sourceRoot) {
    $sourceRoot = [IO.Path]::GetFullPath([string]$Manifest.sourceRoot).TrimEnd('\', '/')
    if (-not (Test-SafeRoot $sourceRoot)) { throw "refusing to use an unsafe source root: $sourceRoot" }
  }

  foreach ($operation in @($Manifest.operations)) {
    $op = [string]$operation.op
    if ($op -eq 'copy' -or $op -eq 'copyTree') {
      $source = [IO.Path]::GetFullPath([string]$operation.source)
      $destination = [IO.Path]::GetFullPath([string]$operation.destination)
      if ([string]::IsNullOrEmpty($sourceRoot) -or -not (Test-PathUnder $source $sourceRoot)) {
        throw "refusing to copy from outside the staging directory: $source"
      }
      $allowed = $false
      foreach ($root in $roots) { if (Test-PathUnder $destination $root) { $allowed = $true; break } }
      if (-not $allowed) { throw "refusing to write outside the declared roots: $destination" }
      if ($op -eq 'copy') {
        Copy-FileAtomic $source $destination
      } else {
        Copy-TreeSafe $source $destination
      }
      continue
    }
    if ($op -eq 'remove' -or $op -eq 'removeTree') {
      $target = [IO.Path]::GetFullPath([string]$operation.path).TrimEnd('\', '/')
      $allowed = $false
      foreach ($root in $roots) {
        if ($target.Equals($root, [StringComparison]::OrdinalIgnoreCase)) {
          throw "refusing to remove a declared root: $target"
        }
        if (Test-PathUnder $target $root) { $allowed = $true; break }
      }
      if (-not $allowed) { throw "refusing to remove outside the declared roots: $target" }
      if (Test-Path -LiteralPath $target) {
        if ($op -eq 'removeTree') {
          Remove-Item -LiteralPath $target -Recurse -Force
        } else {
          Remove-Item -LiteralPath $target -Force
        }
      }
      continue
    }
    if ($op -eq 'removeEmpty') {
      $target = [IO.Path]::GetFullPath([string]$operation.path).TrimEnd('\', '/')
      $allowed = $false
      foreach ($root in $roots) {
        if (Test-PathUnder $target $root) { $allowed = $true; break }
      }
      if (-not $allowed) { throw "refusing to clean outside the declared roots: $target" }
      if (Test-Path -LiteralPath $target -PathType Container) {
        $children = @()
        try { $children = @(Get-ChildItem -LiteralPath $target -Force -ErrorAction Stop) } catch { continue }
        if ($children.Count -eq 0) { Remove-Item -LiteralPath $target -Force }
      }
      continue
    }
    if ($op -eq 'path') {
      $scope = [string]$operation.scope
      if (@('Machine', 'User', 'Process') -notcontains $scope) { throw "unknown PATH scope: $scope" }
      $value = [IO.Path]::GetFullPath([string]$operation.value).TrimEnd('\', '/')
      try { [void](Add-PathEntry $value $scope) } catch { }
      continue
    }
    if ($op -eq 'path-remove') {
      $scope = [string]$operation.scope
      if (@('Machine', 'User', 'Process') -notcontains $scope) { throw "unknown PATH scope: $scope" }
      $value = [IO.Path]::GetFullPath([string]$operation.value).TrimEnd('\', '/')
      $anchor = [string]$operation.anchor
      if (-not [string]::IsNullOrEmpty($anchor) -and (Test-Path -LiteralPath $anchor)) { continue }
      try { [void](Remove-PathEntry $value $scope) } catch { }
      continue
    }
    throw "unknown manifest operation: $op"
  }
}

function Write-Utf8NoBom {
  param([string]$Path, [string]$Text)
  [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
}

function Get-FileSha256 {
  param([string]$Path)
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $stream = [IO.File]::OpenRead($Path)
    try {
      $hash = $sha.ComputeHash($stream)
    } finally {
      $stream.Dispose()
    }
  } finally {
    $sha.Dispose()
  }
  return [BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()
}

function ConvertTo-Base64Literal {
  param([string]$Value)
  return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Value))
}

# The elevated process cannot re-run this script when the script was piped to
# Invoke-Expression: $PSCommandPath is empty in that mode. Build a self-contained
# helper instead, and pass a small bootstrap through -EncodedCommand. The helper
# and the manifest are hash-checked before use so a tampered temp file cannot
# run as the elevated user.
function New-ElevatedHelperText {
  $names = @(
    'Test-SafeRoot',
    'Test-PathUnder',
    'Copy-FileAtomic',
    'Copy-TreeSafe',
    'Invoke-ManifestOperations',
    'Write-Utf8NoBom',
    'Invoke-ElevatedChild',
    'Get-PathRegistryView',
    'Get-MachinePathKey',
    'Get-PathEntries',
    'Set-PathEntries',
    'Test-PathEntry',
    'Add-PathEntry',
    'Remove-PathEntry',
    'Send-EnvironmentChange'
  )
  $builder = New-Object Text.StringBuilder
  foreach ($name in $names) {
    $definition = (Get-Command -Name $name -CommandType Function -ErrorAction Stop).Definition
    [void]$builder.AppendLine("function $name {")
    [void]$builder.AppendLine($definition)
    [void]$builder.AppendLine('}')
  }
  return $builder.ToString()
}

function New-ElevatedBootstrap {
  param(
    [string]$HelperPath,
    [string]$HelperHash,
    [string]$ManifestPath,
    [string]$ManifestHash,
    [string]$ResultPath
  )
  $template = @'
$ErrorActionPreference = 'Stop'
$helperPath = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__HELPER__'))
$helperHash = '__HELPER_HASH__'
$manifestPath = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__MANIFEST__'))
$manifestHash = '__MANIFEST_HASH__'
$resultPath = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__RESULT__'))
function Read-ElevatedVerifiedText {
  param([string]$Path, [string]$ExpectedHash, [string]$Label)
  $bytes = [IO.File]::ReadAllBytes($Path)
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $hash = $sha.ComputeHash($bytes)
  } finally {
    $sha.Dispose()
  }
  $actual = [BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant()
  if ($actual -ne $ExpectedHash) {
    throw "the elevated $Label failed its integrity check."
  }
  return [Text.Encoding]::UTF8.GetString($bytes)
}
try {
  # Read each file once and hash the same bytes that are executed, so a
  # swapped temp file cannot pass the check and then run different content.
  $helperText = Read-ElevatedVerifiedText $helperPath $helperHash 'helper'
  $manifestText = Read-ElevatedVerifiedText $manifestPath $manifestHash 'manifest'
  Invoke-Expression $helperText
  exit (Invoke-ElevatedChild -ManifestPath $manifestPath -ResultPath $resultPath -ManifestJson $manifestText)
} catch {
  $failure = @{ success = $false; errors = @($_.Exception.Message) } | ConvertTo-Json -Depth 5
  [IO.File]::WriteAllText($resultPath, $failure, [Text.UTF8Encoding]::new($false))
  exit 1
}
'@
  $text = $template
  $text = $text.Replace('__HELPER__', (ConvertTo-Base64Literal $HelperPath))
  $text = $text.Replace('__HELPER_HASH__', $HelperHash)
  $text = $text.Replace('__MANIFEST__', (ConvertTo-Base64Literal $ManifestPath))
  $text = $text.Replace('__MANIFEST_HASH__', $ManifestHash)
  $text = $text.Replace('__RESULT__', (ConvertTo-Base64Literal $ResultPath))
  return $text
}

function Invoke-ElevatedManifest {
  param($Manifest)

  $id = [Guid]::NewGuid().ToString('N')
  $tempRoot = [IO.Path]::GetTempPath()
  $manifestPath = Join-Path $tempRoot "$script:ToolName-manifest-$id.json"
  $resultPath = Join-Path $tempRoot "$script:ToolName-result-$id.json"
  $helperPath = Join-Path $tempRoot "$script:ToolName-elevated-$id.ps1"
  Write-Utf8NoBom $manifestPath (($Manifest | ConvertTo-Json -Depth 8))
  Write-Utf8NoBom $helperPath (New-ElevatedHelperText)

  try {
    $executable = ''
    try { $executable = (Get-Process -Id $PID).Path } catch { }
    if ([string]::IsNullOrEmpty($executable)) {
      $name = 'powershell.exe'
      if ($PSVersionTable.PSEdition -eq 'Core') { $name = 'pwsh.exe' }
      $executable = Join-Path $PSHOME $name
    }

    $bootstrap = New-ElevatedBootstrap `
      -HelperPath $helperPath `
      -HelperHash (Get-FileSha256 $helperPath) `
      -ManifestPath $manifestPath `
      -ManifestHash (Get-FileSha256 $manifestPath) `
      -ResultPath $resultPath
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
    $arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded"

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $executable
    $startInfo.Arguments = $arguments
    if ($script:TestElevationMode) {
      $startInfo.UseShellExecute = $false
      $startInfo.CreateNoWindow = $true
    } else {
      $startInfo.UseShellExecute = $true
      $startInfo.Verb = 'runas'
      $startInfo.WindowStyle = 'Normal'
    }

    try {
      $process = [Diagnostics.Process]::Start($startInfo)
      $process.WaitForExit()
    } catch {
      # PowerShell wraps a Win32Exception from Process.Start in a
      # MethodInvocationException, so a typed catch never matches here.
      # Unwrap the chain and turn a refused UAC prompt into a clean result.
      $inner = $_.Exception
      $native = 0
      while ($null -ne $inner) {
        if ($inner -is [System.ComponentModel.Win32Exception]) {
          $native = $inner.NativeErrorCode
          break
        }
        $inner = $inner.InnerException
      }
      if ($native -eq 1223) {
        return @{ Success = $false; Cancelled = $true; Errors = @('elevation was cancelled') }
      }
      $detail = ''
      if ($native -ne 0) {
        try { $detail = [System.ComponentModel.Win32Exception]::new($native).Message } catch { }
      }
      if ([string]::IsNullOrEmpty($detail)) { $detail = $_.Exception.Message }
      return @{ Success = $false; Cancelled = $false; Errors = @("could not start the elevated helper: $detail") }
    }

    if (-not (Test-Path -LiteralPath $resultPath)) {
      return @{ Success = $false; Cancelled = $false; Errors = @('the elevated helper did not write a result file') }
    }
    $result = [IO.File]::ReadAllText($resultPath, [Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    return @{
      Success = [bool]$result.success
      Cancelled = $false
      Errors = @($result.errors | Where-Object { -not [string]::IsNullOrEmpty($_) })
    }
  } finally {
    if (Test-Path -LiteralPath $helperPath) { Remove-Item -LiteralPath $helperPath -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $manifestPath) { Remove-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $resultPath) { Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue }
  }
}

function Invoke-ElevatedChild {
  param([string]$ManifestPath, [string]$ResultPath, [string]$ManifestJson = '')
  $result = @{ success = $false; errors = @() }
  try {
    if ([string]::IsNullOrEmpty($ManifestJson)) {
      $ManifestJson = [IO.File]::ReadAllText($ManifestPath, [Text.UTF8Encoding]::new($false))
    }
    $manifest = $ManifestJson | ConvertFrom-Json
    Invoke-ManifestOperations $manifest $true
    $result.success = $true
  } catch {
    $result.errors = @($_.Exception.Message)
  } finally {
    Write-Utf8NoBom $ResultPath (($result | ConvertTo-Json -Depth 5))
  }
  if ($result.success) { return 0 }
  return 1
}

function Invoke-WriteManifest {
  param($Manifest)
  if ($script:NeedsElevation -or $script:TestElevationMode) {
    if ($script:TestElevationMode) {
      Write-Note 'test elevation mode: running the privileged helper without a UAC prompt.'
    } else {
      Write-Note "$script:InstallDir is not writable; requesting one UAC prompt for the file copy."
    }
    $result = Invoke-ElevatedManifest $Manifest
    if ($result.Success) { return @{ Success = $true; Cancelled = $false } }
    return $result
  }
  Invoke-ManifestOperations $Manifest $false
  return @{ Success = $true; Cancelled = $false }
}

# ---------------------------------------------------------------------------
# Process locks
# ---------------------------------------------------------------------------

function Test-InstallDirInUse {
  param([string]$Directory)
  $prefix = [IO.Path]::GetFullPath($Directory).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
  foreach ($name in @('sass', 'dart')) {
    foreach ($process in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
      try {
        $path = $process.Path
        if ($path -and $path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
          return $process.ProcessName
        }
      } catch { }
    }
  }
  return $null
}

# ---------------------------------------------------------------------------
# Version and asset resolution
# ---------------------------------------------------------------------------

function Get-AssetArch {
  param([string]$Arch)
  switch ($Arch) {
    'amd64' { return 'x64' }
    '386' { return 'ia32' }
    default { return $Arch }
  }
}

function Get-DartSassAssetNames {
  param([string]$AssetVersion, [string]$Arch)
  $assetArch = Get-AssetArch $Arch
  $names = @("dart-sass-$AssetVersion-windows-$assetArch.zip")
  if ($assetArch -eq 'arm64') { $names += "dart-sass-$AssetVersion-windows-x64.zip" }
  return $names
}

function Resolve-DartSassAsset {
  param([string]$AssetVersion, [string]$Arch)
  $names = Get-DartSassAssetNames $AssetVersion $Arch
  foreach ($name in $names) {
    if (Test-UrlExists "$script:ReleaseBase/$AssetVersion/$name") {
      return $name
    }
  }
  if (-not (Test-UrlExists "$script:RepoUrl/releases/tag/$AssetVersion")) {
    throw "Dart Sass $AssetVersion does not exist. Check the version against $script:RepoUrl/releases."
  }
  if ($Arch -eq '386' -and (Test-VersionGe $AssetVersion '1.89.1')) {
    throw "Dart Sass stopped publishing 32-bit x86 builds in 1.89.1; request 1.89.0 or older, or use a 64-bit system."
  }
  throw "Dart Sass $AssetVersion publishes no Windows build for $(Get-AssetArch $Arch). Check the release assets at $script:RepoUrl/releases/tag/$AssetVersion."
}

function Get-InstalledSassVersion {
  param([string]$Directory)
  $bat = Join-Path $Directory 'sass.bat'
  if (-not (Test-Path -LiteralPath $bat)) { return '' }
  # Never probe a dart.exe the loader would reject: on Windows 7 the probe
  # blocks behind a modal loader dialog until someone dismisses it.
  if (-not [string]::IsNullOrEmpty((Get-SassImageProblem $bat))) { return '' }
  $errorMode = $null
  try { $errorMode = Set-InstallerErrorMode 0x8003 } catch { }
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $output = & $bat --version 2>&1 | Out-String
    $match = [regex]::Match($output, '(?m)^(\d+\.\d+\.\d+)')
    if ($match.Success) { return $match.Groups[1].Value }
  } catch { } finally {
    if ($null -ne $errorMode) {
      try { [void](Set-InstallerErrorMode $errorMode) } catch { }
    }
    $ErrorActionPreference = $previous
  }
  return ''
}

function Test-SassLayout {
  param([string]$Directory)
  return ((Test-Path -LiteralPath (Join-Path $Directory 'sass.bat')) -and
    (Test-Path -LiteralPath (Join-Path $Directory 'src\dart.exe')))
}

function Invoke-SassSmokeTest {
  param([string]$Bat)
  # Reject an image the loader cannot start before touching it. On Windows 7,
  # dart.exe 1.77.2 and newer otherwise open a modal "not a valid Win32
  # application" dialog and block the installer until it is dismissed.
  $imageProblem = Get-SassImageProblem $Bat
  if (-not [string]::IsNullOrEmpty($imageProblem)) {
    return @{
      Success = $false
      Output = ''
      Version = ''
      Code = 1
      Detail = $imageProblem
    }
  }
  # Suppress the WER dialogs an incompatible dart.exe could still leave on
  # screen after it starts.
  $errorMode = $null
  try { $errorMode = Set-InstallerErrorMode 0x8003 } catch { }
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $output = ''
    $code = 0
    try {
      $output = (& $Bat --version 2>&1 | Out-String).Trim()
      $code = $LASTEXITCODE
      if ($null -eq $code) { $code = 0 }
    } catch {
      $code = 1
      $output = $_.Exception.Message
    }

    $version = ''
    if ($code -eq 0) {
      $match = [regex]::Match($output, '(?m)^(\d+\.\d+\.\d+)')
      if ($match.Success) { $version = $match.Groups[1].Value }
    }

    $detail = "'sass --version' exited with code $code"
    if (-not [string]::IsNullOrEmpty($output)) {
      $detail = "$detail and printed: $(($output -split "`r?`n")[0])"
    }
    return @{
      Success = ($code -eq 0 -and -not [string]::IsNullOrEmpty($version))
      Output = $output
      Version = $version
      Code = $code
      Detail = $detail
    }
  } finally {
    if ($null -ne $errorMode) {
      try { [void](Set-InstallerErrorMode $errorMode) } catch { }
    }
    $ErrorActionPreference = $previous
  }
}

function Get-SassUninstallLayout {
  param([string]$Directory)
  if (Test-Path -LiteralPath (Join-Path $Directory '.dart-sass-package-manager')) { return 'package-manager' }
  if ((Test-Path -LiteralPath (Join-Path $Directory 'sass.bat')) -and
    (Test-Path -LiteralPath (Join-Path $Directory 'src\sass.snapshot'))) { return 'windows' }
  if ((Test-Path -LiteralPath (Join-Path $Directory '.dart-sass\sass')) -or
    ((Test-Path -LiteralPath (Join-Path $Directory 'src\sass.snapshot')) -and
      ((Test-Path -LiteralPath (Join-Path $Directory 'src\dart')) -or
        (Test-Path -LiteralPath (Join-Path $Directory 'src\dart.exe'))))) { return 'binary' }
  return ''
}

function Get-SassUninstallTargets {
  param([string]$Directory, [string]$Layout)
  $targets = @()
  switch ($Layout) {
    'package-manager' { $names = @('sass', 'dart-sass', '.dart-sass-package-manager') }
    'windows' { $names = @('sass', 'sass.bat') }
    'binary' { $names = @('sass', 'dart-sass', '.dart-sass') }
    default { return $targets }
  }
  foreach ($name in $names) {
    $path = Join-Path $Directory $name
    if (Test-Path -LiteralPath $path) { $targets += $path }
  }
  if ($Layout -eq 'windows' -or $Layout -eq 'binary') {
    $src = Join-Path $Directory 'src'
    if ((Test-Path -LiteralPath (Join-Path $src 'sass.snapshot')) -and
      ((Test-Path -LiteralPath (Join-Path $src 'dart')) -or (Test-Path -LiteralPath (Join-Path $src 'dart.exe')))) {
      $targets += $src
    }
  }
  return $targets
}

function Test-EmptyDirectory {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
  try {
    return (@(Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop).Count -eq 0)
  } catch {
    return $false
  }
}

function Get-SassUninstallDirectories {
  param([string]$Directory, [string]$Layout)
  # A package-manager layout lives in a shared bin directory; leave it alone.
  if ($Layout -eq 'package-manager') { return @() }
  $directories = @()
  if ($Layout -eq 'windows' -or $Layout -eq 'binary' -or [string]::IsNullOrEmpty($Layout)) {
    $directories += (Join-Path $Directory 'src')
    $directories += (Join-Path $Directory '.dart-sass')
  }
  $directories += $Directory
  # Deepest first so a parent becomes empty after its children are removed.
  return @($directories | Sort-Object -Property @{ Expression = { ($_ -split '[\\/]').Count } } -Descending)
}

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------

function Write-GitHubOutput {
  param([string]$Key, [string]$Value)
  $path = [Environment]::GetEnvironmentVariable('GITHUB_OUTPUT')
  if ([string]::IsNullOrEmpty($path)) { return }
  [IO.File]::AppendAllText($path, "$Key=$Value`n", [Text.UTF8Encoding]::new($false))
}

function Write-GitHubPath {
  param([string]$Directory)
  if ($script:NoPathMode) { return }
  $path = [Environment]::GetEnvironmentVariable('GITHUB_PATH')
  if ([string]::IsNullOrEmpty($path)) { return }
  $current = [Environment]::GetEnvironmentVariable('PATH')
  $entries = @()
  if ($current) { $entries = $current -split ';' }
  foreach ($entry in $entries) {
    if ($entry.TrimEnd('\', '/').Equals($Directory.TrimEnd('\', '/'), [StringComparison]::OrdinalIgnoreCase)) { return }
  }
  [IO.File]::AppendAllText($path, "$Directory`n", [Text.UTF8Encoding]::new($false))
}

function Get-PathRegistryView {
  if (-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
    return [Microsoft.Win32.RegistryView]::Registry64
  }
  return [Microsoft.Win32.RegistryView]::Default
}

function Get-MachinePathKey {
  param([switch]$Writable)
  $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, (Get-PathRegistryView))
  $sub = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
  if ($Writable) { return $base.OpenSubKey($sub, $true) }
  return $base.OpenSubKey($sub)
}

function Get-PathEntries {
  param([string]$Scope)
  if ($Scope -eq 'Machine') {
    $value = ''
    $key = Get-MachinePathKey
    if ($null -ne $key) {
      try {
        $value = [string]$key.GetValue(
          'Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
      } finally {
        $key.Dispose()
      }
    }
  } else {
    $value = [Environment]::GetEnvironmentVariable('Path', $Scope)
  }
  if ([string]::IsNullOrEmpty($value)) { return @() }
  return @($value -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

function Set-PathEntries {
  param([string[]]$Entries, [string]$Scope)
  $text = ($Entries -join ';')
  if ($Scope -eq 'Machine') {
    $key = Get-MachinePathKey -Writable
    if ($null -eq $key) { throw 'cannot open the machine PATH registry key' }
    try {
      $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
      try {
        if ($key.GetValueKind('Path') -eq [Microsoft.Win32.RegistryValueKind]::String) {
          $kind = [Microsoft.Win32.RegistryValueKind]::String
        }
      } catch { }
      $key.SetValue('Path', $text, $kind)
    } finally {
      $key.Dispose()
    }
    return
  }
  [Environment]::SetEnvironmentVariable('Path', $text, $Scope)
}

function Test-PathEntry {
  param([string]$Directory, [string]$Scope)
  $normalized = $Directory.TrimEnd('\', '/')
  foreach ($entry in @(Get-PathEntries $Scope)) {
    if ($entry.TrimEnd('\', '/').Equals($normalized, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  }
  return $false
}

function Add-PathEntry {
  param([string]$Directory, [string]$Scope)
  if (Test-PathEntry $Directory $Scope) { return $false }
  $entries = @(Get-PathEntries $Scope)
  $entries += $Directory.TrimEnd('\', '/')
  Set-PathEntries $entries $Scope
  if ($Scope -ne 'Process') { Send-EnvironmentChange }
  return $true
}

function Remove-PathEntry {
  param([string]$Directory, [string]$Scope)
  $normalized = $Directory.TrimEnd('\', '/')
  $entries = @(Get-PathEntries $Scope)
  $kept = @($entries | Where-Object {
    -not $_.TrimEnd('\', '/').Equals($normalized, [StringComparison]::OrdinalIgnoreCase)
  })
  if ($kept.Count -eq $entries.Count) { return $false }
  Set-PathEntries $kept $Scope
  if ($Scope -ne 'Process') { Send-EnvironmentChange }
  return $true
}

function Send-EnvironmentChange {
  try {
    if (-not ('InstallerEnvironmentBroadcast' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class InstallerEnvironmentBroadcast
{
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessageTimeout(
        IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
        uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
}
'@
    }
    $result = [UIntPtr]::Zero
    [void][InstallerEnvironmentBroadcast]::SendMessageTimeout(
      [IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
  } catch { }
}

function Get-PathScope {
  param([string]$Directory)
  if (-not [string]::IsNullOrEmpty($script:PathScopeOverride)) { return $script:PathScopeOverride }
  $system = Join-Path (Get-SystemProgramFiles (Get-PlatformArch)) 'Dart Sass'
  if (Test-PathUnder $Directory $system) { return 'Machine' }
  if ($script:NeedsElevation) {
    $homeRoot = [Environment]::GetEnvironmentVariable('USERPROFILE')
    if ([string]::IsNullOrEmpty($homeRoot)) { $homeRoot = $HOME }
    if (-not [string]::IsNullOrEmpty($homeRoot) -and -not (Test-PathUnder $Directory $homeRoot)) { return 'Machine' }
  }
  return 'User'
}

function Test-PathUpdateDisabled {
  if ($script:NoPathMode) { return $true }
  if ($script:PrintEnvMode -or $script:PrintPathMode) { return $true }
  if (-not [string]::IsNullOrEmpty($script:PathScopeOverride)) { return $false }
  if (-not [string]::IsNullOrEmpty($env:GITHUB_PATH)) { return $true }
  if (Test-IsCi) { return $true }
  return $false
}

function Sync-ProcessPath {
  param([string]$Directory)
  try { [void](Add-PathEntry $Directory 'Process') } catch { }
}

function Write-ManualPathGuidance {
  param([string]$Directory)
  Write-Note "$Directory is not on PATH; add it to your PowerShell profile:"
  Write-Note "  `$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')"
  Write-Note "  if ((`$userPath -split ';') -notcontains '$Directory') { [Environment]::SetEnvironmentVariable('Path', `$userPath + ';$Directory', 'User') }"
}

function Write-PathGuidance {
  param([string]$Directory, [bool]$ExistedBefore = $false)
  if ($script:PrintEnvMode -or $script:PrintPathMode) { return }
  if ($script:NoPathMode) {
    if (-not (Test-PathEntry $Directory 'Process')) { Write-ManualPathGuidance $Directory }
    return
  }
  if ([string]::IsNullOrEmpty($script:PathScopeOverride)) {
    if (-not [string]::IsNullOrEmpty($env:GITHUB_PATH)) {
      Write-Note 'GITHUB_PATH is set; the workflow PATH was updated instead of the persistent PATH.'
      return
    }
    if (Test-IsCi) {
      Write-Note "$Directory is not on PATH; add it to PATH for this job:"
      Write-Note "  `$env:PATH = '$Directory;' + `$env:PATH"
      return
    }
  }

  $scope = Get-PathScope $Directory
  $added = $false
  try {
    $added = Add-PathEntry $Directory $scope
  } catch {
    if ($scope -ne 'User') {
      try { $added = Add-PathEntry $Directory 'User'; $scope = 'User' } catch { }
    }
  }

  if (Test-PathEntry $Directory $scope) {
    if ($ExistedBefore -and -not $added) {
      Write-Note "$Directory is already on the $scope PATH."
    } else {
      Write-Note "added $Directory to the $scope PATH; open a new terminal to use it."
    }
  } else {
    Write-Warn "could not add $Directory to the PATH."
    Write-ManualPathGuidance $Directory
  }
  Sync-ProcessPath $Directory
}

function Complete-SassInstall {
  param([string]$InstalledVersion, [bool]$PathExistedBefore = $false)
  Write-PathGuidance $script:InstallDir $PathExistedBefore
  $bin = Join-Path $script:InstallDir 'sass.bat'
  Write-GitHubOutput 'dart-sass-version' $InstalledVersion
  Write-GitHubOutput 'dart-sass-path' $bin
  Write-GitHubPath $script:InstallDir
  if ($script:PrintEnvMode) {
    [Console]::Out.WriteLine("DART_SASS_VERSION=$InstalledVersion")
    [Console]::Out.WriteLine("DART_SASS_BIN=$bin")
    [Console]::Out.WriteLine("DART_SASS_DIR=$script:InstallDir")
  }
  if ($script:PrintPathMode) {
    [Console]::Out.WriteLine($script:InstallDir)
  }
  Write-Note "Dart Sass $InstalledVersion installed at $bin"
  return 0
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------

function Invoke-SassUninstall {
  $layout = Get-SassUninstallLayout $script:InstallDir
  if ([string]::IsNullOrEmpty($layout)) {
    $directories = @(Get-SassUninstallDirectories $script:InstallDir '')
    $emptyDirectories = @($directories | Where-Object { Test-EmptyDirectory $_ })
    if ($emptyDirectories.Count -eq 0) {
      Write-Note "Dart Sass is not installed by this script in $script:InstallDir; nothing to remove."
      return 0
    }

    $operations = @()
    foreach ($directory in $directories) {
      $operations += @{ op = 'removeEmpty'; path = $directory }
    }
    $manifest = @{
      version = 1
      sourceRoot = ''
      roots = @($script:InstallDir)
      operations = $operations
    }

    $result = Invoke-WriteManifest $manifest
    if (-not $result.Success) {
      if ($result.Cancelled) {
        Write-Note "uninstall cancelled; the empty installer directory remains."
        return 0
      }
      $detail = ''
      if ($result.Errors) { $detail = ' ' + ($result.Errors -join ' ') }
      throw "cannot remove the empty installer directory.$detail"
    }
    Write-Note "Dart Sass is not installed by this script in $script:InstallDir; removed the empty installer directory."
    return 0
  }

  $targets = @(Get-SassUninstallTargets $script:InstallDir $layout)
  $directories = @(Get-SassUninstallDirectories $script:InstallDir $layout)

  if ($script:DryRunMode) {
    Write-DryLine 'uninstall=1'
    Write-DryLine "method=$layout"
    Write-DryLine "install_dir=$script:InstallDir"
    foreach ($target in $targets) { Write-DryLine "remove=$target" }
    foreach ($directory in $directories) {
      if (Test-Path -LiteralPath $directory -PathType Container) { Write-DryLine "remove_empty=$directory" }
    }
    if (-not (Test-PathUpdateDisabled)) {
      Write-DryLine "path_scope=$(Get-PathScope $script:InstallDir)"
    } else {
      Write-DryLine 'path_update=disabled'
    }
    return 0
  }

  if (-not $script:AssumeYes) {
    if (-not (Test-IsInteractive)) {
      throw "Dart Sass is installed in $script:InstallDir; pass -Yes to remove it without confirmation."
    }
    if (-not (Read-Confirmation "Remove Dart Sass from $script:InstallDir?")) {
      Write-Note "uninstall cancelled; Dart Sass remains installed in $script:InstallDir."
      return 0
    }
  }

  $inUse = Test-InstallDirInUse $script:InstallDir
  if ($inUse) {
    throw "cannot remove Dart Sass while '$inUse' is running from $script:InstallDir; close it and retry."
  }

  $pathScope = ''
  $pathExisted = $false
  if (-not (Test-PathUpdateDisabled)) {
    $pathScope = Get-PathScope $script:InstallDir
    try { $pathExisted = Test-PathEntry $script:InstallDir $pathScope } catch { }
  }

  $operations = @()
  foreach ($target in $targets) {
    if ($target -eq (Join-Path $script:InstallDir 'src')) {
      $operations += @{ op = 'removeTree'; path = $target }
    } elseif ($target -eq (Join-Path $script:InstallDir '.dart-sass')) {
      $operations += @{ op = 'removeTree'; path = $target }
    } else {
      $operations += @{ op = 'remove'; path = $target }
    }
  }
  if (-not (Test-PathUpdateDisabled)) {
    $operations += @{
      op = 'path-remove'
      scope = $pathScope
      value = $script:InstallDir
      anchor = (Join-Path $script:InstallDir 'sass.bat')
    }
  }
  foreach ($directory in $directories) {
    $operations += @{ op = 'removeEmpty'; path = $directory }
  }

  $manifest = @{
    version = 1
    sourceRoot = ''
    roots = @($script:InstallDir)
    operations = $operations
  }

  Write-Note "removing Dart Sass from $script:InstallDir."
  $result = Invoke-WriteManifest $manifest
  if (-not $result.Success) {
    $detail = ''
    if ($result.Errors) { $detail = ' ' + ($result.Errors -join ' ') }
    throw "cannot remove Dart Sass from $script:InstallDir.$detail"
  }

  $left = @(Get-SassUninstallTargets $script:InstallDir $layout)
  if ($left.Count -gt 0) {
    throw "some Dart Sass files remain in $($script:InstallDir): $($left -join ', ')"
  }

  Write-Note "Dart Sass removed from $script:InstallDir."
  if (-not (Test-Path -LiteralPath $script:InstallDir)) {
    Write-Note "removed the empty $script:InstallDir directory."
  }
  if ($pathExisted) {
    $pathRemains = $true
    try { $pathRemains = Test-PathEntry $script:InstallDir $pathScope } catch { }
    if (-not $pathRemains) {
      Write-Note "removed $script:InstallDir from the $pathScope PATH."
    }
  }
  if ($layout -eq 'package-manager') {
    Write-Note "the 'sass' package installed globally by bun, pnpm, or npm was left in place; remove it with that package manager if it is no longer needed."
  }
  return 0
}

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

function Invoke-SassInstall {
  $arch = Get-PlatformArch

  if ([string]::IsNullOrEmpty($script:Version) -or $script:Version -eq 'latest') {
    if ($script:LegacyWindows -and -not $script:AllowUnsupported) {
      $script:Version = $script:LegacyWindowsLastSupported
      Write-Warn "Windows 7 or another pre-Windows 10 release detected: the newest Dart Sass release tested there is $($script:LegacyWindowsLastSupported). Installing that instead of latest; $($script:LegacyWindowsFirstUnsupported) and newer fail to start. Pass -AllowUnsupported to install the actual latest release."
    } else {
      Write-Note 'resolving the latest Dart Sass release'
      $script:Version = Resolve-LatestTag
    }
  }

  $resolved = $script:Version.Trim()
  if ($resolved.StartsWith('v') -or $resolved.StartsWith('V')) { $resolved = $resolved.Substring(1) }
  if ([string]::IsNullOrEmpty($resolved) -or $resolved -notmatch '^[0-9A-Za-z][0-9A-Za-z.-]*$' -or $resolved.Contains('..') -or $resolved.StartsWith('-')) {
    throw "invalid Dart Sass version: '$resolved'"
  }
  $script:ResolvedVersion = $resolved

  if ($script:LegacyWindows -and (Test-VersionGe $resolved $script:LegacyWindowsFirstUnsupported)) {
    if (-not $script:AllowUnsupported) {
      throw "Dart Sass $resolved is not supported on Windows 7 or another pre-Windows 10 release: the newest release tested there is $($script:LegacyWindowsLastSupported), and $($script:LegacyWindowsFirstUnsupported) and newer fail to start. Pass -AllowUnsupported to try it anyway."
    }
    Write-Warn "Windows 7 or another pre-Windows 10 release detected: Dart Sass $resolved is newer than the newest tested release ($($script:LegacyWindowsLastSupported)) and is expected to fail to start; continuing because -AllowUnsupported was passed."
  }

  $plan = Get-InstallDirPlan $arch
  $script:InstallDir = $plan.Path
  $script:NeedsElevation = [bool]$plan.NeedsElevation

  if ($script:DryRunMode) {
    $asset = $null
    $names = Get-DartSassAssetNames $script:ResolvedVersion $arch
    foreach ($name in $names) {
      if (Test-UrlExists "$script:ReleaseBase/$script:ResolvedVersion/$name") { $asset = $name; break }
    }
    if (-not $asset) {
      $asset = $names[0]
      Write-Warn "no published asset was found for $($script:ResolvedVersion)/$arch; the first candidate is shown."
    }
    Write-DryLine "version=$script:ResolvedVersion"
    Write-DryLine "asset=$asset"
    Write-DryLine "url=$script:ReleaseBase/$script:ResolvedVersion/$asset"
    Write-DryLine "download_proxy=$($script:DownloadProxyPlan.Mode)"
    Write-DryLine "api_proxy=$($script:ApiProxyPlan.Mode)"
    Write-DryLine 'method=binary'
    Write-DryLine 'os=windows'
    Write-DryLine "arch=$(Get-AssetArch $arch)"
    Write-DryLine 'libc=native'
    Write-DryLine "install_dir=$script:InstallDir"
    Write-DryLine "escalation=$($plan.Label)"
    Write-DryLine "bin=$(Join-Path $script:InstallDir 'sass.bat')"
    if (Test-PathUpdateDisabled) {
      Write-DryLine 'path_update=disabled'
    } else {
      Write-DryLine "path_scope=$(Get-PathScope $script:InstallDir)"
    }
    if ($script:PrintEnvMode) {
      [Console]::Out.WriteLine("DART_SASS_VERSION=$script:ResolvedVersion")
      [Console]::Out.WriteLine("DART_SASS_BIN=$(Join-Path $script:InstallDir 'sass.bat')")
      [Console]::Out.WriteLine("DART_SASS_DIR=$script:InstallDir")
    }
    if ($script:PrintPathMode) { [Console]::Out.WriteLine($script:InstallDir) }
    return 0
  }

  $asset = Resolve-DartSassAsset $script:ResolvedVersion $arch
  $script:ResolvedAsset = $asset
  if ($arch -eq 'arm64' -and $asset -match '-x64\.zip$') {
    $script:CrossArch = $true
    Write-Warn "no ARM64 build exists for Dart Sass $($script:ResolvedVersion); installing the x64 build (runs through x64 emulation on Windows on ARM). Native Windows ARM64 builds exist from 1.89.1."
  }

  $sassBat = Join-Path $script:InstallDir 'sass.bat'

  $pathExistedBefore = $false
  if (-not (Test-PathUpdateDisabled)) {
    try { $pathExistedBefore = Test-PathEntry $script:InstallDir (Get-PathScope $script:InstallDir) } catch { }
  }

  if (-not $script:ForceInstall) {
    $current = Get-InstalledSassVersion $script:InstallDir
    if ($current) {
      if ($current -eq $script:ResolvedVersion) {
        if (Test-SassLayout $script:InstallDir) {
          Write-Note "Dart Sass $current is already installed in $script:InstallDir; nothing to do."
          return (Complete-SassInstall $current $pathExistedBefore)
        }
        Write-Note "repairing the Dart Sass $current payload in $script:InstallDir."
      } else {
        if (-not $script:AssumeYes) {
          if (-not (Test-IsInteractive)) {
            throw "Dart Sass $current is already installed in $script:InstallDir; pass -Yes to replace it with $($script:ResolvedVersion) without confirmation."
          }
          if (-not (Read-Confirmation "Dart Sass $current is installed in $script:InstallDir. Replace it with $($script:ResolvedVersion)?")) {
            Write-Note "update cancelled; Dart Sass $current remains installed in $script:InstallDir."
            return 0
          }
        }
        Write-Note "replacing Dart Sass $current in $script:InstallDir with $($script:ResolvedVersion)."
      }
    } elseif (Test-SassLayout $script:InstallDir) {
      $imageProblem = Get-SassImageProblem (Join-Path $script:InstallDir 'sass.bat')
      if (-not [string]::IsNullOrEmpty($imageProblem)) {
        Write-Warn "the existing Dart Sass installation in $($script:InstallDir) cannot run on this system ($imageProblem); replacing it with $($script:ResolvedVersion)."
      }
    }
  }

  $script:WorkDir = Join-Path ([IO.Path]::GetTempPath()) ("dart-sass-install-" + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $script:WorkDir -Force | Out-Null
  $downloadPath = Join-Path $script:WorkDir $asset

  Write-Note "downloading $script:ReleaseBase/$($script:ResolvedVersion)/$asset"
  Get-RemoteFile "$script:ReleaseBase/$($script:ResolvedVersion)/$asset" $downloadPath

  if ($script:VerifyFile) {
    $knownDigest = ''
    if ($script:KnownAssetDigests.ContainsKey($asset)) { $knownDigest = [string]$script:KnownAssetDigests[$asset] }
    if ($knownDigest) {
      if (-not (Test-Sha256 $knownDigest $downloadPath)) {
        throw "SHA-256 mismatch for $asset (the SHA-256 embedded for the Windows 7-tested release does not match the downloaded archive)."
      }
      Write-Note 'SHA-256 verification succeeded (embedded SHA-256 for this release).'
    } elseif (Test-VersionGe $script:ResolvedVersion '1.89.1') {
      $digest = $null
      $digestError = $null
      try {
        $digest = Get-ReleaseAssetDigest $script:ResolvedVersion $asset
      } catch {
        $digestError = $_.Exception.Message
      }
      if ($digestError) {
        Write-Warn "the GitHub API could not be queried for the SHA-256 digest of $asset (network or rate limiting); skipping verification. Pass -GitHubToken to avoid rate limits, or -GitHubApiProxy to use an API-capable proxy."
      } elseif (-not $digest) {
        Write-Warn "the GitHub release for Dart Sass $($script:ResolvedVersion) publishes no SHA-256 digest for $asset; skipping verification."
      } elseif (-not (Test-Sha256 $digest $downloadPath)) {
        throw "SHA-256 mismatch for $asset (the digest published in the GitHub release does not match the downloaded archive)."
      } else {
        Write-Note 'SHA-256 verification succeeded (GitHub release asset digest).'
      }
    } else {
      Write-Warn "Dart Sass $($script:ResolvedVersion) predates the first release with published SHA-256 asset digests (1.89.1); skipping verification."
    }
  } else {
    Write-Note 'file verification is disabled (-NoVerify).'
  }

  $extractDir = Join-Path $script:WorkDir 'extract'
  New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
  Expand-ZipSafely $downloadPath $extractDir

  $extracted = Join-Path $extractDir 'dart-sass'
  if (-not (Test-Path -LiteralPath $extracted)) {
    throw "unexpected archive layout: $asset has no top-level 'dart-sass' directory."
  }
  if (-not (Test-Path -LiteralPath (Join-Path $extracted 'sass.bat'))) {
    throw "unexpected archive layout: $asset has no 'dart-sass/sass.bat'."
  }

  $script:StageDir = Join-Path $script:WorkDir 'stage-payload'
  New-Item -ItemType Directory -Path $script:StageDir -Force | Out-Null
  Copy-TreeSafe $extracted $script:StageDir
  Write-Utf8NoBom (Join-Path $script:StageDir 'sass') "#!/bin/sh`nexec `"`$(dirname `"`$0`")/sass.bat`" `"`$@`"`n"

  # Smoke test the staged payload before touching an existing installation. This
  # keeps an incompatible release (for example, a Dart SDK 3.4 build on
  # Windows 7) from replacing a working sass.bat.
  $stagedSmoke = Invoke-SassSmokeTest (Join-Path $script:StageDir 'sass.bat')
  if (-not $stagedSmoke.Success) {
    if ($script:CrossArch) {
      Write-Warn "the staged $arch build could not be executed on this machine (expected when a cross-architecture fallback is involved): $($stagedSmoke.Detail)"
      Write-Warn 'install emulation support (Windows on ARM x64 emulation) or use a matching architecture.'
    } elseif ($script:LegacyWindows) {
      throw "the Dart Sass $($script:ResolvedVersion) binary cannot run on this Windows 7 (or other pre-Windows 10) system ($($stagedSmoke.Detail)). The newest release tested there is $($script:LegacyWindowsLastSupported); install that version instead. The existing installation was not changed."
    } else {
      throw "the downloaded Dart Sass $($script:ResolvedVersion) binary failed to execute ($($stagedSmoke.Detail)); the existing installation was not changed."
    }
  } elseif ($stagedSmoke.Version -ne $script:ResolvedVersion) {
    throw "the staged sass.bat reports version $($stagedSmoke.Version), not the requested $($script:ResolvedVersion); the existing installation was not changed."
  } else {
    Write-Note "staged smoke test passed: Dart Sass $($stagedSmoke.Version)"
  }

  $operations = @()
  $oldSrc = Join-Path $script:InstallDir 'src'
  if (Test-Path -LiteralPath (Join-Path $oldSrc 'sass.snapshot')) {
    $operations += @{ op = 'removeTree'; path = $oldSrc }
  }
  $oldPayload = Join-Path $script:InstallDir '.dart-sass'
  if (Test-Path -LiteralPath $oldPayload) {
    $operations += @{ op = 'removeTree'; path = $oldPayload }
  }
  $operations += @{ op = 'copyTree'; source = $script:StageDir; destination = $script:InstallDir }
  if (-not (Test-PathUpdateDisabled)) {
    $operations += @{ op = 'path'; scope = (Get-PathScope $script:InstallDir); value = $script:InstallDir }
  }

  $manifest = @{
    version = 1
    sourceRoot = $script:StageDir
    roots = @($script:InstallDir)
    operations = $operations
  }

  $result = Invoke-WriteManifest $manifest
  if (-not $result.Success -and -not $script:InstallDirExplicit -and -not $script:SystemOnly -and $script:EscalateMode -ne 'always') {
    $reason = 'the privileged write failed'
    if ($result.Cancelled) { $reason = 'UAC was cancelled' }
    $script:InstallDir = Join-Path (Get-UserProgramsDir) 'Dart Sass'
    $script:NeedsElevation = $false
    $pathExistedBefore = $false
    if (-not (Test-PathUpdateDisabled)) {
      try { $pathExistedBefore = Test-PathEntry $script:InstallDir 'User' } catch { }
    }
    Write-Warn "$reason; falling back to $script:InstallDir."

    $fallbackCurrent = Get-InstalledSassVersion $script:InstallDir
    if ($fallbackCurrent -and -not $script:ForceInstall -and -not $script:AssumeYes) {
      if (-not (Test-IsInteractive)) {
        throw "Dart Sass $fallbackCurrent is already installed in $script:InstallDir; pass -Yes to replace it with $($script:ResolvedVersion) without confirmation."
      }
      if (-not (Read-Confirmation "Dart Sass $fallbackCurrent is installed in $script:InstallDir. Replace it with $($script:ResolvedVersion)?")) {
        Write-Note "update cancelled; Dart Sass $fallbackCurrent remains installed in $script:InstallDir."
        return 0
      }
    }

    $fallbackOperations = @()
    $fallbackSrc = Join-Path $script:InstallDir 'src'
    if (Test-Path -LiteralPath (Join-Path $fallbackSrc 'sass.snapshot')) {
      $fallbackOperations += @{ op = 'removeTree'; path = $fallbackSrc }
    }
    $fallbackPayload = Join-Path $script:InstallDir '.dart-sass'
    if (Test-Path -LiteralPath $fallbackPayload) {
      $fallbackOperations += @{ op = 'removeTree'; path = $fallbackPayload }
    }
    $fallbackOperations += @{ op = 'copyTree'; source = $script:StageDir; destination = $script:InstallDir }
    if (-not (Test-PathUpdateDisabled)) {
      $fallbackOperations += @{ op = 'path'; scope = 'User'; value = $script:InstallDir }
    }

    $manifest = @{
      version = 1
      sourceRoot = $script:StageDir
      roots = @($script:InstallDir)
      operations = $fallbackOperations
    }
    $result = Invoke-WriteManifest $manifest
  }
  if (-not $result.Success) {
    if ($result.Cancelled) { throw 'elevation was cancelled; nothing was changed.' }
    $detail = ''
    if ($result.Errors) {
      $messages = @($result.Errors | Where-Object { -not [string]::IsNullOrEmpty($_) })
      if ($messages.Count -gt 0) { $detail = ' ' + ($messages -join ' ') }
    }
    throw "cannot write to $script:InstallDir; choose a writable directory or run from an elevated PowerShell.$detail"
  }

  if (-not (Test-SassLayout $script:InstallDir)) {
    throw "the write to $script:InstallDir reported success but did not produce sass.bat and src\dart.exe."
  }
  $installedBat = Join-Path $script:InstallDir 'sass.bat'
  if ((Get-Sha256 $installedBat) -ne (Get-Sha256 (Join-Path $script:StageDir 'sass.bat'))) {
    throw "the installed sass.bat in $script:InstallDir does not match the verified archive."
  }

  Write-Note "Dart Sass payload installed in $script:InstallDir."

  $installedSmoke = Invoke-SassSmokeTest $installedBat
  $installedVersion = $installedSmoke.Version
  if ($installedSmoke.Success -and $installedVersion -eq $script:ResolvedVersion) {
    Write-Note "smoke test passed: Dart Sass $installedVersion"
  } elseif ($script:CrossArch) {
    Write-Warn "the installed $arch build could not be executed on this machine (expected when a cross-architecture fallback is involved): $($installedSmoke.Detail)"
    Write-Warn 'install emulation support (Windows on ARM x64 emulation) or use a matching architecture.'
    $installedVersion = $script:ResolvedVersion
  } elseif (-not $installedSmoke.Success) {
    throw "the installed Dart Sass binary failed to execute ($($installedSmoke.Detail))."
  } elseif (-not $installedVersion) {
    throw "could not read the installed Dart Sass version from: $($installedSmoke.Output)"
  } else {
    throw "installed version $installedVersion does not match the requested $($script:ResolvedVersion)."
  }

  return (Complete-SassInstall $installedVersion $pathExistedBefore)
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

function Invoke-Main {
  $script:PrintEnvMode = $PrintEnv.IsPresent
  $script:PrintPathMode = $PrintPath.IsPresent
  $script:DryRunMode = $DryRun.IsPresent
  $script:NoEscalateMode = $NoEscalate.IsPresent
  $script:TestElevationMode = $TestElevation.IsPresent
  $script:AllowUnsupported = $AllowUnsupported.IsPresent
  if ($TestOs -eq 'legacy') {
    $script:LegacyWindows = $true
  } elseif ($TestOs -eq 'modern') {
    $script:LegacyWindows = $false
  } else {
    $script:LegacyWindows = Test-LegacyWindows
  }

  if ($Help) {
    [Console]::Out.WriteLine($script:Usage)
    return 0
  }

  if (-not [string]::IsNullOrEmpty($ElevatedManifest)) {
    if ([string]::IsNullOrEmpty($ElevatedResult)) {
      throw '-ElevatedResult is required with -ElevatedManifest.'
    }
    return (Invoke-ElevatedChild $ElevatedManifest $ElevatedResult)
  }

  try {
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  } catch { }
  $ProgressPreference = 'SilentlyContinue'

  try {
    [Net.ServicePointManager]::SecurityProtocol =
      [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  } catch { }

  Initialize-Options

  if (-not [string]::IsNullOrEmpty($script:PathScopeOverride) -and
    @('Machine', 'User', 'Process') -notcontains $script:PathScopeOverride) {
    throw "invalid -PathScope value: '$script:PathScopeOverride' (use Machine, User, or Process)"
  }

  if ($script:EscalateMode) { $script:EscalateMode = $script:EscalateMode.ToLowerInvariant() }
  if (@('auto', 'never', 'always') -notcontains $script:EscalateMode) {
    throw "invalid DART_SASS_ESCALATE value: '$script:EscalateMode' (use auto, never, or always)"
  }

  if ($System.IsPresent) {
    if ($script:NoEscalateMode -or $script:EscalateMode -eq 'never') {
      throw 'cannot combine -System with -NoEscalate (or DART_SASS_ESCALATE=never).'
    }
    $script:EscalateMode = 'always'
  }
  if ($User.IsPresent) {
    if ($System.IsPresent) { throw 'cannot combine -User with -System.' }
    if ($script:InstallDirExplicit) { throw 'cannot combine -User with -InstallDir (or DART_SASS_INSTALL_DIR).' }
    if ($Escalate.IsPresent -or $script:EscalateMode -eq 'always') { throw 'cannot combine -User with -Escalate (or DART_SASS_ESCALATE=always).' }
    $script:EscalateMode = 'never'
  }
  if ($Escalate.IsPresent) { $script:EscalateMode = 'always' }
  if ($script:NoEscalateMode) { $script:EscalateMode = 'never' }

  if ($Uninstall.IsPresent) {
    if ($script:PrintEnvMode) { throw 'cannot combine -Uninstall with -PrintEnv.' }
    if ($script:PrintPathMode) { throw 'cannot combine -Uninstall with -PrintPath.' }
    if ($script:VersionExplicit) { throw 'version arguments are not valid with -Uninstall.' }
  }

  if (-not [string]::IsNullOrEmpty($script:LibcArg)) { $script:LibcArg = $script:LibcArg.ToLowerInvariant() }
  if ($script:LibcArg -ne 'auto' -and $script:LibcArg -ne '') {
    throw "invalid -Libc value: '$script:LibcArg'; Windows always uses the native build, so only 'auto' is supported."
  }

  $verifyEnv = Get-EnvValue 'DART_SASS_VERIFY' '1'
  if ($NoVerify.IsPresent) {
    $script:VerifyFile = $false
  } elseif ($Verify.IsPresent) {
    $script:VerifyFile = $true
  } else {
    $script:VerifyFile = Test-Truthy $verifyEnv
  }

  $forceEnv = Get-EnvValue 'DART_SASS_FORCE' '0'
  if ($NoForce.IsPresent) {
    $script:ForceInstall = $false
  } elseif ($Force.IsPresent) {
    $script:ForceInstall = $true
  } else {
    $script:ForceInstall = Test-Truthy $forceEnv
  }

  if (-not $script:AssumeYes) {
    $script:AssumeYes = Test-Truthy (Get-EnvValue 'DART_SASS_YES' '0')
  }

  if ([string]::IsNullOrEmpty($script:DownloaderName)) { $script:DownloaderName = 'auto' }

  $arch = Get-PlatformArch
  if ($Uninstall.IsPresent) {
    $plan = Get-InstallDirPlan $arch
    $script:InstallDir = $plan.Path
    $script:NeedsElevation = [bool]$plan.NeedsElevation

    if (-not $script:InstallDirExplicit -and -not $script:UserOnly -and -not $script:SystemOnly) {
      $userDir = Join-Path (Get-UserProgramsDir) 'Dart Sass'
      if ([string]::IsNullOrEmpty((Get-SassUninstallLayout $script:InstallDir)) `
          -and -not [string]::IsNullOrEmpty((Get-SassUninstallLayout $userDir))) {
        $script:InstallDir = $userDir
        $script:NeedsElevation = $false
      }
    }
    return (Invoke-SassUninstall)
  }

  return (Invoke-SassInstall)
}

if ($MyInvocation.InvocationName -ne '.') {
  $exitCode = 0
  try {
    $exitCode = Invoke-Main
  } catch {
    [Console]::Error.WriteLine("error: $($_.Exception.Message)")
    $exitCode = 1
  } finally {
    if (-not [string]::IsNullOrEmpty($script:WorkDir) -and (Test-Path -LiteralPath $script:WorkDir)) {
      Remove-Item -LiteralPath $script:WorkDir -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
  if ([string]::IsNullOrEmpty($PSCommandPath)) {
    # The script came from memory (irm ... | iex, Invoke-Expression, or a
    # script block). Calling exit here would close the user's PowerShell
    # window, so publish the status instead.
    $global:LASTEXITCODE = $exitCode
    [Environment]::ExitCode = $exitCode
  } else {
    exit $exitCode
  }
}
