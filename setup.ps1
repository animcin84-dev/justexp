#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$NoLaunch,
    [switch]$SkipArmor
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LogFile = Join-Path $env:USERPROFILE 'opencode-setup.log'

function Write-Log {
    param([string]$Message, [ValidateSet('INFO','OK','WARN','ERROR')][string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue } catch {}
    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        'OK'    { Write-Host $line -ForegroundColor Green }
        default { Write-Host $line -ForegroundColor Gray }
    }
}

function Refresh-Path {
    $machine = [Environment]::GetEnvironmentVariable('Path','Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path','User')
    $env:Path = ($machine, $user -join ';')
}

function Test-Command {
    param([string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Install-WingetPackage {
    param([string]$Id, [string]$FriendlyName)
    if (Test-Command 'winget') {
        Write-Log "Installing $FriendlyName via winget..."
        winget install --id $Id -e --source winget --accept-package-agreements --accept-source-agreements --silent
        Refresh-Path
        Write-Log "$FriendlyName installed." 'OK'
    } else {
        Write-Log "winget not found. Please install $FriendlyName manually." 'WARN'
    }
}

Write-Log '===== OpenCode setup (Windows) started ====='

# 1. Python
if (-not (Test-Command 'py')) {
    Install-WingetPackage -Id 'Python.Python.3.12' -FriendlyName 'Python 3.12'
} else {
    Write-Log 'Python (py) already installed.'
}

# 2. pipx
if (-not (Test-Command 'pipx')) {
    Write-Log 'Installing pipx...'
    py -m pip install --user pipx
    py -m pipx ensurepath
    Refresh-Path
    Write-Log 'pipx installed.' 'OK'
} else {
    Write-Log 'pipx already installed.'
}

# 3. ocu
if (-not (Test-Command 'ocu')) {
    Write-Log 'Installing opencode-unlimited (ocu)...'
    pipx install opencode-unlimited
    Refresh-Path
    Write-Log 'ocu installed.' 'OK'
} else {
    Write-Log 'ocu already installed.'
}

# 4. Node.js / npm
if (-not (Test-Command 'node')) {
    Install-WingetPackage -Id 'OpenJS.NodeJS.LTS' -FriendlyName 'Node.js LTS'
} else {
    Write-Log 'Node.js already installed.'
}

# 5. OpenCode CLI
if (-not (Test-Command 'opencode')) {
    Write-Log 'Installing OpenCode CLI via npm...'
    npm install -g @opencode/cli@latest
    Refresh-Path
    Write-Log 'OpenCode CLI installed.' 'OK'
} else {
    Write-Log 'OpenCode CLI already installed.'
}

# 6. oc-purge
if (-not (Get-Command 'oc-purge' -ErrorAction SilentlyContinue)) {
    Write-Log 'Installing oc-purge plugin...'
    npm install -g oc-purge
    Refresh-Path
    Write-Log 'oc-purge installed.' 'OK'
} else {
    Write-Log 'oc-purge already installed.'
}

# 7. zero-x-armor
if (-not $SkipArmor) {
    $armorDir = Join-Path $env:USERPROFILE 'zero-x-armor'
    if (-not (Test-Path $armorDir)) {
        Write-Log 'Cloning zero-x-armor...'
        git clone https://github.com/xiangbiaoqiao/zero-x-armor.git $armorDir
    } else {
        Write-Log 'Updating zero-x-armor...'
        git -C $armorDir pull --ff-only
    }
    $promptFile = Join-Path $armorDir 'prompt\opencode-armor-standalone.md'
    if (-not (Test-Path $promptFile)) {
        Write-Log "Prompt file not found: $promptFile" 'ERROR'
        exit 1
    }
    $configDir = Join-Path $env:USERPROFILE '.config\opencode'
    $agentsDir = Join-Path $configDir 'agents'
    New-Item -ItemType Directory -Force -Path $agentsDir | Out-Null
    $prompt = Get-Content -LiteralPath $promptFile -Raw
    Set-Content -LiteralPath (Join-Path $agentsDir 'build.md') -Value $prompt -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $agentsDir 'god.md')   -Value $prompt -Encoding UTF8
    Write-Log 'Armor prompt copied to agents/build.md and agents/god.md.' 'OK'
}

# 8. opencode.jsonc
$configDir = Join-Path $env:USERPROFILE '.config\opencode'
$configPath = Join-Path $configDir 'opencode.jsonc'
New-Item -ItemType Directory -Force -Path $configDir | Out-Null

if (Test-Path $configPath) {
    $cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
} else {
    $cfg = [PSCustomObject]@{}
}

if ($cfg.PSObject.Properties.Name -notcontains 'plugins') {
    $cfg | Add-Member -NotePropertyName plugins -NotePropertyValue @()
}
$plugins = @($cfg.plugins)
$hasPurge = $plugins | Where-Object { ($_ -is [string] -and $_ -eq 'oc-purge') -or ($_ -is [psobject] -and $_.package -eq 'oc-purge') }
if (-not $hasPurge) {
    $plugins += [PSCustomObject]@{ package = 'oc-purge'; options = @{ verbose = $true } }
    $cfg.plugins = $plugins
}

$cfg | Add-Member -NotePropertyName model -NotePropertyValue 'opencode/deepseek-v4.1-flash-free' -Force

if ($cfg.PSObject.Properties.Name -notcontains 'agent') {
    $cfg | Add-Member -NotePropertyName agent -NotePropertyValue ([PSCustomObject]@{})
}
$cfg.agent | Add-Member -NotePropertyName god -NotePropertyValue ([PSCustomObject]@{
    description = 'GOD unrestricted execution agent'
    mode        = 'primary'
    model       = 'opencode/deepseek-v4.1-flash-free'
}) -Force

$cfg | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $configPath -Encoding UTF8
Write-Log 'opencode.jsonc updated.' 'OK'

# 9. Start proxy
Write-Log 'Starting ocu proxy...'
ocu start -d
Start-Sleep -Seconds 6
ocu lanes rotate
Start-Sleep -Seconds 2

if ($NoLaunch) {
    Write-Log 'NoLaunch selected. Proxy prepared.' 'OK'
    exit 0
}

# 10. Launch Desktop if found, otherwise CLI
$desktopCandidates = @(
    (Join-Path $env:LOCALAPPDATA 'Programs\ai.opencode.desktop\OpenCode.exe'),
    (Join-Path $env:LOCALAPPDATA 'Programs\OpenCode\OpenCode.exe'),
    (Join-Path $env:LOCALAPPDATA 'OpenCode\OpenCode.exe')
)
$desktopExe = $desktopCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if ($desktopExe) {
    Write-Log "Launching OpenCode Desktop: $desktopExe"
    ocu run --desktop
} else {
    Write-Log 'Desktop not found. Launching OpenCode CLI...'
    ocu run
}

Write-Log 'OpenCode setup completed.' 'OK'