[CmdletBinding()]
param(
    [string]$SessionId,
    [string]$RolloutFile,
    [Parameter(Mandatory = $true)]
    [string]$OutputFile,
    [string]$PromptSummaryPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
try {
    [Console]::OutputEncoding = $utf8NoBom
    $OutputEncoding = $utf8NoBom
} catch {}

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

function Resolve-RolloutPath {
    param(
        [string]$Sid,
        [string]$ExplicitPath
    )
    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) {
        if (-not (Test-Path -LiteralPath $ExplicitPath -PathType Leaf)) {
            throw "RolloutFile does not exist: $ExplicitPath"
        }
        return (Resolve-Path -LiteralPath $ExplicitPath).Path
    }
    if ([string]::IsNullOrWhiteSpace($Sid)) {
        throw 'Provide either -SessionId or -RolloutFile.'
    }
    $sessionsRoot = Join-Path $HOME '.codex\sessions'
    if (-not (Test-Path -LiteralPath $sessionsRoot -PathType Container)) {
        throw "Codex sessions directory not found: $sessionsRoot"
    }
    $found = Get-ChildItem -Path $sessionsRoot -Recurse -File -Filter "*$Sid*.jsonl" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1
    if ($null -eq $found) {
        throw "No rollout JSONL found matching session id '$Sid' under $sessionsRoot"
    }
    return $found.FullName
}

function Extract-MessageText {
    param([object]$Content)
    if ($null -eq $Content) { return '' }
    if ($Content -is [string]) { return $Content.Trim() }
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($block in @($Content)) {
        if ($null -eq $block) { continue }
        $t = Get-PropValue $block 'text'
        if (-not [string]::IsNullOrEmpty($t)) {
            $parts.Add($t.ToString())
        }
    }
    return ($parts -join "`n").Trim()
}

function Shorten-OneLine {
    param(
        [string]$Text,
        [int]$MaxLen = 160
    )
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $oneLine = ($Text -replace "`r|`n", ' ' -replace '\s+', ' ').Trim()
    if ($oneLine.Length -gt $MaxLen) {
        return $oneLine.Substring(0, $MaxLen) + '...'
    }
    return $oneLine
}

$resolvedRollout = Resolve-RolloutPath -Sid $SessionId -ExplicitPath $RolloutFile

$metaId = $SessionId
$metaCwd = ''
$metaTime = ''
$metaSource = ''
$metaCliVer = ''

$userMessages = New-Object System.Collections.Generic.List[string]
$traceItems = New-Object System.Collections.Generic.List[string]
$assistantMessages = New-Object System.Collections.Generic.List[string]

$skipRegex = '"type":"(token_count|token_usage_record|world_state|custom_tool_call_output|function_call_output|reasoning)"'

foreach ($line in [System.IO.File]::ReadLines($resolvedRollout, $utf8NoBom)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    if ($line -match $skipRegex) { continue }
    if ($line -notmatch '"type":"(session_meta|response_item)"') { continue }

    try {
        $obj = $line | ConvertFrom-Json
    } catch {
        continue
    }

    $topType = Get-PropValue $obj 'type'
    $payload = Get-PropValue $obj 'payload'
    if ($null -eq $payload) { continue }

    if ($topType -eq 'session_meta') {
        $idVal = Get-PropValue $payload 'id'
        if ($idVal) { $metaId = $idVal.ToString() }
        $cwdVal = Get-PropValue $payload 'cwd'
        if ($cwdVal) { $metaCwd = $cwdVal.ToString() }
        $tsVal = Get-PropValue $payload 'timestamp'
        if ($tsVal) { $metaTime = $tsVal.ToString() }
        $srcVal = Get-PropValue $payload 'source'
        if ($null -ne $srcVal) {
            if ($srcVal -is [string]) { $metaSource = $srcVal }
            else { $metaSource = ($srcVal | ConvertTo-Json -Compress) }
        }
        $cliVal = Get-PropValue $payload 'cli_version'
        if ($cliVal) { $metaCliVer = $cliVal.ToString() }
        continue
    }

    if ($topType -eq 'response_item') {
        $pType = Get-PropValue $payload 'type'
        if ($pType -eq 'message') {
            $role = Get-PropValue $payload 'role'
            $text = Extract-MessageText (Get-PropValue $payload 'content')
            if ([string]::IsNullOrWhiteSpace($text)) { continue }
            # Skip base64 blobs if ever embedded directly in text
            if ($text.Length -gt 2000 -and $text -match '[A-Za-z0-9+/]{300,}={0,2}') {
                $text = '（已过滤大段编码/图片数据）'
            }
            if ($role -eq 'user') {
                # Ignore synthetic environment/agent wrappers if any
                if ($text -notmatch '^<environment_context>' -and $text -notmatch '^<permissions' -and $text -notmatch '^# AGENTS\.md instructions') {
                    $userMessages.Add($text)
                }
            } elseif ($role -eq 'assistant') {
                $assistantMessages.Add($text)
                $traceItems.Add("**GPT**：`n`n$text")
            }
        } elseif ($pType -eq 'custom_tool_call' -or $pType -eq 'function_call') {
            $toolName = (Get-PropValue $payload 'name')
            if (-not $toolName) { $toolName = $pType }
            $rawInput = Get-PropValue $payload 'input'
            if ($null -eq $rawInput) { $rawInput = Get-PropValue $payload 'arguments' }
            $rawInputStr = if ($rawInput -is [string]) { $rawInput } elseif ($null -ne $rawInput) { ($rawInput | ConvertTo-Json -Compress) } else { '' }
            $summary = ''
            if ($rawInputStr -match '\*\*\* (?:Add|Update|Delete) File:\s*([^\r\n\\"]+)') {
                $summary = "文件操作：$($matches[1].Trim())"
            } elseif ($rawInputStr -match '"cmd"\s*:\s*"([^"]+)"') {
                $summary = Shorten-OneLine $matches[1] 140
            } elseif ($rawInputStr -match '"command"\s*:\s*"([^"]+)"') {
                $summary = Shorten-OneLine $matches[1] 140
            } elseif ($rawInputStr -match '[A-Za-z0-9+/]{200,}') {
                $summary = '（含较长内联数据，已省略）'
            } else {
                $summary = Shorten-OneLine $rawInputStr 140
            }
            if ($summary) {
                $traceItems.Add("- 工具调用 ``$toolName``：$summary")
            } else {
                $traceItems.Add("- 工具调用 ``$toolName``")
            }
        }
    }
}

$codexExe = 'codex'
$vscodeRoot = Join-Path $HOME '.vscode\extensions'
if (Test-Path -LiteralPath $vscodeRoot -PathType Container) {
    $cand = Get-ChildItem -Path $vscodeRoot -Directory -Filter 'openai.chatgpt-*' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1
    if ($cand) {
        $exePath = Join-Path $cand.FullName 'bin\windows-x86_64\codex.exe'
        if (Test-Path -LiteralPath $exePath -PathType Leaf) {
            $codexExe = $exePath
        }
    }
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# Antigravity ↔ GPT 对话与执行记录')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("- **Session ID**：``$metaId``")
if ($metaCwd) { [void]$sb.AppendLine("- **工作目录**：``$metaCwd``") }
if ($metaTime) { [void]$sb.AppendLine("- **开始时间**：$metaTime") }
if ($metaSource) { [void]$sb.AppendLine("- **会话来源**：``$metaSource``") }
if ($metaCliVer) { [void]$sb.AppendLine("- **Codex 版本**：``$metaCliVer``") }
[void]$sb.AppendLine("- **原始记录**：``$resolvedRollout``")
if ($metaId) {
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('> **想直接和 GPT 接着聊？** 双击同目录的 `resume-gpt.cmd`，或在 PowerShell 运行：')
    [void]$sb.AppendLine('> ```powershell')
    [void]$sb.AppendLine("> & `"$codexExe`" resume $metaId")
    [void]$sb.AppendLine('> ```')
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 1. Antigravity 发出的任务指令')
[void]$sb.AppendLine('')
if ($userMessages.Count -eq 0) {
    [void]$sb.AppendLine('（未提取到用户指令）')
} else {
    foreach ($u in $userMessages) {
        if ($u.Length -gt 1200 -and -not [string]::IsNullOrWhiteSpace($PromptSummaryPath)) {
            $preview = $u.Substring(0, 600).TrimEnd()
            [void]$sb.AppendLine($preview)
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine("...（指令较长，完整内容请见：``$PromptSummaryPath``）")
        } else {
            [void]$sb.AppendLine($u)
        }
        [void]$sb.AppendLine('')
    }
}

[void]$sb.AppendLine('## 2. GPT 执行与对话轨迹')
[void]$sb.AppendLine('')
if ($traceItems.Count -eq 0) {
    [void]$sb.AppendLine('（未提取到执行轨迹）')
} else {
    foreach ($item in $traceItems) {
        [void]$sb.AppendLine($item)
        [void]$sb.AppendLine('')
    }
}

[void]$sb.AppendLine('## 3. GPT 最终回复')
[void]$sb.AppendLine('')
if ($assistantMessages.Count -gt 0) {
    [void]$sb.AppendLine($assistantMessages[$assistantMessages.Count - 1])
} else {
    [void]$sb.AppendLine('（未提取到最终回复）')
}

$outParent = Split-Path -Path $OutputFile -Parent
if (-not [string]::IsNullOrWhiteSpace($outParent) -and -not (Test-Path -LiteralPath $outParent -PathType Container)) {
    New-Item -ItemType Directory -Path $outParent -Force | Out-Null
}
[System.IO.File]::WriteAllText($OutputFile, $sb.ToString(), $utf8NoBom)
Write-Output "TranscriptExported: $OutputFile"
