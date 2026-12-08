# Claude Code status line for Windows. Windows PowerShell 5.1 or pwsh, nothing else needed.
# Same segments and colours as statusline-command.sh.
$ErrorActionPreference = 'SilentlyContinue'

function Clean($value) {
    if ($null -eq $value) { return '' }
    return ([string]$value) -replace '[\x00-\x1f\x7f-\x9f]', ''
}

function IsNumber($value) {
    return ($value -is [double]) -or ($value -is [decimal]) -or ($value -is [int64]) -or ($value -is [int])
}

# Rounds half away from zero
function Round($value) {
    return [int][math]::Round([double]$value, [MidpointRounding]::AwayFromZero)
}

# Read stdin as UTF-8 bytes: console code pages would mangle non-ASCII paths
$buffer = New-Object IO.MemoryStream
[Console]::OpenStandardInput().CopyTo($buffer)
$json = [Text.Encoding]::UTF8.GetString($buffer.ToArray()) | ConvertFrom-Json

$esc = [char]27
$reset = "${esc}[0m"
$sep = "${esc}[38;2;108;112;134m | $reset"
function Paint($code, $text) { return "${esc}[${code}m$text$reset" }

$cwd = Clean $json.workspace.current_dir
if (-not $cwd) { $cwd = Clean $json.cwd }
$model = Clean $json.model.display_name
$effort = Clean $json.effort.level
$ctxWindow = $json.context_window
$usedSession = $json.rate_limits.five_hour.used_percentage
$usedWeek = $json.rate_limits.seven_day.used_percentage
$weekReset = $json.rate_limits.seven_day.resets_at

# Git branch, only when git is installed and cwd is a repo
$branch = ''
if ($cwd -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $env:GIT_OPTIONAL_LOCKS = '0'
    git -C $cwd rev-parse --git-dir *> $null
    if ($LASTEXITCODE -eq 0) { $branch = Clean (git -C $cwd symbolic-ref --short HEAD 2> $null) }
}

# Show the home folder as ~. Windows paths are case-insensitive
$display = $cwd
$userHome = $env:USERPROFILE.TrimEnd('\', '/')
if ($cwd -and $userHome) {
    if ($cwd -ieq $userHome) { $display = '~' }
    elseif ($cwd.StartsWith("$userHome\", [StringComparison]::OrdinalIgnoreCase) -or $cwd.StartsWith("$userHome/", [StringComparison]::OrdinalIgnoreCase)) { $display = '~' + $cwd.Substring($userHome.Length) }
}

$segments = @()
$segments += Paint '1;38;2;203;166;247' "$(Clean $env:USERNAME)@$(Clean $env:COMPUTERNAME)"
$segments += Paint '38;2;137;180;250' $display
if ($branch) { $segments += Paint '38;2;166;227;161' $branch }
if ($model) { $segments += Paint '38;2;180;190;254' $model }
if ($effort) { $segments += Paint '38;2;250;179;135' $effort }

# Context tokens in use: input + cache tokens of the last request, as /context counts them.
# Falls back to used_percentage of the window size when current_usage is absent
$ctx = $null
$usage = $ctxWindow.current_usage
$parts = @($usage.input_tokens, $usage.cache_creation_input_tokens, $usage.cache_read_input_tokens) | Where-Object { IsNumber $_ }
if ($parts) {
    $ctx = [double]0
    foreach ($part in $parts) { $ctx += [double]$part }
} elseif ((IsNumber $ctxWindow.used_percentage) -and (IsNumber $ctxWindow.context_window_size)) {
    $ctx = [double]$ctxWindow.used_percentage * [double]$ctxWindow.context_window_size / 100
}
if ($null -ne $ctx) {
    # Yellow above 200K tokens, red above 300K
    if ($ctx -gt 300000) { $color = '38;2;243;139;168' } elseif ($ctx -gt 200000) { $color = '38;2;249;226;175' } else { $color = '38;2;148;226;213' }
    $segments += Paint $color "ctx:$(Round ($ctx / 1000))K"
}

if (IsNumber $usedSession) {
    $used = Round $usedSession
    $segments += "${esc}[38;2;186;194;222mS${esc}[38;2;127;132;156m$used%$reset"
}

if (IsNumber $usedWeek) {
    $used = Round $usedWeek
    $segments += "${esc}[38;2;186;194;222mW${esc}[38;2;127;132;156m$used%$reset"
}

if (IsNumber $weekReset) {
    $left = [long][math]::Floor([double]$weekReset) - [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($left -gt 0) {
        $days = [math]::Floor($left / 86400)
        $hours = [math]::Floor(($left % 86400) / 3600)
        $mins = [math]::Floor(($left % 3600) / 60)
        if ($days -gt 0) { $text = "${days}d${hours}h" } elseif ($hours -gt 0) { $text = "${hours}h${mins}m" } else { $text = "${mins}m" }
        $segments += Paint '38;2;127;132;156' "$text remaining"
    }
}

# UTF-8 without BOM: console output encodings would mangle non-ASCII text
$bytes = [Text.Encoding]::UTF8.GetBytes(($segments -join $sep) + "`n")
$stdout = [Console]::OpenStandardOutput()
$stdout.Write($bytes, 0, $bytes.Length)
$stdout.Flush()
