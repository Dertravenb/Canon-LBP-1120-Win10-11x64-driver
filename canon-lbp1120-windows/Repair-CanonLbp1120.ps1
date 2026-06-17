[CmdletBinding()]
param(
    [switch]$RemoveOnly,
    [switch]$KeepFiles,
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
function Get-ScriptDirectory {
    if ($PSScriptRoot) { return $PSScriptRoot }
    if ($MyInvocation.MyCommand.Path) {
        return Split-Path -Parent $MyInvocation.MyCommand.Path
    }
    return (Get-Location).Path
}

$installDirectory = Get-ScriptDirectory
$scriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
$preferredPortName = 'NUL:'
$legacyFilePortName = Join-Path (Join-Path $env:ProgramData 'Canon LBP-1120 Bridge') 'LegacyXpsPort.xps'
$fallbackPortName = Join-Path (Join-Path $env:ProgramData 'Canon LBP-1120 Bridge') 'SpoolSink.xps'
$canonXpsDriverName = 'Canon LBP-1120 CAPT XPSDrv'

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
    Start-Sleep -Milliseconds 500
}

function Test-CommandExists {
    param([string]$Name)
    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Write-DotNetRuntimeStatus {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full',
        'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Client',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\NET Framework Setup\NDP\v4\Full',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\NET Framework Setup\NDP\v4\Client'
    )
    foreach ($path in $paths) {
        $value = Get-ItemProperty -Path $path -ErrorAction SilentlyContinue
        if ($value) {
            Write-Host (".NET status: {0}; Install={1}; Release={2}; Version={3}" -f `
                $path, $value.Install, $value.Release, $value.Version)
        }
    }
    $runtime = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\mscorwks.dll'
    $runtime64 = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\mscorwks.dll'
    Write-Host (".NET runtime files: Framework={0}; Framework64={1}" -f `
        (Test-Path -LiteralPath $runtime -PathType Leaf),
        (Test-Path -LiteralPath $runtime64 -PathType Leaf))
}

function Invoke-BridgeSelfTest {
    param([string]$BridgePath)

    $output = ''
    $exitCode = -1
    try {
        $output = & $BridgePath selftest 2>&1 | Out-String
        $exitCode = $LASTEXITCODE
    } catch {
        $output = $_ | Out-String
        $exitCode = -1
    }

    $result = New-Object PSObject
    $result | Add-Member -MemberType NoteProperty -Name ExitCode -Value $exitCode
    $result | Add-Member -MemberType NoteProperty -Name Output -Value $output
    return $result
}

function Import-PrintManagementIfAvailable {
    Import-Module PrintManagement -ErrorAction SilentlyContinue
    return Test-CommandExists 'Get-Printer'
}

function Get-WmiPrinterByName {
    param([string]$Name)
    $safeName = $Name.Replace("'", "''")
    return Get-WmiObject -Class Win32_Printer -Filter "Name='$safeName'" -ErrorAction SilentlyContinue
}

function Invoke-PrintUI {
    param([string]$Arguments)
    $rundll = Join-Path $env:WINDIR 'System32\rundll32.exe'
    $process = Start-Process -FilePath $rundll -ArgumentList ("printui.dll,PrintUIEntry " + $Arguments) `
        -Wait -PassThru -WindowStyle Hidden
    return $process.ExitCode
}

function Remove-PrinterQueueByName {
    param([string]$Name)

    if (Import-PrintManagementIfAvailable) {
        if (Test-CommandExists 'Get-PrintJob') {
            Get-PrintJob -PrinterName $Name -ErrorAction SilentlyContinue |
                Remove-PrintJob -ErrorAction SilentlyContinue
        }
        Remove-Printer -Name $Name -ErrorAction SilentlyContinue
        return
    }

    Invoke-PrintUI -Arguments ('/dl /q /n "{0}"' -f $Name) | Out-Null
    $printer = Get-WmiPrinterByName -Name $Name
    if ($printer) {
        try { $printer.Delete() | Out-Null } catch {}
    }
}

function Get-CanonQueue {
    if (Import-PrintManagementIfAvailable) {
        return Get-Printer -Name 'Canon LASER SHOT LBP-1120' -ErrorAction SilentlyContinue
    }
    return Get-WmiPrinterByName -Name 'Canon LASER SHOT LBP-1120'
}

function Test-IsSupportedXpsDriver {
    param([string]$DriverName)
    $version = [Environment]::OSVersion.Version
    if ($version.Major -eq 6 -and $version.Minor -eq 1) {
        return $DriverName -eq $canonXpsDriverName -or
            $DriverName -like ($canonXpsDriverName + '*') -or
            $DriverName -eq 'Microsoft XPS Document Writer' -or
            $DriverName -eq 'Microsoft XPS Document Writer v4' -or
            $DriverName -like '*XPS*'
    }
    return $DriverName -eq 'Microsoft XPS Document Writer v4' -or
        $DriverName -eq 'Microsoft XPS Document Writer' -or
        $DriverName -like '*XPS*'
}

function Test-IsSupportedQueuePort {
    param([string]$PortName)
    return $PortName -eq $preferredPortName -or
        $PortName -eq $legacyFilePortName -or
        $PortName -eq $fallbackPortName
}

if (-not $Elevated -and -not (Test-IsAdministrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" -Elevated"
    if ($RemoveOnly) { $arguments += ' -RemoveOnly' }
    if ($KeepFiles) { $arguments += ' -KeepFiles' }
    $process = Start-Process -FilePath 'powershell.exe' -ArgumentList $arguments -Verb RunAs -Wait -PassThru
    exit $process.ExitCode
}

if ($RemoveOnly) {
    $printerNames = @(
        'Canon LASER SHOT LBP-1120',
        'Canon LBP-1120',
        'Canon LBP1120'
    )
    $portNames = @(
        '\\.\pipe\CanonLbp1120Print',
        'Canon LBP-1120 CAPT Bridge',
        'Canon LBP-1120 CAPT Bridge Test'
    )

    Stop-BridgeService
    & sc.exe delete 'CanonLbp1120Service' | Out-Null
    Remove-Item -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\CanonLbp1120Service' `
        -Recurse -Force -ErrorAction SilentlyContinue
    Get-Process -Name 'CanonLbp1120Spooler','CanonLbp1120Service','CanonLbp1120App','CanonLbp1120Bridge' `
        -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

    foreach ($printerName in $printerNames) {
        Remove-PrinterQueueByName -Name $printerName
    }
    Start-Sleep -Milliseconds 500
    if ((Import-PrintManagementIfAvailable) -and (Test-CommandExists 'Remove-PrinterPort')) {
        foreach ($portName in $portNames) {
            Remove-PrinterPort -Name $portName -ErrorAction SilentlyContinue
        }
    }
    $startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    Remove-Item -LiteralPath (Join-Path $startup 'Canon LBP-1120 Bridge.lnk') -Force -ErrorAction SilentlyContinue

    if (-not $KeepFiles) {
        Remove-Item -LiteralPath $installDirectory -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host 'Canon LBP-1120 queue and bridge state removed.'
    exit 0
}

$required = @(
    'CanonLbp1120Bridge.exe',
    'CanonLbp1120Service.exe',
    'CanonLbp1120App.exe',
    'Install-PrinterQueue.ps1'
)
foreach ($file in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $installDirectory $file) -PathType Leaf)) {
        throw "Cannot repair because an installed file is missing: $file. Run Setup-Canon-LBP1120.exe."
    }
}

Stop-BridgeService
Get-Process -Name 'CanonLbp1120Spooler','CanonLbp1120Service','CanonLbp1120Bridge' -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

$bridge = Join-Path $installDirectory 'CanonLbp1120Bridge.exe'
$serviceExecutable = Join-Path $installDirectory 'CanonLbp1120Service.exe'
$queueInstaller = Join-Path $installDirectory 'Install-PrinterQueue.ps1'

Write-DotNetRuntimeStatus
$selfTestResult = Invoke-BridgeSelfTest -BridgePath $bridge
$selfTest = $selfTestResult.Output
if ($selfTestResult.ExitCode -ne 0) {
    Write-Warning ("Driver self-test failed during repair, but repair will continue to recreate the service and printer queue. ExitCode={0}. Output={1}" -f `
        $selfTestResult.ExitCode,
        ($selfTestResult.Output -replace '[\r\n]+', ' '))
}

$serviceName = 'CanonLbp1120Service'
$existingService = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if (-not $existingService) {
    & sc.exe create $serviceName "binPath=" "`"$serviceExecutable`"" "DisplayName=" "Canon LBP-1120 Print Service" "start=" "auto" | Out-Null
    & sc.exe description $serviceName "Receives Windows XPS print jobs and sends CAPT data to Canon LBP-1120 over USB." | Out-Null
    Start-Sleep -Milliseconds 500
    $existingService = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    if (-not $existingService) {
        throw 'Could not create CanonLbp1120Service through sc.exe.'
    }
} else {
    Set-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$serviceName" `
        -Name ImagePath -Value "`"$serviceExecutable`""
}
& sc.exe config $serviceName 'start=' 'delayed-auto' | Out-Null
& sc.exe failure $serviceName 'reset=' '86400' 'actions=' 'restart/5000/restart/15000/restart/60000' | Out-Null
$eventSourceKey = "HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\$serviceName"
$eventMessageFile = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'EventLogMessages.dll'
New-Item -Path $eventSourceKey -Force | Out-Null
Set-ItemProperty -Path $eventSourceKey -Name EventMessageFile -Value $eventMessageFile
New-ItemProperty -Path $eventSourceKey -Name TypesSupported -PropertyType DWord -Value 7 -Force | Out-Null
$dataDirectory = Join-Path $env:ProgramData 'Canon LBP-1120 Bridge'
New-Item -ItemType Directory -Force -Path (Join-Path $dataDirectory 'Jobs'),(Join-Path $dataDirectory 'State'),(Join-Path $dataDirectory 'Receipts'),(Join-Path $dataDirectory 'Quarantine') | Out-Null
& icacls.exe $dataDirectory /grant '*S-1-5-32-545:(OI)(CI)M' /T /C | Out-Null
$queueInstallError = $null
try {
    & $queueInstaller
} catch {
    $queueInstallError = $_
}
$serviceStartError = $null
if (-not $queueInstallError) {
    try {
        Start-Service -Name $serviceName -ErrorAction Stop
        (Get-Service -Name $serviceName).WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
    } catch {
        $serviceStartError = $_
    }
}

if ($serviceStartError) {
    $serviceQuery = & sc.exe query CanonLbp1120Service 2>&1 | Out-String
    if ($queueInstallError) {
        throw ("Canon LBP-1120 repair recreated files, but the printer queue and background service both need attention. " +
            "Queue error: {0}. Service start error: {1}. sc query: {2}" -f `
            $queueInstallError,
            $serviceStartError,
            ($serviceQuery -replace '[\r\n]+', ' '))
    }
    throw ("Canon LBP-1120 service and queue repair completed, but the background service could not be started. " +
        "This usually means .NET Framework 4.x/4.8 is missing or the service executable cannot run on this Windows install. " +
        "Service start error: {0}. sc query: {1}" -f $serviceStartError, ($serviceQuery -replace '[\r\n]+', ' '))
}

if ($queueInstallError) {
    Stop-BridgeService
    throw "Canon LBP-1120 files and service were repaired, but the background service was not started because the system printer queue could not be repaired. Details: $queueInstallError"
}

$startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
Get-ChildItem -LiteralPath $startup -Filter 'Canon LBP-1120*.lnk' -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue

$printer = Get-CanonQueue
if (-not $printer -or
    -not (Test-IsSupportedXpsDriver -DriverName $printer.DriverName) -or
    -not (Test-IsSupportedQueuePort -PortName $printer.PortName)) {
    throw 'The repaired Canon LBP-1120 queue has an unexpected driver or port.'
}

Write-Host 'Canon LBP-1120 repair completed.'
Write-Host $selfTest
Get-CanonQueue | Format-List Name,DriverName,PortName,PrinterStatus
