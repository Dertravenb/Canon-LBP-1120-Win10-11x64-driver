[CmdletBinding()]
param(
    [switch]$NoPrompt,
    [switch]$Elevated
)

$ErrorActionPreference = 'Continue'
function Get-ScriptDirectory {
    if ($PSScriptRoot) { return $PSScriptRoot }
    if ($MyInvocation.MyCommand.Path) {
        return Split-Path -Parent $MyInvocation.MyCommand.Path
    }
    return (Get-Location).Path
}

$installDirectory = Get-ScriptDirectory
$scriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
$queueUninstaller = Join-Path $installDirectory 'Uninstall-PrinterQueue.ps1'
$repairScript = Join-Path $installDirectory 'Repair-CanonLbp1120.ps1'

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Stop-BridgeService {
    & sc.exe stop CanonLbp1120Service 2>$null | Out-Null
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        $service = Get-Service -Name 'CanonLbp1120Service' -ErrorAction SilentlyContinue
        if (-not $service -or $service.Status -eq 'Stopped') { return }
        Start-Sleep -Milliseconds 500
    }
    Get-Process -Name 'CanonLbp1120Bridge','CanonLbp1120Service' -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
}

if (-not $Elevated -and -not (Test-IsAdministrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" -Elevated"
    if ($NoPrompt) { $arguments += ' -NoPrompt' }
    $process = Start-Process -FilePath 'powershell.exe' -ArgumentList $arguments -Verb RunAs -Wait -PassThru
    exit $process.ExitCode
}

if (-not $NoPrompt) {
    Add-Type -AssemblyName System.Windows.Forms
    $answer = [System.Windows.Forms.MessageBox]::Show(
        'Uninstall Canon LBP-1120 Bridge?',
        'Canon LBP-1120',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
    )
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
        exit 0
    }
}

foreach ($extension in '.pdf','.doc','.docx','.rtf','.txt','.xps','.oxps','.png','.jpg','.jpeg','.bmp','.pbm') {
    Remove-Item -LiteralPath "HKCU:\Software\Classes\SystemFileAssociations\$extension\shell\CanonLbp1120" -Recurse -Force -ErrorAction SilentlyContinue
}

Remove-Item -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\CanonLbp1120Bridge' -Recurse -Force -ErrorAction SilentlyContinue

$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
Remove-Item -LiteralPath (Join-Path $startMenu 'Canon LBP-1120.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Uninstall Canon LBP-1120.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Canon LBP-1120 Diagnostics.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Repair Canon LBP-1120.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Verify Canon LBP-1120 Installation.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Stress-test Canon LBP-1120.lnk') -Force -ErrorAction SilentlyContinue

$startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
Get-ChildItem -LiteralPath $startup -Filter 'Canon LBP-1120*.lnk' -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue
Stop-BridgeService
Get-Process -Name 'CanonLbp1120Spooler','CanonLbp1120Service','CanonLbp1120App' -ErrorAction SilentlyContinue | Stop-Process -Force

if (Test-Path -LiteralPath $repairScript) {
    & $repairScript -RemoveOnly -KeepFiles -Elevated
} elseif (Test-Path -LiteralPath $queueUninstaller) {
    & $queueUninstaller
}

$cleanup = Join-Path $env:TEMP ('CanonLbp1120-Cleanup-' + [Guid]::NewGuid().ToString('N') + '.cmd')
$lines = @(
    '@echo off',
    'timeout /t 2 /nobreak >nul',
    "rmdir /s /q `"$installDirectory`"",
    'del /q "%~f0"'
)
[IO.File]::WriteAllLines($cleanup, $lines, [Text.Encoding]::ASCII)
Start-Process -FilePath $env:ComSpec -ArgumentList "/c `"$cleanup`"" -WindowStyle Hidden
