[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$failures = New-Object Collections.Generic.List[string]
$printerName = 'Canon LASER SHOT LBP-1120'
$serviceName = 'CanonLbp1120Service'
$preferredPortName = 'NUL:'
$legacyFilePortName = Join-Path (Join-Path $env:ProgramData 'Canon LBP-1120 Bridge') 'LegacyXpsPort.xps'
$fallbackPortName = Join-Path (Join-Path $env:ProgramData 'Canon LBP-1120 Bridge') 'SpoolSink.xps'
$canonXpsDriverName = 'Canon LBP-1120 CAPT XPSDrv'

function Get-ScriptDirectory {
    if ($PSScriptRoot) { return $PSScriptRoot }
    if ($MyInvocation.MyCommand.Path) {
        return Split-Path -Parent $MyInvocation.MyCommand.Path
    }
    return (Get-Location).Path
}

$scriptDirectory = Get-ScriptDirectory
$bridge = Join-Path $scriptDirectory 'CanonLbp1120Bridge.exe'

function Assert-Condition {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        Write-Host "[PASS] $Message" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        $failures.Add($Message)
    }
}

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Test-CommandExists {
    param([string]$Name)
    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Get-ServiceConfig {
    if (Test-CommandExists 'Get-CimInstance') {
        return Get-CimInstance Win32_Service -Filter "Name='$serviceName'" -ErrorAction SilentlyContinue
    }
    return Get-WmiObject Win32_Service -Filter "Name='$serviceName'" -ErrorAction SilentlyContinue
}

function Get-WmiPrinterByName {
    param([string]$Name)
    $safeName = $Name.Replace("'", "''")
    return Get-WmiObject -Class Win32_Printer -Filter "Name='$safeName'" -ErrorAction SilentlyContinue
}

function Get-CanonQueue {
    Import-Module PrintManagement -ErrorAction SilentlyContinue
    if (Test-CommandExists 'Get-Printer') {
        return Get-Printer -Name $printerName -ErrorAction SilentlyContinue
    }
    return Get-WmiPrinterByName -Name $printerName
}

function Write-QueueTroubleshootingInfo {
    Write-Info 'Installed local printers visible through WMI:'
    Get-WmiObject -Class Win32_Printer -ErrorAction SilentlyContinue |
        Select-Object Name,DriverName,PortName |
        Format-Table -AutoSize

    Write-Info 'XPS-related printer drivers visible through WMI:'
    Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*XPS*' -or $_.Name -like 'Microsoft XPS Document Writer*' } |
        Select-Object Name |
        Format-Table -AutoSize

    $portsKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Ports'
    $ports = Get-ItemProperty -Path $portsKey -ErrorAction SilentlyContinue
    if ($ports -and $ports.PSObject.Properties[$preferredPortName]) {
        Write-Info 'Local NUL: spool port exists.'
    } else {
        Write-Info 'Local NUL: spool port was not found.'
    }
    if ($ports -and $ports.PSObject.Properties[$fallbackPortName]) {
        Write-Info "Fallback local spool port exists: $fallbackPortName"
    } else {
        Write-Info "Fallback local spool port was not found: $fallbackPortName"
    }
    if ($ports -and $ports.PSObject.Properties[$legacyFilePortName]) {
        Write-Info "Legacy fixed XPS file-port exists: $legacyFilePortName"
    } else {
        Write-Info "Legacy fixed XPS file-port was not found: $legacyFilePortName"
    }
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

$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($service -and $service.Status -ne 'Running') {
    try {
        $service.WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
        $service.Refresh()
    } catch {}
}
Assert-Condition ($null -ne $service) 'Windows service is installed'
Assert-Condition ($service -and $service.Status -eq 'Running') 'Windows service is running'
$serviceConfig = Get-ServiceConfig
Assert-Condition ($serviceConfig -and $serviceConfig.StartMode -eq 'Auto') 'Windows service starts automatically'
Assert-Condition ($serviceConfig -and $serviceConfig.StartName -eq 'LocalSystem') 'Windows service runs as LocalSystem'
Assert-Condition ($serviceConfig -and $serviceConfig.PathName -match '^".+CanonLbp1120Service\.exe"$') 'Service executable path is safely quoted'
Assert-Condition ($serviceConfig -and $serviceConfig.PathName -notmatch '--dry-run') 'Service is in normal USB print mode'
$eventSource = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\$serviceName" `
    -ErrorAction SilentlyContinue
Assert-Condition ($eventSource -and $eventSource.TypesSupported -eq 7) 'Windows Application Event Log source is registered'

$dataDirectory = Join-Path $env:ProgramData 'Canon LBP-1120 Bridge'
Assert-Condition (Test-Path -LiteralPath (Join-Path $dataDirectory 'State') -PathType Container) 'Atomic job-state directory exists'
Assert-Condition (Test-Path -LiteralPath (Join-Path $dataDirectory 'Receipts') -PathType Container) 'Duplicate-print receipt directory exists'
Assert-Condition (Test-Path -LiteralPath (Join-Path $dataDirectory 'Quarantine') -PathType Container) 'Rejected-job quarantine directory exists'
Assert-Condition (Test-Path -LiteralPath (Join-Path $dataDirectory 'print-settings.state') -PathType Leaf) 'Persistent print profile exists'

$printer = Get-CanonQueue
Assert-Condition ($null -ne $printer) 'Windows printer queue is installed'
if (-not $printer) {
    Write-QueueTroubleshootingInfo
}
Assert-Condition ($printer -and (Test-IsSupportedXpsDriver -DriverName $printer.DriverName)) 'Queue uses a supported Windows XPS renderer'
Assert-Condition ($printer -and (Test-IsSupportedQueuePort -PortName $printer.PortName)) 'Queue uses a non-network local spool port'
Assert-Condition ($printer -and $printer.KeepPrintedJobs) 'Queue retains XPS jobs until the service confirms CAPT/USB completion'

$legacyProcess = Get-Process -Name 'CanonLbp1120Spooler' -ErrorAction SilentlyContinue
Assert-Condition (-not $legacyProcess) 'Legacy TCP bridge process is not running'
$tcpListener = netstat -ano | Select-String '127\.0\.0\.1:9112\s+.*LISTENING'
Assert-Condition (-not $tcpListener) 'Legacy TCP listener 127.0.0.1:9112 is absent'

Assert-Condition (Test-Path -LiteralPath $bridge -PathType Leaf) 'CAPT bridge executable exists'

if (Test-Path -LiteralPath $bridge -PathType Leaf) {
    $selfTest = & $bridge selftest 2>&1
    Assert-Condition ($LASTEXITCODE -eq 0) '600 dpi/CAPT lossless self-test passes'
    if ($LASTEXITCODE -ne 0) { $selfTest | Write-Host }
}

if ($failures.Count -gt 0) {
    throw "Canon LBP-1120 installation verification failed: $($failures.Count) check(s)."
}

Write-Host 'Canon LBP-1120 installation verification passed.'
