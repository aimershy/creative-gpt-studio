[CmdletBinding()]
param(
    [string]$TargetRoot = (Join-Path $HOME '.gemini\config\skills'),
    [string]$Branch = 'main',
    [switch]$SkipDependencyInstall,
    [switch]$SkipDoctor
)

$ErrorActionPreference = 'Stop'

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

try {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [Console]::OutputEncoding = $utf8NoBom
    $OutputEncoding = $utf8NoBom
} catch {}

$destDir = Join-Path $TargetRoot 'creative-gpt-studio'
New-Item -ItemType Directory -Path (Join-Path $destDir 'references') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $destDir 'scripts') -Force | Out-Null

$files = @(
    @{ Rel = 'SKILL.md'; Remote = 'skills/creative-gpt-studio/SKILL.md' },
    @{ Rel = 'references\brief-video.md'; Remote = 'skills/creative-gpt-studio/references/brief-video.md' },
    @{ Rel = 'references\brief-ppt.md'; Remote = 'skills/creative-gpt-studio/references/brief-ppt.md' },
    @{ Rel = 'references\brief-code.md'; Remote = 'skills/creative-gpt-studio/references/brief-code.md' },
    @{ Rel = 'scripts\dispatch-production.ps1'; Remote = 'skills/creative-gpt-studio/scripts/dispatch-production.ps1' },
    @{ Rel = 'scripts\export-codex-transcript.ps1'; Remote = 'skills/creative-gpt-studio/scripts/export-codex-transcript.ps1' }
)

$localSkillRoot = $null
if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
    $candidate = Join-Path $PSScriptRoot 'skills\creative-gpt-studio'
    if (Test-Path -LiteralPath (Join-Path $candidate 'SKILL.md') -PathType Leaf) {
        $localSkillRoot = $candidate
    }
}

if ($localSkillRoot) {
    Write-Host "Installing creative-gpt-studio from local repo: $localSkillRoot"
    foreach ($f in $files) {
        Copy-Item -LiteralPath (Join-Path $localSkillRoot $f.Rel) -Destination (Join-Path $destDir $f.Rel) -Force
    }
} else {
    $baseUrl = "https://raw.githubusercontent.com/aimershy/creative-gpt-studio/$Branch"
    Write-Host "Downloading creative-gpt-studio from GitHub ($Branch)..."
    foreach ($f in $files) {
        Invoke-WebRequest -UseBasicParsing -Uri "$baseUrl/$($f.Remote)" -OutFile (Join-Path $destDir $f.Rel)
    }
}
Write-Host "Installed creative-gpt-studio to: $destDir"

if (-not $SkipDependencyInstall) {
    $gptRunner = Join-Path $TargetRoot 'gpt-delegate\scripts\run-codex.ps1'
    if (-not (Test-Path -LiteralPath $gptRunner -PathType Leaf)) {
        Write-Host 'Dependency gpt-delegate not found; installing from GitHub...'
        $depUrl = 'https://raw.githubusercontent.com/aimershy/gpt-delegate/main/install.ps1'
        $depCode = Invoke-RestMethod -UseBasicParsing -Uri $depUrl
        $depSb = [ScriptBlock]::Create($depCode)
        & $depSb -TargetRoot $TargetRoot -SkipDoctor
    } else {
        Write-Host 'Dependency gpt-delegate is already installed.'
    }
}

if (-not $SkipDoctor) {
    $dispatchPath = Join-Path $destDir 'scripts\dispatch-production.ps1'
    Write-Host 'Running studio self-check (-Doctor)...'
    try {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $dispatchPath -Doctor
        if ($LASTEXITCODE -eq 0) {
            Write-Host 'Ready: creative-gpt-studio stack verified.'
        } else {
            Write-Warning "Install completed, but studio self-check exited with code $LASTEXITCODE. Ensure Codex is installed/logged in, then run: powershell -NoProfile -ExecutionPolicy Bypass -File `"$dispatchPath`" -Doctor"
        }
    } catch {
        Write-Warning "Install completed, but self-check failed: $($_.Exception.Message)"
    }
}
