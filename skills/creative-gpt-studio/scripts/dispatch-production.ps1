[CmdletBinding()]
param(
    [string]$ProjectDir,
    [string]$BriefFile,
    [string]$FeedbackFile,
    [ValidateSet('host-gpt', 'vm')]
    [string]$Target = 'host-gpt',
    [ValidateSet('read-only', 'workspace-write', 'danger-full-access')]
    [string]$Sandbox = 'workspace-write',
    [ValidateSet('auto', 'accept-edits', 'plan')]
    [string]$VmMode = 'auto',
    [string]$VmWorkDir,
    [string]$Model,
    [string]$CodexSessionId,
    [string]$VmTimeout = '15m',
    [switch]$ResumeLast,
    [string]$ConversationId,
    [switch]$Ephemeral,
    [switch]$Doctor
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
try {
    [Console]::InputEncoding = $utf8NoBom
    [Console]::OutputEncoding = $utf8NoBom
    $OutputEncoding = $utf8NoBom
} catch {}

$skillsRoot = Join-Path $HOME '.gemini\config\skills'
$hostGptRunner = Join-Path $skillsRoot 'gpt-delegate\scripts\run-codex.ps1'
$vmRunner = Join-Path $skillsRoot 'vm-agy-delegate\scripts\run-vm-agy.ps1'

function Get-PropValue {
    param(
        [object]$Obj,
        [string]$Name
    )
    if ($null -eq $Obj) { return $null }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

if ($Doctor) {
    $hostOk = $false
    Write-Output '=== creative-gpt-studio Doctor ==='
    Write-Output '[1/2] Checking Host GPT (gpt-delegate)...'
    if (Test-Path -LiteralPath $hostGptRunner -PathType Leaf) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $hostGptRunner -Doctor
            $hostExit = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($hostExit -eq 0) {
            $hostOk = $true
            Write-Output 'HostGPT: OK'
        } else {
            Write-Output "HostGPT: FAILED (exit $hostExit)"
        }
    } else {
        Write-Output "HostGPT: MISSING ($hostGptRunner)"
        Write-Output 'Install dependency via: irm https://raw.githubusercontent.com/aimershy/gpt-delegate/main/install.ps1 | iex'
    }

    Write-Output '[2/2] Checking Optional VM Antigravity (vm-agy-delegate)...'
    if (Test-Path -LiteralPath $vmRunner -PathType Leaf) {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $vmRunner -Doctor
            $vmExit = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($vmExit -eq 0) {
            Write-Output 'VmAgy: OK'
        } else {
            Write-Output "VmAgy: NOT READY (optional, exit $vmExit)"
        }
    } else {
        Write-Output 'VmAgy: NOT INSTALLED (optional)'
    }

    if ($hostOk) {
        Write-Output 'StudioDoctor: OK'
        exit 0
    }
    Write-Output 'StudioDoctor: FAILED (HostGPT is required)'
    exit 1
}

if ([string]::IsNullOrWhiteSpace($ProjectDir)) {
    throw 'ProjectDir is required.'
}
if (-not (Test-Path -LiteralPath $ProjectDir -PathType Container)) {
    throw "ProjectDir does not exist: $ProjectDir"
}
$resolvedProjectDir = (Resolve-Path -LiteralPath $ProjectDir).Path

if ([string]::IsNullOrWhiteSpace($BriefFile)) {
    $BriefFile = Join-Path $resolvedProjectDir 'creative-brief.md'
}

$useFeedback = -not [string]::IsNullOrWhiteSpace($FeedbackFile)
$activePromptPath = if ($useFeedback) { $FeedbackFile } else { $BriefFile }
if (-not (Test-Path -LiteralPath $activePromptPath -PathType Leaf)) {
    throw "Prompt/brief file does not exist: $activePromptPath"
}
$resolvedPromptPath = (Resolve-Path -LiteralPath $activePromptPath).Path
$promptCheck = [System.IO.File]::ReadAllText($resolvedPromptPath, $utf8NoBom)
if ([string]::IsNullOrWhiteSpace($promptCheck)) {
    throw "Prompt/brief file is empty: $resolvedPromptPath"
}

$stateDir = Join-Path $resolvedProjectDir '.creative-studio'
New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
$statePath = Join-Path $stateDir 'state.json'

$lastRound = 0
$savedConvId = ''
$historyList = New-Object System.Collections.Generic.List[object]

if (Test-Path -LiteralPath $statePath -PathType Leaf) {
    $rawState = [System.IO.File]::ReadAllText($statePath, $utf8NoBom)
    if (-not [string]::IsNullOrWhiteSpace($rawState)) {
        try {
            $stateObj = $rawState | ConvertFrom-Json
            $lr = Get-PropValue $stateObj 'LastRound'
            if ($null -ne $lr) { $lastRound = [int]$lr }
            $sc = Get-PropValue $stateObj 'LastConversationId'
            if (-not [string]::IsNullOrWhiteSpace($sc)) { $savedConvId = $sc.ToString() }
            $hist = Get-PropValue $stateObj 'History'
            if ($null -ne $hist) {
                foreach ($h in @($hist)) {
                    $historyList.Add($h)
                }
            }
        } catch {
            Write-Warning "Could not parse existing state.json; starting fresh round counter."
        }
    }
}

$round = $lastRound + 1
$roundLabel = '{0:D2}' -f $round
$replyFile = Join-Path $stateDir "round-$roundLabel-reply.md"
$transcriptFile = ''
$resumeCmd = ''
$resumeLauncher = ''
$shouldResume = $ResumeLast.IsPresent -or $useFeedback

$runExit = 1
$detectedConvId = $savedConvId

if ($Target -eq 'host-gpt') {
    if (-not (Test-Path -LiteralPath $hostGptRunner -PathType Leaf)) {
        throw "Missing dependency gpt-delegate runner: $hostGptRunner. Install via: irm https://raw.githubusercontent.com/aimershy/gpt-delegate/main/install.ps1 | iex"
    }
    $invokeArgs = New-Object System.Collections.Generic.List[string]
    $invokeArgs.Add('-NoProfile')
    $invokeArgs.Add('-ExecutionPolicy')
    $invokeArgs.Add('Bypass')
    $invokeArgs.Add('-File')
    $invokeArgs.Add($hostGptRunner)
    $invokeArgs.Add('-WorkDir')
    $invokeArgs.Add($resolvedProjectDir)
    $invokeArgs.Add('-PromptFile')
    $invokeArgs.Add($resolvedPromptPath)
    $invokeArgs.Add('-Sandbox')
    $invokeArgs.Add($Sandbox)
    $invokeArgs.Add('-OutputLastMessageFile')
    $invokeArgs.Add($replyFile)
    if (-not [string]::IsNullOrWhiteSpace($Model)) {
        $invokeArgs.Add('-Model')
        $invokeArgs.Add($Model)
    }
    if (-not [string]::IsNullOrWhiteSpace($CodexSessionId)) {
        $invokeArgs.Add('-ResumeSessionId')
        $invokeArgs.Add($CodexSessionId)
    } elseif ($shouldResume) {
        $invokeArgs.Add('-ResumeLast')
    }
    if ($Ephemeral.IsPresent) {
        $invokeArgs.Add('-Ephemeral')
    }

    $argArr = $invokeArgs.ToArray()
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & powershell @argArr | ForEach-Object {
            if ($null -ne $_) {
                $lineStr = $_.ToString()
                Write-Output $lineStr
                if ($lineStr -match '^CodexSessionId:\s*([0-9a-fA-F-]+)') {
                    $detectedConvId = $matches[1].Trim()
                } elseif (-not $detectedConvId -and $lineStr -match '^session id:\s*([0-9a-fA-F-]+)') {
                    $detectedConvId = $matches[1].Trim()
                } elseif ($lineStr -match '^ResumeCommand:\s*(.+)$') {
                    $resumeCmd = $matches[1].Trim()
                }
            }
        }
        $runExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }

    $exporterPath = Join-Path $PSScriptRoot 'export-codex-transcript.ps1'
    if (-not $Ephemeral.IsPresent -and -not [string]::IsNullOrWhiteSpace($detectedConvId) -and (Test-Path -LiteralPath $exporterPath -PathType Leaf)) {
        $candidateTranscript = Join-Path $stateDir "round-$roundLabel-transcript.md"
        try {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $exporterPath -SessionId $detectedConvId -OutputFile $candidateTranscript -PromptSummaryPath $resolvedPromptPath
            if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $candidateTranscript -PathType Leaf)) {
                $transcriptFile = $candidateTranscript
            }
        } catch {
            Write-Warning "Transcript export failed: $($_.Exception.Message)"
        }
    }

    if (-not $Ephemeral.IsPresent -and -not [string]::IsNullOrWhiteSpace($detectedConvId)) {
        $codexExeForLauncher = 'codex'
        if ($resumeCmd -match '&\s*"([^"]+)"') {
            $codexExeForLauncher = $matches[1]
        }
        $candidateLauncher = Join-Path $stateDir 'resume-gpt.cmd'
        $cmdLines = @(
            '@echo off',
            'chcp 65001 >nul',
            "cd /d `"$resolvedProjectDir`"",
            "`"$codexExeForLauncher`" resume $detectedConvId"
        ) -join "`r`n"
        [System.IO.File]::WriteAllText($candidateLauncher, ($cmdLines + "`r`n"), $utf8NoBom)
        $resumeLauncher = $candidateLauncher
    }
} else {
    if (-not (Test-Path -LiteralPath $vmRunner -PathType Leaf)) {
        throw "Missing optional vm-agy-delegate runner: $vmRunner"
    }
    $invokeArgs = New-Object System.Collections.Generic.List[string]
    $invokeArgs.Add('-NoProfile')
    $invokeArgs.Add('-ExecutionPolicy')
    $invokeArgs.Add('Bypass')
    $invokeArgs.Add('-File')
    $invokeArgs.Add($vmRunner)
    $invokeArgs.Add('-PromptFile')
    $invokeArgs.Add($resolvedPromptPath)
    $invokeArgs.Add('-Mode')
    $invokeArgs.Add($VmMode)
    $invokeArgs.Add('-Timeout')
    $invokeArgs.Add($VmTimeout)
    $invokeArgs.Add('-OutputLastMessageFile')
    $invokeArgs.Add($replyFile)
    if (-not [string]::IsNullOrWhiteSpace($VmWorkDir)) {
        $invokeArgs.Add('-RemoteWorkDir')
        $invokeArgs.Add($VmWorkDir)
    }
    if (-not [string]::IsNullOrWhiteSpace($Model)) {
        $invokeArgs.Add('-Model')
        $invokeArgs.Add($Model)
    }
    if (-not [string]::IsNullOrWhiteSpace($ConversationId)) {
        $invokeArgs.Add('-ConversationId')
        $invokeArgs.Add($ConversationId)
    } elseif ($shouldResume -and -not [string]::IsNullOrWhiteSpace($savedConvId)) {
        $invokeArgs.Add('-ConversationId')
        $invokeArgs.Add($savedConvId)
    } elseif ($shouldResume) {
        $invokeArgs.Add('-Continue')
    }

    $argArr = $invokeArgs.ToArray()
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $vmOut = & powershell @argArr
        $runExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    foreach ($line in @($vmOut)) {
        if ($null -eq $line) { continue }
        $text = $line.ToString()
        Write-Output $text
        if ($text -match '^ConversationId:\s*(\S+)') {
            $detectedConvId = $matches[1].Trim()
        }
    }
}

$statusText = if ($runExit -eq 0) { 'SUCCESS' } else { 'FAILED' }
$entry = [ordered]@{
    Round          = $round
    Kind           = if ($useFeedback) { 'revision' } else { 'production' }
    Target         = $Target
    PromptFile     = $resolvedPromptPath
    ReplyFile      = $replyFile
    TranscriptFile = $transcriptFile
    ResumeLauncher = $resumeLauncher
    ConversationId = $detectedConvId
    ResumeCommand  = $resumeCmd
    ExitCode       = $runExit
    Status         = $statusText
    Timestamp      = (Get-Date).ToString('o')
}
$historyList.Add($entry)

$newState = [ordered]@{
    ProjectDir         = $resolvedProjectDir
    BriefFile          = $BriefFile
    LastTarget         = $Target
    LastRound          = $round
    LastConversationId = $detectedConvId
    LastTranscriptFile = $transcriptFile
    LastResumeLauncher = $resumeLauncher
    LastResumeCommand  = $resumeCmd
    LastStatus         = $statusText
    LastReplyFile      = $replyFile
    History            = $historyList.ToArray()
}
[System.IO.File]::WriteAllText($statePath, ($newState | ConvertTo-Json -Depth 6), $utf8NoBom)

Write-Output '=== Dispatch Summary ==='
Write-Output "Round: $roundLabel ($(if ($useFeedback) { 'revision' } else { 'production' }))"
Write-Output "Target: $Target"
Write-Output "Status: $statusText (exit $runExit)"
if (-not [string]::IsNullOrWhiteSpace($detectedConvId)) {
    Write-Output "ConversationId: $detectedConvId"
}
if (-not [string]::IsNullOrWhiteSpace($transcriptFile)) {
    Write-Output "TranscriptFile: $transcriptFile"
}
if (-not [string]::IsNullOrWhiteSpace($resumeLauncher)) {
    Write-Output "ResumeLauncher: $resumeLauncher"
}
if (-not [string]::IsNullOrWhiteSpace($resumeCmd)) {
    Write-Output "ResumeCommand: $resumeCmd"
}
Write-Output "ReplyFile: $replyFile"
Write-Output "StateFile: $statePath"

exit $runExit
