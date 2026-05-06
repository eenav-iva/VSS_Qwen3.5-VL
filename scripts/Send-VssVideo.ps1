param(
    [Parameter(Mandatory = $true)]
    [string]$VideoPath,

    [string]$HostOrUrl = "3.15.151.25",

    [string]$Prompt = "",

    [string]$SummaryEndpoint = "",

    [string]$VstBaseUrl = "",

    [string]$Token = $env:VSS_API_TOKEN,

    [string]$OutDir = "runs\vss_remote_upload",

    [int]$TimeoutSec = 900,

    [switch]$SkipSummary,

    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$Client = Join-Path $ScriptDir "vss_upload_summarize.py"

if (-not (Test-Path -LiteralPath $Client)) {
    throw "Missing Python client: $Client"
}

$BundledPython = Join-Path $env:USERPROFILE ".cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe"
if (Test-Path -LiteralPath $BundledPython) {
    $Python = $BundledPython
} else {
    $PythonCmd = Get-Command py -ErrorAction SilentlyContinue
    if ($PythonCmd) {
        $Python = $PythonCmd.Source
        $PyPrefix = @("-3")
    } else {
        $PythonCmd = Get-Command python -ErrorAction SilentlyContinue
        if (-not $PythonCmd) {
            throw "Python was not found. Install Python or run from Codex where the bundled runtime exists."
        }
        $Python = $PythonCmd.Source
        $PyPrefix = @()
    }
}

if (-not $PyPrefix) {
    $PyPrefix = @()
}

$ResolvedVideo = (Resolve-Path -LiteralPath $VideoPath).Path
$ResolvedOutDir = Join-Path $RepoRoot $OutDir

$ArgsList = @()
$ArgsList += $PyPrefix
$ArgsList += @(
    $Client,
    "--agent-url", $HostOrUrl,
    "--video", $ResolvedVideo,
    "--out-dir", $ResolvedOutDir,
    "--timeout", $TimeoutSec.ToString()
)

if ($Prompt) {
    $ArgsList += @("--prompt", $Prompt)
}

if ($SummaryEndpoint) {
    $ArgsList += @("--summary-endpoint", $SummaryEndpoint)
}

if ($VstBaseUrl) {
    $ArgsList += @("--vst-base-url", $VstBaseUrl)
}

if ($Token) {
    $ArgsList += @("--token", $Token)
}

if ($SkipSummary) {
    $ArgsList += "--skip-summary"
}

if ($DryRun) {
    $ArgsList += "--dry-run"
}

Write-Host "Using Python: $Python"
Write-Host "Target VSS:   $HostOrUrl"
Write-Host "Video:        $ResolvedVideo"

& $Python @ArgsList
exit $LASTEXITCODE

<#
Examples:

.\scripts\Send-VssVideo.ps1 `
  -HostOrUrl 3.15.151.25 `
  -VideoPath "C:\path\to\camera_1.mp4"

If the upload URL returned by VSS points at localhost or an internal address,
override the VST upload base:

.\scripts\Send-VssVideo.ps1 `
  -HostOrUrl http://3.15.151.25:8000 `
  -VstBaseUrl http://3.15.151.25:30888 `
  -VideoPath "C:\path\to\camera_1.mp4"

Use -DryRun to discover endpoints and write a run plan without uploading bytes.
#>
