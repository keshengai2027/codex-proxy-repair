@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul
set "CODEX_PROXY_REPAIR_FILE=%~f0"
set "CODEX_PROXY_SKIP_RESTART="
if /I "%~1"=="--no-restart" set "CODEX_PROXY_SKIP_RESTART=1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command "$body = [IO.File]::ReadAllText($env:CODEX_PROXY_REPAIR_FILE, [Text.Encoding]::UTF8); & ([ScriptBlock]::Create(([Regex]::Split($body, '(?m)^# CODEX_PROXY_POWERSHELL\r?$'))[1]))"
set "REPAIR_EXIT=%ERRORLEVEL%"
echo.
pause
exit /b %REPAIR_EXIT%

# CODEX_PROXY_POWERSHELL
$ErrorActionPreference = 'Stop'

function Enable-ProxyInConfigText([string]$text) {
    $tokenPattern = @'
(?x)
    "{3}(?:\\[\s\S]|"(?!"{2})|[^"\\])*?"{3,5}
  | '{3}(?:'(?!'{2})|[^'])*?'{3,5}
  | "(?:\\[^\r\n]|[^"\\\r\n])*"
  | '[^'\r\n]*'
  | \#[^\r\n]*
  | (?<open>[\[{]) | (?<close>[\]}]) | (?<newline>\r?\n) | (?<broken>["'])
'@
    # Ignore section-like text inside multiline strings and arrays.
    $lineStarts = New-Object 'System.Collections.Generic.HashSet[int]'
    [void]$lineStarts.Add(0)
    $depth = 0
    foreach ($token in [regex]::Matches($text, $tokenPattern)) {
        if ($token.Groups['open'].Success) { $depth++ }
        if ($token.Groups['close'].Success) { $depth-- }
        if ($token.Groups['broken'].Success -or $depth -lt 0) {
            throw '无法识别现有 TOML 配置的引号或括号。'
        }
        if ($depth -eq 0 -and $token.Groups['newline'].Success) {
            [void]$lineStarts.Add($token.Index + $token.Length)
        }
    }
    if ($depth -ne 0) { throw '现有配置中有未闭合的括号。' }

    $featureKey = '(?:features|"features"|''features'')'
    $proxyKey = '(?:respect_system_proxy|"respect_system_proxy"|''respect_system_proxy'')'
    $featureHeader = $null
    $settingLine = $null
    $settingPrefix = $null
    $root = $true
    $inFeatures = $false
    $dottedFeatures = $false
    foreach ($line in [regex]::Matches($text, '[^\r\n]+')) {
        if (-not $lineStarts.Contains($line.Index)) { continue }
        $value = $line.Value
        if ($value -cmatch '^[ \t]*\[') {
            $root = $false
            $inFeatures = $value -cmatch "^[ \t]*\[[ \t]*$featureKey[ \t]*\][ \t]*(?:#.*)?$"
            if ($inFeatures) {
                if ($featureHeader) { throw '发现多个 [features] 配置段。' }
                $featureHeader = $line
            } elseif ($value -cmatch "^[ \t]*\[\[?[ \t]*$featureKey[ \t]*(?:\.|\])" -or
                      $value -cmatch '^[^#]*\\[uU][0-9a-fA-F]{4}') {
                throw '现有配置使用了特殊的表名，无法安全定位 [features]。'
            }
            continue
        }
        if ($value -cmatch '^[ \t]*"[^"=]*\\[uU][0-9a-fA-F]{4}[^"=]*"[ \t]*(?:\.|=)' -and ($root -or $inFeatures)) {
            throw '现有配置使用了转义的键名，无法安全定位设置。'
        }
        if ($root -and $value -cmatch "^[ \t]*$featureKey[ \t]*=") {
            throw 'features 使用了内联写法，无法安全自动修改。'
        }
        if ($root -and $value -cmatch "^[ \t]*$featureKey[ \t]*\.") {
            $dottedFeatures = $true
            $prefix = "^[ \t]*$featureKey[ \t]*\.[ \t]*$proxyKey[ \t]*=[ \t]*"
        } elseif ($inFeatures) {
            $prefix = "^[ \t]*$proxyKey[ \t]*=[ \t]*"
        } else {
            continue
        }
        if ($value -cmatch $prefix) {
            if ($settingLine) { throw '发现多个 respect_system_proxy 设置。' }
            $settingLine = $line
            $settingPrefix = $prefix
        }
    }
    if ($featureHeader -and $dottedFeatures) {
        throw '现有配置同时使用了 [features] 和 features. 写法。'
    }
    if ($settingLine) {
        $setting = [regex]::Match($settingLine.Value, "($settingPrefix)(true|false)([ \t]*(?:#.*)?)$")
        if (-not $setting.Success) { throw 'respect_system_proxy 的值应为 true 或 false。' }
        if ($setting.Groups[2].Value -ceq 'true') { return $text }
        $index = $settingLine.Index + $setting.Groups[2].Index
        return $text.Remove($index, 5).Insert($index, 'true')
    }

    $newline = [regex]::Match($text, '\r?\n').Value
    if (-not $newline) { $newline = [Environment]::NewLine }
    if ($featureHeader) {
        $end = $featureHeader.Index + $featureHeader.Length
        $insert = $newline + 'respect_system_proxy = true'
        if ($end -eq $text.Length) { $insert += $newline }
        return $text.Insert($end, $insert)
    }
    if ($dottedFeatures) { return 'features.respect_system_proxy = true' + $newline + $text }
    $separator = ''
    if ($text.Length) {
        if (-not $text.EndsWith([string][char]10)) { $separator += $newline }
        $separator += $newline
    }
    return $text + $separator + '[features]' + $newline + 'respect_system_proxy = true' + $newline
}

function Save-ProxyInUserConfig {
    $configDir = $env:CODEX_HOME
    if ([string]::IsNullOrWhiteSpace($configDir)) { $configDir = Join-Path $env:USERPROFILE '.codex' }
    $path = [IO.Path]::GetFullPath((Join-Path $configDir 'config.toml'))
    $exists = [IO.File]::Exists($path)
    [byte[]]$original = @()
    if ($exists) { $original = [IO.File]::ReadAllBytes($path) }
    $bom = $original.Length -ge 3 -and $original[0] -eq 239 -and $original[1] -eq 187 -and $original[2] -eq 191
    $offset = 0
    if ($bom) { $offset = 3 }
    $encoding = New-Object Text.UTF8Encoding($bom, $true)
    $text = $encoding.GetString($original, $offset, $original.Length - $offset)
    $updated = Enable-ProxyInConfigText $text
    if ($updated -ceq $text) { return }

    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $suffix = [Guid]::NewGuid().ToString('N')
    $temp = "$path.$suffix.tmp"
    try {
        [IO.File]::WriteAllText($temp, $updated, $encoding)
        if ($exists) {
            $current = [IO.File]::ReadAllBytes($path)
            if ([Convert]::ToBase64String($current) -cne [Convert]::ToBase64String($original)) {
                throw '配置刚被其他程序修改，请重新运行本脚本。'
            }
            $backup = "$path.proxy-repair-$suffix.bak"
            [IO.File]::Replace($temp, $path, $backup)
            Write-Host "已备份原配置：$backup"
        } else {
            [IO.File]::Move($temp, $path)
        }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Get-CodexDesktopProcess {
    Get-Process -Name 'ChatGPT' -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $currentSession -and $_.Path -eq $desktopExe }
}

function Wait-CodexDesktopExit {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt 30) {
        if (-not (Get-CodexDesktopProcess)) { return $true }
        Start-Sleep -Milliseconds 300
    }
    return (-not (Get-CodexDesktopProcess))
}

Write-Host 'Codex 重连修复（兼容版）' -ForegroundColor Cyan
Write-Host '正在查找 Codex，并启用 Windows 系统代理支持……'
$package = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue |
    Select-Object -First 1
$candidates = @()
if ($package -and $package.InstallLocation) {
    $candidate = Join-Path $package.InstallLocation 'app\resources\codex.exe'
    if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue) { $candidates += $candidate }
}
$candidates += @(Get-Command codex.exe -CommandType Application -All -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty Source)
$codexExe = $null
foreach ($candidate in ($candidates | Select-Object -Unique)) {
    try {
        & $candidate features enable respect_system_proxy 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $codexExe = $candidate; break }
    } catch {
        # A protected Store executable or alias may be present but cannot be launched.
    }
}
if (-not $codexExe) {
    Write-Host '无法通过 Codex 命令写入，正在直接更新当前用户的配置文件。'
    try {
        Save-ProxyInUserConfig
    } catch {
        Write-Host "设置写入失败：$($_.Exception.Message)" -ForegroundColor Red
        Write-Host '请在平时使用 Codex 的 Windows 账户下双击运行。'
        exit 1
    }
}
Write-Host '已保存 Codex 的系统代理设置。' -ForegroundColor Green

$connectionOk = $null
if ($codexExe) {
    $connectionOk = $false
    Write-Host '正在检测回复连接……'
    try {
        $report = & $codexExe doctor --network-only --json 2>$null
        if ($LASTEXITCODE -eq 0) {
            $diagnosis = ($report -join [Environment]::NewLine) | ConvertFrom-Json
            $connectionOk = $diagnosis.checks.'network.websocket_reachability'.status -eq 'ok'
        }
    } catch {
        $connectionOk = $false
    }
    if ($connectionOk) {
        Write-Host '连接检测通过。' -ForegroundColor Green
    } else {
        Write-Host '暂未验证连接。请确认 Clash Verge 正在运行并开启「系统代理」，然后再试。' -ForegroundColor Yellow
    }
} else {
    Write-Host '这台电脑无法运行自动连接检测。请保持 Clash Verge 的「系统代理」开启，重启 Codex 后发一句消息验证。' -ForegroundColor Yellow
}

$restartOk = $false
if ($env:CODEX_PROXY_SKIP_RESTART -eq '1') {
    Write-Host '设置已保存。请在方便时完全退出并重新打开桌面应用。'
    $restartOk = $true
} elseif ($package -and $package.InstallLocation) {
    $desktopExe = Join-Path $package.InstallLocation 'app\ChatGPT.exe'
    $appId = $package.PackageFamilyName + '!App'
    $currentSession = (Get-Process -Id $PID).SessionId
    $startApp = Get-StartApps -ErrorAction SilentlyContinue |
        Where-Object AppID -eq $appId | Select-Object -First 1
    if ($startApp -and (Test-Path -LiteralPath $desktopExe -PathType Leaf)) {
        if (Get-CodexDesktopProcess) {
            Write-Host '正在退出并重新打开桌面应用。如有退出确认，请在应用里处理。'
            $window = Get-CodexDesktopProcess | Where-Object MainWindowHandle -NE 0 | Select-Object -First 1
            if ($window) {
                try { [void]$window.CloseMainWindow() } catch { }
            }
            Write-Host '如果应用没有退出，可在应用中按 Ctrl+Q，脚本会接着重新打开。'
        }
        if (Wait-CodexDesktopExit) {
            try {
                Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$appId"
                $timer = [Diagnostics.Stopwatch]::StartNew()
                do {
                    if (Get-CodexDesktopProcess) { $restartOk = $true; break }
                    Start-Sleep -Milliseconds 300
                } while ($timer.Elapsed.TotalSeconds -lt 20)
            } catch {
                $restartOk = $false
            }
            if ($restartOk) { Write-Host '桌面应用已重新打开。' -ForegroundColor Green }
        }
    }
}
if (-not $restartOk) {
    Write-Host '请从桌面应用的托盘菜单选择「退出」，再从开始菜单打开，让新设置生效。' -ForegroundColor Yellow
}
if ($connectionOk -ne $false -and $restartOk) { exit 0 }
exit 2
