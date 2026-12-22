[CmdletBinding()]
param(
  [Parameter(Position = 0)]
  [string]$Version = '',

  [string]$InstallDir = '',

  [switch]$NoElevate,
  [switch]$System,
  [switch]$User,
  [switch]$Elevate,
  [string]$ElevationTool = '',

  # Deprecated aliases (kept for compatibility; removed in a future major).
  [Parameter(DontShow = $true)][switch]$NoEscalate,
  [Parameter(DontShow = $true)][switch]$Escalate,
  [Parameter(DontShow = $true)][string]$EscalationTool = '',

  [string]$Method = '',

  [switch]$Beta,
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

  [string]$Completions = '',
  [switch]$NoCompletions,
  [string]$ShareDir = '',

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
  [Parameter(DontShow = $true)][string]$DownloadsBase = '',
  [Parameter(DontShow = $true)][string]$BetaBase = '',
  [Parameter(DontShow = $true)][ValidateSet('auto', 'legacy', 'modern')][string]$TestOs = 'auto'
)

$ErrorActionPreference = 'Stop'

$script:ToolName = 'rclone'
$script:DisplayName = 'Rclone'
$script:Repo = 'rclone/rclone'
$script:RepoUrl = if ($RepoUrl) { $RepoUrl.TrimEnd('/') } else { 'https://github.com/rclone/rclone' }
$script:ApiBase = if ($ApiBase) { $ApiBase.TrimEnd('/') } else { 'https://api.github.com' }
$script:ReleaseBase = if ($ReleaseBase) { $ReleaseBase.TrimEnd('/') } else { "$script:RepoUrl/releases/download" }
$script:DownloadsBase = if ($DownloadsBase) { $DownloadsBase.TrimEnd('/') } else { 'https://downloads.rclone.org' }
$script:BetaBase = if ($BetaBase) { $BetaBase.TrimEnd('/') } else { 'https://beta.rclone.org' }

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
$script:BetaRequested = $false
$script:IsBeta = $false
$script:CrossArch = $false
$script:StageDir = ''
$script:PrintEnvMode = $false
$script:PrintPathMode = $false
$script:NoPathMode = $false
$script:PathScopeOverride = ''
$script:DryRunMode = $false
$script:NoElevateMode = $false
$script:InstallDirArg = ''
$script:ShareDirArg = ''
$script:ElevateMode = 'auto'
$script:MethodArg = 'auto'
$script:DownloaderName = 'auto'
$script:InstallDirExplicit = $false
$script:ShareDirExplicit = $false
$script:VersionExplicit = $false
$script:ElevationToolArg = 'auto'
$script:CompletionsArg = 'auto'
$script:CompletionsSet = $false
$script:CompletionsOff = $false
$script:ExtrasPlan = $null
$script:ExtrasInstalled = @()
$script:AllowUnsupported = $AllowUnsupported.IsPresent
$script:LegacyWindows = $false
$script:LegacyWindowsLastSupported = '1.65.0'
$script:LegacyWindowsFirstUnsupported = '1.65.1'
$script:ElevationLabel = 'none'

$script:Usage = @'
install-rclone.ps1 installs the Rclone CLI on Windows. It works with Windows
PowerShell 5.1 and PowerShell 7, and needs no Git Bash, MSYS, Cygwin, 7-Zip,
or repository checkout.

Usage:
  .\install-rclone.ps1 [options] [version]

Options:
  -Version VERSION       Rclone version, with or without "v". Default: latest.
                         Env: $env:RCLONE_VERSION.
  -InstallDir DIR        Where rclone.exe goes. By default that is Program
                         Files\Rclone when you can write there (or reach it
                         through one UAC prompt); otherwise
                         %LOCALAPPDATA%\Programs\Rclone. A path you name
                         yourself is never swapped for another one just
                         because it cannot be written. Env:
                         $env:RCLONE_INSTALL_DIR.
  -NoElevate             Never request UAC. Use a writable user directory.
  -System                Install system-wide. Fails when Program Files
                         cannot be written and UAC is unavailable or
                         declined.
  -User                  Install into %LOCALAPPDATA%\Programs\Rclone and never
                         request UAC. Cannot be combined with -System,
                         -InstallDir, or -Elevate.
  -Elevate               Install system-wide through UAC, and fail rather
                         than fall back if that is impossible. Env:
                         $env:RCLONE_ELEVATE (RCLONE_ESCALATE is a deprecated
                         alias).
  -ElevationTool TOOL    Elevate with TOOL only. On Windows that means
                         "auto" or "uac"; anything else (sudo, run0, doas,
                         pfexec) is turned away. Env:
                         $env:RCLONE_ELEVATION_TOOL.
  -Method METHOD         Only "auto" and "binary" work on Windows. Picking
                         "deb", "rpm", or "pkg" fails with an explanation.
                         Env: $env:RCLONE_METHOD.
  -Beta                  Install the rolling beta build from
                         beta.rclone.org instead of a stable release. That
                         channel has no pinned versions and no checksum
                         file, so verification is skipped with a warning.
                         You cannot combine it with a pinned -Version. On
                         Windows 7 the beta is refused unless you also pass
                         -AllowUnsupported. Env: $env:RCLONE_BETA.
  -Verify                Verify the download (the default). See -NoVerify.
  -NoVerify              Skip checksum verification. The smoke test still runs.
                         Env: $env:RCLONE_VERIFY.
  -AllowUnsupported      On Windows 7 and older, allow a version newer than
                         v1.65.0, the newest release tested there (v1.65.1 and
                         newer crash on launch). Without it, "latest" stays
                         pinned to v1.65.0.
  -Force                 Reinstall even when the version matches.
  -NoForce               Cancel a force request from the environment. Env:
                         $env:RCLONE_FORCE.
  -Yes                   Replace or remove an installed version without asking.
                         Env: $env:RCLONE_YES.
  -Uninstall             Remove the completions this script installed, then
                         rclone.exe, then any installer directories now
                         empty. A legacy rclone.1[.gz] from another install
                         goes too when present. -InstallDir or -User picks
                         the binary location; -ShareDir picks it when the
                         completions do not live under <InstallDir>\share.
                         -DryRun only lists the files, and never asks for
                         UAC.
  -DryRun                Show what would be installed, without downloading,
                         writing, asking for UAC, or writing GitHub outputs.
                         Combined with -PrintEnv/-PrintPath, the dry-run
                         detail goes to stderr and the env/path still prints.
  -PrintEnv              Install normally, then print RCLONE_VERSION,
                         RCLONE_BIN, and RCLONE_DIR. GitHub outputs are still
                         written; only the persistent PATH update is skipped.
  -PrintPath             Install normally, then print only the install
                         directory, for PATH. Same rules as -PrintEnv.
  -NoPath                Leave PATH alone; print a snippet you can add
                         yourself instead. Env: $env:RCLONE_NO_PATH.
  -Completions SHELLS    Install completions for bash, fish, zsh, or
                         powershell: a list, "all", "none", or "auto". By
                         default ("auto") you get the shells installed
                         here; powershell is always available.
  -NoCompletions         Do not install shell completions.
  -ShareDir DIR          Where completions go. By default that is
                         <InstallDir>\share. Env: $env:RCLONE_SHARE_DIR.
  -Quiet                 Stay quiet about progress. Warnings still show.
  -Downloader NAME       Download with NAME: auto (default), httpclient,
                         curl, aria2, wget, axel, or mwget. Something else
                         works too if it takes the same arguments, but then
                         you have to pass -DownloaderArgs yourself.
  -DownloaderArgs ARGS   Extra arguments for an external downloader. Prefer an
                         array; $env:DOWNLOADER_ARGS is split on whitespace.
  -GitHubToken TOKEN     GitHub API token, for resolving "latest" and
                         release digests. Keep it in $env:GITHUB_TOKEN so it
                         stays off the command line. Your token is never
                         sent to a proxy.
  -GitHubProxy VALUE     Where downloads come from: auto (default), off, a
                         service name, or an https:// base URL. With auto we
                         try GitHub directly first, then the built-in list.
                         A name or URL you give is tried first. If GitHub
                         cannot serve the asset, downloads.rclone.org is
                         tried last. Env: $env:RCLONE_GITHUB_PROXY.
  -GitHubApiProxy VALUE  Where API calls go: auto (default), off, an
                         API-capable service name, or an https:// base URL.
                         We always try the official API first. If you set
                         GITHUB_TOKEN, auto never uses a proxy; a proxy you
                         name yourself is tried after a direct request fails.
                         Env: $env:RCLONE_GITHUB_API_PROXY.
  -Help                  Show this help.

GitHub Proxy Note:
  API-capable proxies: gh-proxy, gh-proxy-org, gh-proxy-cc, nxnow, cnxiaobai,
  yylx, jiashu, dpik, and geekertao-file.

  Download-only proxies: ghfast, chjina, monlor, fastgit, ghproxy-net,
  xzhouqd, mlmle, and boringhex.

  Either kind can also be given as an https:// base URL.

Environment:
  RCLONE_ELEVATE (auto|never|always), RCLONE_ELEVATION_TOOL (auto|uac),
  RCLONE_VERSION, RCLONE_INSTALL_DIR, RCLONE_METHOD, RCLONE_BETA, RCLONE_VERIFY,
  RCLONE_FORCE, RCLONE_YES, RCLONE_COMPLETIONS, RCLONE_SHARE_DIR,
  RCLONE_NO_PATH, GITHUB_TOKEN, RCLONE_GITHUB_PROXY, RCLONE_GITHUB_API_PROXY,
  DOWNLOADER, DOWNLOADER_ARGS.

Notes:
  Downloads come from GitHub Releases first, then the proxy you
  configured, then downloads.rclone.org.

  The zip is checked against SHA256SUMS when the release publishes it
  (v1.40 and newer), falling back to the SHA-256 digest GitHub publishes
  for the asset; a mismatch always stops the install. Older releases
  and the beta channel install with a verification warning instead.

  The install directory joins the persistent machine PATH for a
  system-wide install, or the user PATH otherwise. Running it again
  does nothing new.

  In GitHub Actions the script writes to $env:GITHUB_PATH and
  $env:GITHUB_OUTPUT instead of touching the persistent PATH. With
  -NoPath you get a snippet to add yourself.

  When Program Files is used, one UAC prompt elevates just the file
  copy (binary, completions, and PATH in one batch); downloading,
  verification, and extraction stay in the parent process. Saying no
  to UAC falls back to the user directory, unless you asked for
  -System or -Elevate.

  The script also works when piped to Invoke-Expression (irm ... | iex):
  it builds the elevated helper in the temp directory and launches it
  through -EncodedCommand, so it never needs $PSCommandPath, and it
  skips exit in that mode so your PowerShell window stays open.

  Windows 7 support is best effort: "latest" is pinned to v1.65.0
  there, the newest release tested on Windows 7 SP1 (v1.65.1 and newer
  crash on launch), and newer explicit versions and -Beta are refused
  unless you pass -AllowUnsupported.

  The staged binary is always smoke tested first, and one that fails
  there never replaces the existing installation. Failures after the
  files are written are reported without rolling back, matching
  install-hugo.ps1.

Exit status: 0 on success, 1 on error. A declined UAC prompt or a cancelled
update exits 0 when a usable user directory remains.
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

  # downloads.rclone.org mirrors every GitHub release asset and is the last
  # resort after direct and proxied GitHub (POSIX parity).
  $releasePrefix = "$script:ReleaseBase/"
  if ($Url.StartsWith($releasePrefix, [StringComparison]::OrdinalIgnoreCase)) {
    $mirror = "$script:DownloadsBase/" + $Url.Substring($releasePrefix.Length)
    if ($urls -notcontains $mirror) { $urls += $mirror }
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
  $script:Version = if ($Version) { $Version } else { Get-EnvValue 'RCLONE_VERSION' 'latest' }
  $script:NoPathMode = $NoPath.IsPresent -or (Test-Truthy (Get-EnvValue 'RCLONE_NO_PATH' '0'))
  $script:PathScopeOverride = $PathScope
  $script:InstallDirArg = if ($InstallDir) { $InstallDir } else { Get-EnvValue 'RCLONE_INSTALL_DIR' '' }
  $script:ShareDirArg = if ($ShareDir) { $ShareDir } else { Get-EnvValue 'RCLONE_SHARE_DIR' '' }
  # Canonical *_ELEVATE wins; deprecated *_ESCALATE is honored as a fallback.
  $script:ElevateMode = Get-EnvValue 'RCLONE_ELEVATE' ''
  if ([string]::IsNullOrEmpty($script:ElevateMode)) {
    $script:ElevateMode = Get-EnvValue 'RCLONE_ESCALATE' ''
    if (-not [string]::IsNullOrEmpty($script:ElevateMode)) {
      Write-Warn 'RCLONE_ESCALATE is deprecated; use RCLONE_ELEVATE instead.'
    }
  }
  if ([string]::IsNullOrEmpty($script:ElevateMode)) { $script:ElevateMode = 'auto' }
  $script:MethodArg = if ($Method) { $Method } else { Get-EnvValue 'RCLONE_METHOD' 'auto' }
  $script:DownloaderName = if ($Downloader) { $Downloader } else { Get-EnvValue 'DOWNLOADER' 'auto' }
  $script:GitHubToken = if ($GitHubToken) { $GitHubToken } else { Get-EnvValue 'GITHUB_TOKEN' '' }
  $downloadProxy = if ($GitHubProxy) { $GitHubProxy } else { Get-EnvValue 'RCLONE_GITHUB_PROXY' 'auto' }
  $apiProxy = if ($GitHubApiProxy) { $GitHubApiProxy } else { Get-EnvValue 'RCLONE_GITHUB_API_PROXY' 'auto' }
  $script:DownloadProxyPlan = Resolve-GitHubProxyPlan $downloadProxy $false
  $script:ApiProxyPlan = Resolve-GitHubProxyPlan $apiProxy $true
  if (-not [string]::IsNullOrEmpty($script:GitHubToken) -and $script:ApiProxyPlan.Mode -eq 'auto') {
    # With a token the official API is preferred; auto must not fall back to a
    # third-party proxy. An explicit -GitHubApiProxy still falls back after a
    # failed direct request.
    $script:ApiProxyPlan = @{ Mode = 'auto'; Bases = @() }
  }
  $script:InstallDirExplicit = -not [string]::IsNullOrEmpty($script:InstallDirArg)
  $script:ShareDirExplicit = -not [string]::IsNullOrEmpty($script:ShareDirArg)

  if (@($script:DownloaderArgs).Count -eq 0) {
    $rawArgs = Get-EnvValue 'DOWNLOADER_ARGS' ''
    if (-not [string]::IsNullOrWhiteSpace($rawArgs)) {
      $script:DownloaderArgs = @($rawArgs -split '\s+' | Where-Object { $_ })
    }
  }

  $script:BetaRequested = $Beta.IsPresent -or (Test-Truthy (Get-EnvValue 'RCLONE_BETA' '0'))

  # Canonical -ElevationTool / RCLONE_ELEVATION_TOOL win; the deprecated
  # -EscalationTool / RCLONE_ESCALATION_TOOL are honored as fallbacks.
  $script:ElevationToolArg = ''
  if (-not [string]::IsNullOrEmpty($ElevationTool)) { $script:ElevationToolArg = $ElevationTool }
  elseif (-not [string]::IsNullOrEmpty($EscalationTool)) { $script:ElevationToolArg = $EscalationTool; Write-Warn '-EscalationTool is deprecated; use -ElevationTool instead.' }
  else {
    $script:ElevationToolArg = Get-EnvValue 'RCLONE_ELEVATION_TOOL' ''
    if ([string]::IsNullOrEmpty($script:ElevationToolArg)) {
      $script:ElevationToolArg = Get-EnvValue 'RCLONE_ESCALATION_TOOL' ''
      if (-not [string]::IsNullOrEmpty($script:ElevationToolArg)) {
        Write-Warn 'RCLONE_ESCALATION_TOOL is deprecated; use RCLONE_ELEVATION_TOOL instead.'
      }
    }
    if ([string]::IsNullOrEmpty($script:ElevationToolArg)) { $script:ElevationToolArg = 'auto' }
  }

  if ($NoCompletions.IsPresent) {
    $script:CompletionsArg = ''
    $script:CompletionsSet = $true
    $script:CompletionsOff = $true
  } elseif (-not [string]::IsNullOrEmpty($Completions)) {
    $script:CompletionsArg = $Completions
    $script:CompletionsSet = $true
  } else {
    $script:CompletionsArg = Get-EnvValue 'RCLONE_COMPLETIONS' 'auto'
  }

  if (-not [string]::IsNullOrEmpty((Get-EnvValue 'RCLONE_PREFIX' ''))) {
    Write-Warn 'RCLONE_PREFIX is not supported on Windows and will be ignored; set RCLONE_INSTALL_DIR to the install directory instead.'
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
  if (-not ('RcloneInstaller.NativeMethods' -as [type])) {
    Add-Type -Namespace RcloneInstaller -Name NativeMethods -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern uint SetErrorMode(uint uMode);
'@
  }
  return [RcloneInstaller.NativeMethods]::SetErrorMode($Mode)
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

function Get-RcloneImageProblem {
  param([string]$Binary)

  $image = Get-PortableExecutableSubsystemVersion $Binary
  if ($null -eq $image) { return '' }
  $os = [Environment]::OSVersion.Version
  if ($image.Major -gt $os.Major -or ($image.Major -eq $os.Major -and $image.Minor -gt $os.Minor)) {
    return "rclone.exe targets Windows $($image.Major).$($image.Minor), but this system is Windows $($os.Major).$($os.Minor)"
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
  if ($script:NoElevateMode) { return $false }
  if ($script:ElevateMode -eq 'never') { return $false }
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
    $result.Path = Join-Path (Get-UserProgramsDir) 'Rclone'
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

  $system = Join-Path (Get-SystemProgramFiles $Arch) 'Rclone'
  if (Test-CanWriteTo $system) {
    $result.Path = $system
    return $result
  }

  if ($script:SystemOnly -or $script:ElevateMode -eq 'always') {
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

  $result.Path = Join-Path (Get-UserProgramsDir) 'Rclone'
  return $result
}

function Get-ShareDir {
  param([string]$InstallDirectory)
  if ($script:ShareDirExplicit) {
    return (Resolve-UserPath $script:ShareDirArg)
  }
  return (Join-Path $InstallDirectory 'share')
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
    # A direct 404/410 means the asset is absent. A proxy 404 may only mean
    # that the proxy does not serve this path, so keep trying.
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
      # A prefix-proxy candidate ends with "/$Url"; the downloads.rclone.org
      # mirror candidate does not, and can be shorter than $Url.
      if ($candidate.EndsWith('/' + $Url, [StringComparison]::Ordinal)) {
        $proxyBase = $candidate.Substring(0, $candidate.Length - $Url.Length - 1)
        Write-Warn "direct GitHub download failed; retrying through $proxyBase."
      } else {
        Write-Warn 'direct GitHub download failed; retrying through the next candidate.'
      }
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
# Safe archive extraction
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

# No gzip helper is needed: the Windows installer installs no manpage.

function Test-ZipFile {
  param([string]$Path)
  try {
    $stream = [IO.File]::OpenRead($Path)
    try {
      $bytes = New-Object byte[] 4
      $count = $stream.Read($bytes, 0, 4)
      if ($count -lt 4) { return $false }
      return ($bytes[0] -eq 0x50 -and $bytes[1] -eq 0x4b)
    } finally {
      $stream.Dispose()
    }
  } catch {
    return $false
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

    # The elevated child must not inherit RCLONE_VERSION (rclone reads it as
    # its --version flag and fails) or GITHUB_TOKEN (the token never enters
    # the privileged process). Start-Process -Environment is PowerShell 7.3+,
    # so save, remove, and restore around the launch instead.
    $savedRcloneVersion = [Environment]::GetEnvironmentVariable('RCLONE_VERSION')
    $savedGitHubToken = [Environment]::GetEnvironmentVariable('GITHUB_TOKEN')
    try { Remove-Item -Path 'Env:RCLONE_VERSION' -ErrorAction SilentlyContinue } catch { }
    try { Remove-Item -Path 'Env:GITHUB_TOKEN' -ErrorAction SilentlyContinue } catch { }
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
      } finally {
        # Restore the scrubbed variables. Deleting needs Remove-Item on
        # .NET Core, where SetEnvironmentVariable(name, $null) leaves an
        # empty string behind instead of removing the variable.
        if ($null -eq $savedRcloneVersion) {
          try { Remove-Item -Path 'Env:RCLONE_VERSION' -ErrorAction SilentlyContinue } catch { }
        } else {
          [Environment]::SetEnvironmentVariable('RCLONE_VERSION', $savedRcloneVersion)
        }
        if ($null -eq $savedGitHubToken) {
          try { Remove-Item -Path 'Env:GITHUB_TOKEN' -ErrorAction SilentlyContinue } catch { }
        } else {
          [Environment]::SetEnvironmentVariable('GITHUB_TOKEN', $savedGitHubToken)
        }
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
    $root = ''
    if (@($Manifest.roots).Count -gt 0) { $root = [string]@($Manifest.roots)[0] }
    if ($script:TestElevationMode) {
      Write-Note 'test elevation mode: running the privileged helper without a UAC prompt.'
    } else {
      Write-Note "$root is not writable; requesting one UAC prompt for the file operation."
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
  foreach ($name in @('rclone')) {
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
# Asset candidate rules
#
# Rclone publishes one Windows zip per architecture and tag:
# rclone-v<version>-windows-<arch>.zip. Candidates are probed in order with
# HEAD requests (through the GitHub download candidates, with
# downloads.rclone.org as the last resort) and the first hit wins. This
# mirrors scripts/install-rclone.sh so both installers resolve the same asset.
# ---------------------------------------------------------------------------

function Get-RcloneVersionCandidates {
  param([string]$Value)
  $candidates = @($Value)
  if ($Value -match '^\d+\.\d+\.\d+$') {
    $patch = $Value.Split('.')[-1]
    if ($patch -eq '0') {
      $candidates += $Value.Substring(0, $Value.LastIndexOf('.'))
    }
  } elseif ($Value -match '^\d+\.\d+$') {
    $candidates += "$Value.0"
  }
  return $candidates
}

function Get-RcloneAssetArchCandidates {
  param([string]$Arch)
  switch ($Arch) {
    'amd64' { return @('amd64') }
    '386' { return @('386') }
    # Windows ARM64 builds exist for recent releases; older ones fall back
    # to AMD64 through x64 emulation, like the POSIX macOS arm64 rule.
    'arm64' { return @('arm64', 'amd64') }
    default { return @() }
  }
}

function Get-RcloneAssetNames {
  param([string]$AssetVersion, [string]$Arch)
  $names = @()
  foreach ($archCandidate in @(Get-RcloneAssetArchCandidates $Arch)) {
    $names += "rclone-v$AssetVersion-windows-$archCandidate.zip"
  }
  return $names
}

function Resolve-RcloneAsset {
  param([string]$RequestedVersion, [string]$Arch)

  $candidates = @(Get-RcloneVersionCandidates $RequestedVersion)
  foreach ($candidate in $candidates) {
    foreach ($name in @(Get-RcloneAssetNames $candidate $Arch)) {
      $url = "$script:ReleaseBase/v$candidate/$name"
      if (Test-UrlExists $url) {
        return @{
          Version = $candidate
          Asset = $name
          Url = $url
          CrossArch = ($Arch -eq 'arm64' -and $name -notmatch '(?i)-windows-arm64\.zip$')
        }
      }
    }
  }

  $first = $candidates[0]
  if (-not (Test-UrlExists "$script:RepoUrl/releases/tag/v$first")) {
    throw "Rclone v$first does not exist. Check the version against $script:RepoUrl/releases."
  }
  throw "no matching Rclone release asset was found for v$first on windows/$Arch (tried architectures: $((Get-RcloneAssetArchCandidates $Arch) -join ', ')). Rclone publishes no Windows build for this architecture; use a supported architecture."
}

function Resolve-RcloneBetaAsset {
  param([string]$Arch)

  $line = Invoke-HttpText "$script:BetaBase/version.txt" $false
  $match = [regex]::Match($line, '(?m)^rclone v([0-9][0-9A-Za-z.-]*)')
  if (-not $match.Success) {
    throw "could not parse the beta version from $script:BetaBase/version.txt."
  }
  $version = $match.Groups[1].Value
  foreach ($archCandidate in @(Get-RcloneAssetArchCandidates $Arch)) {
    $name = "rclone-beta-latest-windows-$archCandidate.zip"
    $url = "$script:BetaBase/$name"
    if (Test-UrlExists $url) {
      return @{
        Version = $version
        Asset = $name
        Url = $url
        CrossArch = ($Arch -eq 'arm64' -and $archCandidate -ne 'arm64')
      }
    }
  }
  throw "no beta build found for windows/$Arch at $script:BetaBase."
}

# ---------------------------------------------------------------------------
# Completion shells
# ---------------------------------------------------------------------------

function Test-CompletionShellAvailable {
  param([string]$Shell)
  if ($Shell -eq 'powershell') { return $true }
  return ($null -ne (Get-Command $Shell -ErrorAction SilentlyContinue))
}

function Get-DetectedCompletionShells {
  $list = @()
  foreach ($shell in @('bash', 'fish', 'zsh', 'powershell')) {
    if (Test-CompletionShellAvailable $shell) { $list += $shell }
  }
  return $list
}

function Get-RequestedCompletionShells {
  if ($script:CompletionsOff) { return @() }
  $value = $script:CompletionsArg
  if ([string]::IsNullOrEmpty($value) -or $value -eq 'auto') {
    return @(Get-DetectedCompletionShells)
  }
  if (@('none', 'off', 'false', '0') -contains $value.ToLowerInvariant()) {
    return @()
  }
  return @(Normalize-Completions $value)
}

function Normalize-Completions {
  param([string]$Value)
  $list = @()
  foreach ($item in ($Value -split '[,\s]+')) {
    if ([string]::IsNullOrEmpty($item)) { continue }
    switch ($item.ToLowerInvariant()) {
      'all' { foreach ($shell in @('bash', 'fish', 'zsh', 'powershell')) { if ($list -notcontains $shell) { $list += $shell } } }
      'bash' { if ($list -notcontains 'bash') { $list += 'bash' } }
      'fish' { if ($list -notcontains 'fish') { $list += 'fish' } }
      'zsh' { if ($list -notcontains 'zsh') { $list += 'zsh' } }
      'powershell' { if ($list -notcontains 'powershell') { $list += 'powershell' } }
      default {
        throw "unknown completion shell: '$item' (supported: bash, fish, zsh, powershell)"
      }
    }
  }
  return $list
}

function Get-CompletionTarget {
  param([string]$Shell, [string]$ShareDirectory)
  switch ($Shell) {
    'bash' { return (Join-Path $ShareDirectory 'bash-completion\completions\rclone') }
    'zsh' { return (Join-Path $ShareDirectory 'zsh\site-functions\_rclone') }
    'fish' { return (Join-Path $ShareDirectory 'fish\vendor_completions.d\rclone.fish') }
    'powershell' { return (Join-Path $ShareDirectory 'powershell\completions\rclone.ps1') }
  }
  return ''
}

# ---------------------------------------------------------------------------
# Extras: shell completions (no manpage on Windows)
# ---------------------------------------------------------------------------

function Invoke-RcloneCapture {
  param([string]$Binary, [string[]]$ArgumentList)

  # Run rclone.exe without leaking RCLONE_VERSION into the child: rclone
  # reads that variable as its --version flag and fails on values such as
  # "latest". ProcessStartInfo is available in PowerShell 5.1; capturing
  # through the PowerShell pipeline would mangle non-ASCII output there
  # (the default $OutputEncoding is ASCII), so the streams are read raw.
  $startInfo = New-Object Diagnostics.ProcessStartInfo
  $startInfo.FileName = $Binary
  $startInfo.Arguments = (($ArgumentList | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' ')
  $startInfo.UseShellExecute = $false
  $startInfo.CreateNoWindow = $true
  $startInfo.RedirectStandardOutput = $true
  $startInfo.RedirectStandardError = $true
  try {
    $utf8 = [Text.UTF8Encoding]::new($false)
    $startInfo.StandardOutputEncoding = $utf8
    $startInfo.StandardErrorEncoding = $utf8
  } catch { }
  $startInfo.EnvironmentVariables.Remove('RCLONE_VERSION')

  $process = New-Object Diagnostics.Process
  $process.StartInfo = $startInfo
  [void]$process.Start()
  $stdoutTask = $process.StandardOutput.ReadToEndAsync()
  $stderrTask = $process.StandardError.ReadToEndAsync()
  $process.WaitForExit()
  return @{
    ExitCode = $process.ExitCode
    StdOut = $stdoutTask.Result
    StdErr = $stderrTask.Result
  }
}

function Test-StrictUtf8File {
  param([string]$Path)
  try {
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -eq 0) { return $false }
    $encoding = [Text.UTF8Encoding]::new($false, $true)
    [void]$encoding.GetString($bytes)
    return $true
  } catch {
    return $false
  }
}

function New-RcloneExtrasPlan {
  param([string]$RcloneBinary, [string]$TempRoot = '')

  $plan = @{
    Completions = @{}
    TempDir = ''
    Shells = @()
  }

  if ($script:CompletionsOff -or [string]::IsNullOrEmpty($script:CompletionsArg)) {
    return $plan
  }

  if ([string]::IsNullOrEmpty($TempRoot)) { $TempRoot = [IO.Path]::GetTempPath() }
  $tempDir = Join-Path $TempRoot ("rclone-extras-" + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
  $plan.TempDir = $tempDir

  # No manpage is installed on Windows: Windows has no manpages, so there is
  # no rclone.1 payload and no mandb step here.

  $requestedShells = @(Get-RequestedCompletionShells)
  if ($requestedShells.Count -gt 0) {
    $compDir = Join-Path $tempDir 'completions'
    New-Item -ItemType Directory -Path $compDir -Force | Out-Null
    foreach ($shell in $requestedShells) {
      $target = Join-Path $compDir $shell
      try {
        # Generate straight to a file: rclone writes the completion script
        # itself, so no byte can be mangled by a PowerShell 5.1 pipeline.
        # Releases before v1.64.0 have no PowerShell completion and print
        # help to stdout without creating the file; the checks below treat
        # that (and any empty or non-UTF-8 output) as "skip this shell".
        $run = Invoke-RcloneCapture $RcloneBinary @('completion', $shell, $target)
        if ($run.ExitCode -ne 0) {
          Write-Warn "Rclone v$($script:ResolvedVersion) could not generate $shell completions; skipping."
          continue
        }
        if (-not (Test-Path -LiteralPath $target -PathType Leaf) -or -not (Test-StrictUtf8File $target)) {
          Write-Warn "Rclone v$($script:ResolvedVersion) produced no usable $shell completion file (unsupported in this release?); skipping."
          continue
        }
        $plan.Completions[$shell] = $target
        $plan.Shells += $shell
      } catch {
        Write-Warn "Rclone v$($script:ResolvedVersion) could not generate $shell completions; skipping."
      }
    }
  }

  return $plan
}

function Get-RcloneExtrasOperations {
  param($Plan, [string]$ShareDirectory)
  $operations = @()
  if ($null -eq $Plan) { return $operations }

  foreach ($shell in @($Plan.Shells)) {
    $target = Get-CompletionTarget $shell $ShareDirectory
    if (-not [string]::IsNullOrEmpty($target)) {
      $operations += @{ op = 'copy'; source = $Plan.Completions[$shell]; destination = $target }
    }
  }
  return $operations
}

function Test-RcloneExtrasRequested {
  return (-not [string]::IsNullOrEmpty($script:CompletionsArg))
}

function Write-RcloneExtrasSummary {
  param($Plan, [string]$ShareDirectory)
  if ($null -eq $Plan) { return }
  foreach ($shell in @($Plan.Shells)) {
    Write-Note "installed $shell completions in $(Get-CompletionTarget $shell $ShareDirectory)."
  }
  if (@($Plan.Shells) -contains 'powershell') {
    Write-Note 'for PowerShell, add this line to $PROFILE:'
    Write-Note "  . $(Get-CompletionTarget 'powershell' $ShareDirectory)"
  }
}

function Install-RcloneExtras {
  param([string]$RcloneBinary, [bool]$ForceElevation = $false)

  if (-not (Test-RcloneExtrasRequested)) { return }

  $shareDir = Get-ShareDir $script:InstallDir
  if ($script:DryRunMode) { return }

  $writable = Test-CanWriteTo $shareDir
  $elevate = $false
  if (-not $writable) {
    if ($ForceElevation -or (Test-CanElevate)) {
      $elevate = $true
    } else {
      Write-Warn "cannot write to $shareDir; skipping completions."
      return
    }
  }

  $plan = New-RcloneExtrasPlan $RcloneBinary
  $operations = @(Get-RcloneExtrasOperations $plan $shareDir)
  if ($operations.Count -eq 0) {
    if (-not [string]::IsNullOrEmpty($plan.TempDir) -and (Test-Path -LiteralPath $plan.TempDir)) {
      Remove-Item -LiteralPath $plan.TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    return
  }

  $manifest = @{
    version = 1
    sourceRoot = $plan.TempDir
    roots = @($shareDir)
    operations = $operations
  }

  $savedElevation = $script:NeedsElevation
  $script:NeedsElevation = $elevate
  try {
    $result = Invoke-WriteManifest $manifest
  } finally {
    $script:NeedsElevation = $savedElevation
  }

  if (-not $result.Success) {
    Write-Warn "could not write the completions to $shareDir; skipping."
    if (-not [string]::IsNullOrEmpty($plan.TempDir) -and (Test-Path -LiteralPath $plan.TempDir)) {
      Remove-Item -LiteralPath $plan.TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    return
  }

  Write-RcloneExtrasSummary $plan $shareDir

  if (-not [string]::IsNullOrEmpty($plan.TempDir) -and (Test-Path -LiteralPath $plan.TempDir)) {
    Remove-Item -LiteralPath $plan.TempDir -Recurse -Force -ErrorAction SilentlyContinue
  }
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
  $system = Join-Path (Get-SystemProgramFiles (Get-PlatformArch)) 'Rclone'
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

function Complete-RcloneInstall {
  param([string]$InstalledVersion, [bool]$SkipExtras = $false, [bool]$PathExistedBefore = $false)
  if (-not $SkipExtras) {
    $bin = Join-Path $script:InstallDir 'rclone.exe'
    if (Test-Path -LiteralPath $bin) {
      Install-RcloneExtras $bin
    }
  }
  Write-PathGuidance $script:InstallDir $PathExistedBefore
  $binPath = Join-Path $script:InstallDir 'rclone.exe'
  Write-GitHubOutput 'rclone-version' $InstalledVersion
  Write-GitHubOutput 'rclone-path' $binPath
  Write-GitHubPath $script:InstallDir
  if ($script:PrintEnvMode) {
    [Console]::Out.WriteLine("RCLONE_VERSION=$InstalledVersion")
    [Console]::Out.WriteLine("RCLONE_BIN=$binPath")
    [Console]::Out.WriteLine("RCLONE_DIR=$script:InstallDir")
  }
  if ($script:PrintPathMode) {
    [Console]::Out.WriteLine($script:InstallDir)
  }
  Write-Note "Rclone v$InstalledVersion installed at $binPath"
  return 0
}
# ---------------------------------------------------------------------------
# Installed copy
# ---------------------------------------------------------------------------

function Get-InstalledRcloneInfo {
  param([string]$Directory)
  $info = [pscustomobject]@{ Version = '' }
  $bin = Join-Path $Directory 'rclone.exe'
  if (-not (Test-Path -LiteralPath $bin)) { return $info }
  # Never probe an rclone.exe the loader would reject: on Windows 7 the probe
  # blocks behind a modal loader dialog until someone dismisses it.
  if (-not [string]::IsNullOrEmpty((Get-RcloneImageProblem $bin))) { return $info }
  $errorMode = $null
  try { $errorMode = Set-InstallerErrorMode 0x8003 } catch { }
  try {
    $run = Invoke-RcloneCapture $bin @('version')
    if ($run.ExitCode -eq 0) {
      $match = [regex]::Match($run.StdOut, '(?m)^rclone v(\S+)')
      if ($match.Success) {
        $info.Version = $match.Groups[1].Value.TrimEnd('.')
      }
    }
  } catch { } finally {
    if ($null -ne $errorMode) {
      try { [void](Set-InstallerErrorMode $errorMode) } catch { }
    }
  }
  return $info
}

function Get-InstalledRcloneVersion {
  param([string]$Directory)
  return (Get-InstalledRcloneInfo $Directory).Version
}

function Test-RcloneLayout {
  param([string]$Directory)
  return (Test-Path -LiteralPath (Join-Path $Directory 'rclone.exe'))
}

function Invoke-RcloneSmokeTest {
  param([string]$Binary)

  # Reject an image the loader cannot start before touching it. On Windows 7,
  # a binary built for Windows 10 otherwise opens a modal "not a valid Win32
  # application" dialog and blocks the installer until it is dismissed.
  $imageProblem = Get-RcloneImageProblem $Binary
  if (-not [string]::IsNullOrEmpty($imageProblem)) {
    return @{ Success = $false; Output = ''; Version = ''; Detail = $imageProblem }
  }

  # Suppress the WER dialogs an incompatible binary could still leave on
  # screen after it starts. The capture goes through ProcessStartInfo with
  # RCLONE_VERSION scrubbed, so PowerShell 5.1 native-stderr handling and
  # its ASCII pipeline encoding cannot corrupt the version line.
  $errorMode = $null
  try { $errorMode = Set-InstallerErrorMode 0x8003 } catch { }
  try {
    $run = $null
    try {
      $run = Invoke-RcloneCapture $Binary @('version')
    } catch {
      return @{ Success = $false; Output = ''; Version = ''; Detail = "'rclone version' could not be started: $($_.Exception.Message)" }
    }
    $output = $run.StdOut.Trim()
    if ($run.ExitCode -eq 0 -and $output -match '(?m)^rclone v') {
      $match = [regex]::Match($output, '(?m)^rclone v(\S+)')
      $version = ''
      if ($match.Success) { $version = $match.Groups[1].Value.TrimEnd('.') }
      return @{ Success = $true; Output = ($output -split "`r?`n")[0]; Version = $version; Detail = '' }
    }

    $detail = "'rclone version' exited with code $($run.ExitCode)"
    $firstLine = ''
    if (-not [string]::IsNullOrEmpty($output)) {
      $firstLine = ($output -split "`r?`n")[0]
    } elseif (-not [string]::IsNullOrEmpty($run.StdErr)) {
      $firstLine = (($run.StdErr.Trim()) -split "`r?`n")[0]
    }
    if (-not [string]::IsNullOrEmpty($firstLine)) {
      $detail = "$detail and printed: $firstLine"
    }
    return @{ Success = $false; Output = ''; Version = ''; Detail = $detail }
  } finally {
    if ($null -ne $errorMode) {
      try { [void](Set-InstallerErrorMode $errorMode) } catch { }
    }
  }
}

# ---------------------------------------------------------------------------
# Checksums
# ---------------------------------------------------------------------------

function Get-ChecksumFromFile {
  param([string]$Path, [string]$AssetName)
  foreach ($line in [IO.File]::ReadAllLines($Path)) {
    $fields = @($line.Trim() -split '\s+' | Where-Object { $_ })
    if ($fields.Count -lt 2) { continue }
    $file = $fields[$fields.Count - 1]
    if ($file -eq $AssetName) {
      $hash = $fields[0]
      if ($hash -match '^[0-9a-fA-F]{64}$') { return $hash.ToLowerInvariant() }
    }
  }
  return $null
}

function Test-RcloneDownload {
  param([string]$DownloadPath, [string]$AssetVersion, [string]$AssetName, [string]$Tag, [bool]$IsBeta)

  if ($IsBeta) {
    Write-Warn "the beta channel publishes no checksum file; skipping verification of $AssetName."
    return
  }

  $verified = $false
  $checksumWarn = ''

  if (Test-VersionGe $AssetVersion '1.40') {
    $hashFile = 'SHA256SUMS'
    $hashUrl = "$script:ReleaseBase/v$Tag/$hashFile"
    if (Test-UrlExists $hashUrl) {
      $hashPath = Join-Path ([IO.Path]::GetDirectoryName($DownloadPath)) $hashFile
      $downloaded = $false
      try {
        Get-RemoteFile $hashUrl $hashPath
        $downloaded = $true
      } catch {
        $checksumWarn = "could not download $hashFile for v$AssetVersion"
      }
      if ($downloaded) {
        # SHA256SUMS is a PGP clear-signed document; the digest lines are
        # the usual "<hash>  <filename>" pairs among the armor lines, which
        # Get-ChecksumFromFile skips because their last field is not the
        # asset name.
        $expected = Get-ChecksumFromFile $hashPath $AssetName
        if ($expected) {
          if (-not (Test-Sha256 $expected $DownloadPath)) {
            throw "checksum mismatch for $AssetName."
          }
          Write-Note "checksum verification succeeded ($hashFile)."
          $verified = $true
        } else {
          $checksumWarn = "no checksum entry for $AssetName in $hashFile"
        }
      }
    } else {
      $checksumWarn = "could not download $hashFile for v$AssetVersion"
    }
  } else {
    $checksumWarn = "Rclone v$AssetVersion predates SHA256SUMS (published from v1.40)"
  }

  if ($verified) { return }

  Write-Warn "$checksumWarn; trying the SHA-256 digest published in the GitHub release."
  $digest = $null
  $digestError = $null
  try {
    $digest = Get-ReleaseAssetDigest "v$Tag" $AssetName
  } catch {
    $digestError = $_.Exception.Message
  }
  if ($digestError) {
    Write-Warn "the GitHub API could not be queried for the SHA-256 digest of $AssetName ($digestError); skipping verification. Pass -GitHubToken to avoid rate limits, or -GitHubApiProxy to use an API-capable proxy."
  } elseif (-not $digest) {
    Write-Warn "the GitHub release for v$Tag publishes no SHA-256 digest for $AssetName; skipping verification."
  } elseif (-not (Test-Sha256 $digest $DownloadPath)) {
    throw "SHA-256 mismatch for $AssetName (the digest published in the GitHub release does not match the downloaded file)."
  } else {
    Write-Note 'SHA-256 verification succeeded (GitHub release asset digest).'
  }
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------

function Get-UninstallShells {
  if ($script:CompletionsOff) { return @() }
  if ([string]::IsNullOrEmpty($script:CompletionsArg) -or $script:CompletionsArg -eq 'auto') {
    return @('bash', 'fish', 'zsh', 'powershell')
  }
  if (@('none', 'off', 'false', '0') -contains $script:CompletionsArg.ToLowerInvariant()) {
    return @()
  }
  return @(Normalize-Completions $script:CompletionsArg)
}

function Get-RcloneUninstallTargets {
  param([string]$InstallDirectory, [string]$ShareDirectory)

  $targets = @()

  # Legacy cleanup: this installer never writes a manpage on Windows, but
  # remove rclone.1[.gz] when another install left one behind.
  if (Test-Path -LiteralPath $ShareDirectory) {
    $manDir = Join-Path $ShareDirectory 'man\man1'
    if (Test-Path -LiteralPath $manDir) {
      foreach ($file in @(Get-ChildItem -LiteralPath $manDir -Filter 'rclone.1*' -File -ErrorAction SilentlyContinue)) {
        $targets += $file.FullName
      }
    }
  }

  foreach ($shell in @(Get-UninstallShells)) {
    $target = Get-CompletionTarget $shell $ShareDirectory
    if (-not [string]::IsNullOrEmpty($target) -and (Test-Path -LiteralPath $target)) {
      $targets += $target
    }
  }

  # Remove the binary last: the extras are only useful while Rclone is still
  # installed, and this keeps the removal order predictable.
  $bin = Join-Path $InstallDirectory 'rclone.exe'
  if (Test-Path -LiteralPath $bin) { $targets += $bin }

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

function Get-RcloneUninstallDirectories {
  param([string]$InstallDirectory, [string]$ShareDirectory)

  $installRoot = [IO.Path]::GetFullPath($InstallDirectory).TrimEnd('\', '/')
  $shareRoot = [IO.Path]::GetFullPath($ShareDirectory).TrimEnd('\', '/')
  $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  $directories = @()

  foreach ($relative in @(
      'man\man1',
      'man',
      'bash-completion\completions',
      'bash-completion',
      'zsh\site-functions',
      'zsh',
      'fish\vendor_completions.d',
      'fish',
      'powershell\completions',
      'powershell'
    )) {
    $path = Join-Path $shareRoot $relative
    if ($seen.Add($path)) { $directories += $path }
  }
  foreach ($path in @($shareRoot, $installRoot)) {
    if ($seen.Add($path)) { $directories += $path }
  }

  # Deepest first so a parent becomes empty after its children are removed.
  return @($directories | Sort-Object -Property @{ Expression = { ($_ -split '[\\/]').Count } } -Descending)
}

function Invoke-RcloneUninstall {
  $shareDir = Get-ShareDir $script:InstallDir
  $targets = @(Get-RcloneUninstallTargets $script:InstallDir $shareDir)
  $directories = @(Get-RcloneUninstallDirectories $script:InstallDir $shareDir)

  if ($script:DryRunMode) {
    Write-DryLine 'uninstall=1'
    Write-DryLine 'method=binary'
    Write-DryLine "install_dir=$script:InstallDir"
    Write-DryLine "share_dir=$shareDir"
    Write-DryLine "elevation=$script:ElevationLabel"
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

  if ($targets.Count -eq 0) {
    $emptyDirectories = @($directories | Where-Object { Test-EmptyDirectory $_ })
    if ($emptyDirectories.Count -eq 0) {
      Write-Note "Rclone is not installed by this script in $script:InstallDir; nothing to remove."
      return 0
    }

    $operations = @()
    foreach ($directory in $directories) {
      $operations += @{ op = 'removeEmpty'; path = $directory }
    }
    $manifest = @{
      version = 1
      sourceRoot = ''
      roots = @($script:InstallDir, $shareDir)
      operations = $operations
    }

    $result = Invoke-WriteManifest $manifest
    if (-not $result.Success) {
      if ($result.Cancelled) {
        Write-Note "uninstall cancelled; the empty installer directories remain."
        return 0
      }
      $detail = ''
      if ($result.Errors) {
        $messages = @($result.Errors | Where-Object { -not [string]::IsNullOrEmpty($_) })
        if ($messages.Count -gt 0) { $detail = ' ' + ($messages -join ' ') }
      }
      throw "cannot remove the empty installer directories.$detail"
    }
    Write-Note "Rclone is not installed by this script in $script:InstallDir; removed the empty installer directories."
    return 0
  }

  if (-not $script:AssumeYes) {
    if (-not (Test-IsInteractive)) {
      throw "Rclone is installed in $script:InstallDir; pass -Yes to remove it without confirmation."
    }
    if (-not (Read-Confirmation "Remove Rclone from $script:InstallDir?")) {
      Write-Note "uninstall cancelled; Rclone remains installed in $script:InstallDir."
      return 0
    }
  }

  $inUse = Test-InstallDirInUse $script:InstallDir
  if ($inUse) {
    throw "cannot remove Rclone while '$inUse' is running from $script:InstallDir; close it and retry."
  }

  $pathScope = ''
  $pathExisted = $false
  if (-not (Test-PathUpdateDisabled)) {
    $pathScope = Get-PathScope $script:InstallDir
    try { $pathExisted = Test-PathEntry $script:InstallDir $pathScope } catch { }
  }

  $operations = @()
  foreach ($target in $targets) {
    $operations += @{ op = 'remove'; path = $target }
  }
  if (-not (Test-PathUpdateDisabled)) {
    $operations += @{
      op = 'path-remove'
      scope = $pathScope
      value = $script:InstallDir
      anchor = (Join-Path $script:InstallDir 'rclone.exe')
    }
  }
  foreach ($directory in $directories) {
    $operations += @{ op = 'removeEmpty'; path = $directory }
  }

  $manifest = @{
    version = 1
    sourceRoot = ''
    roots = @($script:InstallDir, $shareDir)
    operations = $operations
  }

  Write-Note "removing Rclone from $script:InstallDir."
  $result = Invoke-WriteManifest $manifest
  if (-not $result.Success) {
    $detail = ''
    if ($result.Errors) {
      $messages = @($result.Errors | Where-Object { -not [string]::IsNullOrEmpty($_) })
      if ($messages.Count -gt 0) { $detail = ' ' + ($messages -join ' ') }
    }
    throw "cannot remove Rclone from $script:InstallDir.$detail"
  }

  $left = @(Get-RcloneUninstallTargets $script:InstallDir $shareDir)
  if ($left.Count -gt 0) {
    throw "some Rclone files remain: $($left -join ', ')"
  }

  Write-Note "Rclone removed from $script:InstallDir."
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
  Write-Note "the completions under $shareDir were removed when present (plus any legacy manpage files)."
  return 0
}

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

function Resolve-RcloneInstallDir {
  param([string]$Arch)
  $plan = Get-InstallDirPlan $Arch
  $script:InstallDir = $plan.Path
  $script:NeedsElevation = [bool]$plan.NeedsElevation
  $script:ElevationLabel = [string]$plan.Label
  return $plan
}

function Invoke-RcloneInstall {
  $arch = Get-PlatformArch

  $resolution = $null
  $requested = ''
  if ($script:BetaRequested) {
    $script:IsBeta = $true
    if ($script:LegacyWindows -and -not $script:AllowUnsupported) {
      throw "the Rclone beta channel is not supported on Windows 7 or another pre-Windows 10 release by default: the beta is a rolling build newer than the newest release tested there (v$($script:LegacyWindowsLastSupported)). Pass -AllowUnsupported to try it anyway."
    }
    Write-Note 'resolving the latest beta build from beta.rclone.org'
    $resolution = Resolve-RcloneBetaAsset $arch
  } else {
    $script:IsBeta = $false
    $latestRequested = [string]::IsNullOrEmpty($script:Version) -or $script:Version -eq 'latest'
    if ($latestRequested) {
      if ($script:LegacyWindows -and -not $script:AllowUnsupported) {
        $script:Version = $script:LegacyWindowsLastSupported
        Write-Warn "Windows 7 or another pre-Windows 10 release detected: pinning 'latest' to the newest release tested there, v$($script:LegacyWindowsLastSupported); v$($script:LegacyWindowsFirstUnsupported) and newer crash on launch there. Pass -AllowUnsupported to install the actual latest release."
      } else {
        Write-Note 'resolving the latest Rclone release'
        $script:Version = Resolve-LatestTag
      }
    }

    $requested = $script:Version.Trim()
    if ($requested.StartsWith('v') -or $requested.StartsWith('V')) { $requested = $requested.Substring(1) }
    if ([string]::IsNullOrEmpty($requested) -or $requested -notmatch '^[0-9.]+$' -or $requested.StartsWith('.')) {
      throw "invalid Rclone version: '$requested'"
    }
    $script:Version = $requested

    if ($script:LegacyWindows -and (Test-VersionGe $requested $script:LegacyWindowsFirstUnsupported)) {
      if (-not $script:AllowUnsupported) {
        throw "Rclone v$requested is not supported on Windows 7 or another pre-Windows 10 release: the newest release tested there is v$($script:LegacyWindowsLastSupported), and v$($script:LegacyWindowsFirstUnsupported) and newer crash on launch there. Pass -AllowUnsupported to try it anyway."
      }
      Write-Warn "Windows 7 or another pre-Windows 10 release detected: Rclone v$requested is newer than the newest tested release (v$($script:LegacyWindowsLastSupported)) and is expected to fail to start; continuing because -AllowUnsupported was passed."
    }

    $resolution = Resolve-RcloneAsset $requested $arch
  }

  $script:ResolvedVersion = $resolution.Version
  $script:ResolvedAsset = $resolution.Asset
  $script:CrossArch = [bool]$resolution.CrossArch

  if ($script:CrossArch) {
    Write-Warn "no native Windows $arch build of Rclone v$($script:ResolvedVersion) exists; installing the AMD64 build (runs through x64 emulation on Windows on ARM)."
  }
  if (-not $script:IsBeta -and $script:ResolvedVersion -ne $requested) {
    Write-Note "Tag v$requested does not exist; using v$($script:ResolvedVersion) instead."
  }

  Write-Note "resolved Rclone v$($script:ResolvedVersion): $($script:ResolvedAsset)"

  $plan = Resolve-RcloneInstallDir $arch
  $shareDir = Get-ShareDir $script:InstallDir

  if ($script:DryRunMode) {
    Write-DryLine "version=$script:ResolvedVersion"
    Write-DryLine "asset=$script:ResolvedAsset"
    Write-DryLine "url=$($resolution.Url)"
    Write-DryLine "download_proxy=$($script:DownloadProxyPlan.Mode)"
    Write-DryLine "api_proxy=$($script:ApiProxyPlan.Mode)"
    Write-DryLine 'method=binary'
    Write-DryLine 'os=windows'
    Write-DryLine "arch=$arch"
    Write-DryLine "beta=$([int]$script:IsBeta)"
    Write-DryLine "install_dir=$script:InstallDir"
    Write-DryLine "elevation=$($plan.Label)"
    Write-DryLine "bin=$(Join-Path $script:InstallDir 'rclone.exe')"
    if (Test-PathUpdateDisabled) {
      Write-DryLine 'path_update=disabled'
    } else {
      Write-DryLine "path_scope=$(Get-PathScope $script:InstallDir)"
    }
    foreach ($shell in @(Get-RequestedCompletionShells)) {
      if (-not [string]::IsNullOrEmpty($shell)) {
        Write-DryLine "completion.$shell=$(Get-CompletionTarget $shell $shareDir)"
      }
    }
    if ($script:PrintEnvMode) {
      [Console]::Out.WriteLine("RCLONE_VERSION=$script:ResolvedVersion")
      [Console]::Out.WriteLine("RCLONE_BIN=$(Join-Path $script:InstallDir 'rclone.exe')")
      [Console]::Out.WriteLine("RCLONE_DIR=$script:InstallDir")
    }
    if ($script:PrintPathMode) { [Console]::Out.WriteLine($script:InstallDir) }
    return 0
  }

  $pathExistedBefore = $false
  if (-not (Test-PathUpdateDisabled)) {
    try { $pathExistedBefore = Test-PathEntry $script:InstallDir (Get-PathScope $script:InstallDir) } catch { }
  }

  $binPath = Join-Path $script:InstallDir 'rclone.exe'

  if (-not $script:ForceInstall) {
    $current = Get-InstalledRcloneVersion $script:InstallDir
    if ($current) {
      if ($current -eq $script:ResolvedVersion) {
        if (Test-RcloneLayout $script:InstallDir) {
          Write-Note "Rclone v$current is already installed in $script:InstallDir; nothing to do."
          return (Complete-RcloneInstall $current $false $pathExistedBefore)
        }
        Write-Note "repairing the Rclone v$current payload in $script:InstallDir."
      } else {
        if (-not $script:AssumeYes) {
          if (-not (Test-IsInteractive)) {
            throw "Rclone v$current is already installed in $script:InstallDir; pass -Yes to replace it with v$($script:ResolvedVersion) without confirmation."
          }
          if (-not (Read-Confirmation "Rclone v$current is installed in $script:InstallDir. Replace it with v$($script:ResolvedVersion)?")) {
            Write-Note "update cancelled; Rclone v$current remains installed in $script:InstallDir."
            return 0
          }
        }
        Write-Note "replacing Rclone v$current in $script:InstallDir with v$($script:ResolvedVersion)."
      }
    } elseif (Test-RcloneLayout $script:InstallDir) {
      $imageProblem = Get-RcloneImageProblem $binPath
      if (-not [string]::IsNullOrEmpty($imageProblem)) {
        Write-Warn "the existing Rclone installation in $($script:InstallDir) cannot run on this system ($imageProblem); replacing it with v$($script:ResolvedVersion)."
      }
    }
  }

  $script:WorkDir = Join-Path ([IO.Path]::GetTempPath()) ("rclone-install-" + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $script:WorkDir -Force | Out-Null
  $downloadPath = Join-Path $script:WorkDir $script:ResolvedAsset

  Write-Note "downloading $($resolution.Url)"
  Get-RemoteFile $resolution.Url $downloadPath

  $isZip = Test-ZipFile $downloadPath
  if (-not $isZip) {
    Write-Warn "the downloaded file does not look like a zip archive; continuing."
  }

  if ($script:VerifyFile) {
    Test-RcloneDownload $downloadPath $script:ResolvedVersion $script:ResolvedAsset $script:ResolvedVersion $script:IsBeta
  } else {
    Write-Note 'file verification is disabled (-NoVerify).'
  }

  $script:StageDir = Join-Path $script:WorkDir 'stage'
  New-Item -ItemType Directory -Path $script:StageDir -Force | Out-Null

  $extractDir = Join-Path $script:WorkDir 'extract'
  New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
  try {
    Expand-ZipSafely $downloadPath $extractDir
  } catch {
    throw "failed to extract $($script:ResolvedAsset): $($_.Exception.Message)"
  }
  $binSource = ''
  $found = @(Get-ChildItem -LiteralPath $extractDir -Recurse -Force -File -Filter 'rclone.exe' -ErrorAction SilentlyContinue)
  if ($found.Count -gt 0) {
    $binSource = $found[0].FullName
  } else {
    $fallback = @(Get-ChildItem -LiteralPath $extractDir -Recurse -Force -File -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -like 'rclone*' -and $_.Extension -notin @('.md', '.txt') })
    if ($fallback.Count -gt 0) { $binSource = $fallback[0].FullName }
  }
  if ([string]::IsNullOrEmpty($binSource)) {
    throw "could not locate the rclone binary inside $($script:ResolvedAsset)."
  }
  Copy-FileAtomic $binSource (Join-Path $script:StageDir 'rclone.exe')

  $stagedBin = Join-Path $script:StageDir 'rclone.exe'
  Write-Note "Rclone payload staged in $script:StageDir."

  # Smoke test the staged binary before touching an existing installation. This
  # keeps an incompatible release (for example, a build whose runtime needs a
  # newer Windows) from replacing a working rclone.exe.
  $stagedSmoke = Invoke-RcloneSmokeTest $stagedBin
  if (-not $stagedSmoke.Success) {
    if ($script:CrossArch) {
      Write-Warn "the staged $arch build could not be executed on this machine (expected when a cross-architecture fallback is involved): $($stagedSmoke.Detail)"
      Write-Warn 'install emulation support (Windows on ARM x64 emulation) or use a matching architecture.'
    } elseif ($script:LegacyWindows) {
      throw "the Rclone v$($script:ResolvedVersion) binary cannot run on this Windows 7 (or other pre-Windows 10) system ($($stagedSmoke.Detail)). The newest release tested there is v$($script:LegacyWindowsLastSupported); install that version instead. The existing installation was not changed."
    } else {
      throw "the downloaded Rclone v$($script:ResolvedVersion) binary failed to execute ($($stagedSmoke.Detail)); the existing installation was not changed."
    }
  } else {
    Write-Note "staged smoke test passed: $($stagedSmoke.Output)"
  }

  $extrasPlan = $null
  if (Test-RcloneExtrasRequested) {
    $extrasPlan = New-RcloneExtrasPlan $stagedBin $script:WorkDir
  }

  $shareWritable = $false
  $includeExtras = $false
  if ($null -ne $extrasPlan) {
    $shareWritable = Test-CanWriteTo $shareDir
    if ($shareWritable) {
      $includeExtras = $true
    } elseif ($plan.NeedsElevation -or (Test-CanElevate)) {
      $includeExtras = $true
      $script:NeedsElevation = $true
    } else {
      Write-Warn "cannot write to $shareDir; skipping completions."
    }
  }

  $operations = @()
  $roots = @($script:InstallDir)
  $operations += @{ op = 'copy'; source = $stagedBin; destination = $binPath }
  $installedExtras = $false
  $installedShareDir = $shareDir
  if ($includeExtras) {
    $operations += @(Get-RcloneExtrasOperations $extrasPlan $shareDir)
    if ($roots -notcontains $shareDir) { $roots += $shareDir }
    $installedExtras = $true
  }
  if (-not (Test-PathUpdateDisabled)) {
    $operations += @{ op = 'path'; scope = (Get-PathScope $script:InstallDir); value = $script:InstallDir }
  }

  $manifest = @{
    version = 1
    sourceRoot = $script:WorkDir
    roots = $roots
    operations = $operations
  }

  $result = Invoke-WriteManifest $manifest
  if (-not $result.Success -and -not $script:InstallDirExplicit -and -not $script:SystemOnly -and $script:ElevateMode -ne 'always') {
    $reason = 'the privileged write failed'
    if ($result.Cancelled) { $reason = 'UAC was cancelled' }
    $script:InstallDir = Join-Path (Get-UserProgramsDir) 'Rclone'
    $script:NeedsElevation = $false
    $script:ElevationLabel = 'none'
    $pathExistedBefore = $false
    if (-not (Test-PathUpdateDisabled)) {
      try { $pathExistedBefore = Test-PathEntry $script:InstallDir 'User' } catch { }
    }
    $shareDir = Get-ShareDir $script:InstallDir
    Write-Warn "$reason; falling back to $script:InstallDir."

    $fallbackCurrent = Get-InstalledRcloneVersion $script:InstallDir
    if ($fallbackCurrent -and -not $script:ForceInstall -and -not $script:AssumeYes) {
      if (-not (Test-IsInteractive)) {
        throw "Rclone v$fallbackCurrent is already installed in $script:InstallDir; pass -Yes to replace it with v$($script:ResolvedVersion) without confirmation."
      }
      if (-not (Read-Confirmation "Rclone v$fallbackCurrent is installed in $script:InstallDir. Replace it with v$($script:ResolvedVersion)?")) {
        Write-Note "update cancelled; Rclone v$fallbackCurrent remains installed in $script:InstallDir."
        return 0
      }
    }

    $fallbackOperations = @()
    $fallbackRoots = @($script:InstallDir)
    $fallbackOperations += @{ op = 'copy'; source = $stagedBin; destination = (Join-Path $script:InstallDir 'rclone.exe') }
    $fallbackIncludeExtras = $false
    $installedExtras = $false
    $installedShareDir = $shareDir
    if ($null -ne $extrasPlan) {
      if (Test-CanWriteTo $shareDir) {
        $fallbackIncludeExtras = $true
      } else {
        Write-Warn "cannot write to $shareDir; skipping completions."
      }
    }
    if ($fallbackIncludeExtras) {
      $fallbackOperations += @(Get-RcloneExtrasOperations $extrasPlan $shareDir)
      if ($fallbackRoots -notcontains $shareDir) { $fallbackRoots += $shareDir }
      $installedExtras = $true
    }
    if (-not (Test-PathUpdateDisabled)) {
      $fallbackOperations += @{ op = 'path'; scope = 'User'; value = $script:InstallDir }
    }

    $manifest = @{
      version = 1
      sourceRoot = $script:WorkDir
      roots = $fallbackRoots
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

  $binPath = Join-Path $script:InstallDir 'rclone.exe'
  if (-not (Test-RcloneLayout $script:InstallDir)) {
    throw "the write to $script:InstallDir reported success but did not produce rclone.exe."
  }
  if ((Get-Sha256 $binPath) -ne (Get-Sha256 $stagedBin)) {
    throw "the installed rclone.exe in $script:InstallDir does not match the verified archive."
  }

  Write-Note "Rclone binary installed in $script:InstallDir."
  if ($installedExtras) {
    Write-RcloneExtrasSummary $extrasPlan $installedShareDir
  }

  $smoke = Invoke-RcloneSmokeTest $binPath
  if ($smoke.Success) {
    Write-Note "smoke test passed: $($smoke.Output)"
  } elseif ($script:CrossArch) {
    Write-Warn "the installed $arch build could not be executed on this machine (expected when a cross-architecture fallback is involved): $($smoke.Detail)"
    Write-Warn 'install emulation support (Windows on ARM x64 emulation) or use a matching architecture.'
  } else {
    throw "the installed rclone binary failed to execute ($($smoke.Detail))."
  }

  $installedVersion = $smoke.Version
  if ([string]::IsNullOrEmpty($installedVersion)) {
    $installedVersion = $script:ResolvedVersion
  }

  return (Complete-RcloneInstall $installedVersion $true $pathExistedBefore)
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

function Invoke-Main {
  $script:PrintEnvMode = $PrintEnv.IsPresent
  $script:PrintPathMode = $PrintPath.IsPresent
  $script:DryRunMode = $DryRun.IsPresent
  $script:NoElevateMode = $NoElevate.IsPresent -or $NoEscalate.IsPresent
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

  if ($script:ElevateMode) { $script:ElevateMode = $script:ElevateMode.ToLowerInvariant() }
  if (@('auto', 'never', 'always') -notcontains $script:ElevateMode) {
    throw "invalid RCLONE_ELEVATE value: '$script:ElevateMode' (use auto, never, or always)"
  }

  if ($System.IsPresent) {
    if ($script:NoElevateMode -or $script:ElevateMode -eq 'never') {
      throw 'cannot combine -System with -NoElevate (or RCLONE_ELEVATE=never).'
    }
    $script:ElevateMode = 'always'
  }
  if ($User.IsPresent) {
    if ($System.IsPresent) { throw 'cannot combine -User with -System.' }
    if ($script:InstallDirExplicit) { throw 'cannot combine -User with -InstallDir (or RCLONE_INSTALL_DIR).' }
    if ($Elevate.IsPresent -or $Escalate.IsPresent -or $script:ElevateMode -eq 'always') { throw 'cannot combine -User with -Elevate (or RCLONE_ELEVATE=always).' }
    $script:ElevateMode = 'never'
  }
  if ($Elevate.IsPresent -or $Escalate.IsPresent) { $script:ElevateMode = 'always' }
  if ($script:NoElevateMode) { $script:ElevateMode = 'never' }

  if ([string]::IsNullOrEmpty($script:ElevationToolArg)) { $script:ElevationToolArg = 'auto' }
  $script:ElevationToolArg = $script:ElevationToolArg.ToLowerInvariant()
  if (@('sudo', 'run0', 'doas', 'pfexec') -contains $script:ElevationToolArg) {
    throw "-ElevationTool $($script:ElevationToolArg) is not available on Windows: elevation uses UAC. Use -ElevationTool auto (or uac)."
  }
  if (@('auto', 'uac') -notcontains $script:ElevationToolArg) {
    throw "invalid elevation tool '$script:ElevationToolArg' (use auto or uac on Windows)"
  }
  if ($script:ElevationToolArg -ne 'auto' -and ($script:NoElevateMode -or $script:ElevateMode -eq 'never')) {
    throw 'cannot combine -ElevationTool with -NoElevate (or RCLONE_ELEVATE=never).'
  }

  if ($script:BetaRequested) {
    $betaVersion = $script:Version.Trim()
    if ($betaVersion.StartsWith('v') -or $betaVersion.StartsWith('V')) { $betaVersion = $betaVersion.Substring(1) }
    if (-not [string]::IsNullOrEmpty($betaVersion) -and $betaVersion -ne 'latest') {
      throw "cannot combine -Beta with a pinned version ('$betaVersion'): the beta channel is rolling and unversioned. Drop the version or -Beta."
    }
  }

  if ($Uninstall.IsPresent) {
    if ($script:PrintEnvMode) { throw 'cannot combine -Uninstall with -PrintEnv.' }
    if ($script:PrintPathMode) { throw 'cannot combine -Uninstall with -PrintPath.' }
    if ($script:VersionExplicit) { throw 'version arguments are not valid with -Uninstall.' }
    if ($script:BetaRequested) { throw 'cannot combine -Uninstall with -Beta.' }
  }

  if ([string]::IsNullOrEmpty($script:MethodArg)) { $script:MethodArg = 'auto' }
  $script:MethodArg = $script:MethodArg.ToLowerInvariant()
  if ($script:MethodArg -eq 'dpkg') { $script:MethodArg = 'deb' }
  if (@('auto', 'binary') -notcontains $script:MethodArg) {
    if (@('pkg', 'deb', 'rpm') -contains $script:MethodArg) {
      throw "-Method $($script:MethodArg) is not available on Windows: 'pkg' is the Termux package method and 'deb'/'rpm' are the Linux package methods. Use -Method binary (the official Windows zip)."
    }
    throw "invalid method '$script:MethodArg' (use auto or binary on Windows)"
  }

  $verifyEnv = Get-EnvValue 'RCLONE_VERIFY' '1'
  if ($NoVerify.IsPresent) {
    $script:VerifyFile = $false
  } elseif ($Verify.IsPresent) {
    $script:VerifyFile = $true
  } else {
    $script:VerifyFile = Test-Truthy $verifyEnv
  }

  $forceEnv = Get-EnvValue 'RCLONE_FORCE' '0'
  if ($NoForce.IsPresent) {
    $script:ForceInstall = $false
  } elseif ($Force.IsPresent) {
    $script:ForceInstall = $true
  } else {
    $script:ForceInstall = Test-Truthy $forceEnv
  }

  if (-not $script:AssumeYes) {
    $script:AssumeYes = Test-Truthy (Get-EnvValue 'RCLONE_YES' '0')
  }

  if ([string]::IsNullOrEmpty($script:DownloaderName)) { $script:DownloaderName = 'auto' }

  if (-not [string]::IsNullOrEmpty($script:CompletionsArg)) {
    $completionValue = $script:CompletionsArg.ToLowerInvariant()
    if (@('none', 'off', 'false', '0') -contains $completionValue) {
      $script:CompletionsArg = ''
      $script:CompletionsOff = $true
    } elseif ($completionValue -ne 'auto') {
      $normalized = @(Normalize-Completions $script:CompletionsArg)
      $script:CompletionsArg = ($normalized -join ' ')
    }
  }

  $arch = Get-PlatformArch
  if ($Uninstall.IsPresent) {
    if ([string]::IsNullOrEmpty($script:CompletionsArg) -or $script:CompletionsArg -eq 'auto') {
      $script:CompletionsArg = 'all'
    }
    $plan = Resolve-RcloneInstallDir $arch

    if (-not $script:InstallDirExplicit -and -not $script:UserOnly -and -not $script:SystemOnly) {
      $userDir = Join-Path (Get-UserProgramsDir) 'Rclone'
      $plannedBin = Join-Path $script:InstallDir 'rclone.exe'
      $userBin = Join-Path $userDir 'rclone.exe'
      if (-not (Test-Path -LiteralPath $plannedBin) -and (Test-Path -LiteralPath $userBin)) {
        $script:InstallDir = $userDir
        $script:NeedsElevation = $false
        $script:ElevationLabel = 'none'
      }
    }
    return (Invoke-RcloneUninstall)
  }

  return (Invoke-RcloneInstall)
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
