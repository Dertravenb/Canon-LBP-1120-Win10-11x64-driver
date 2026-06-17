[CmdletBinding()]
param(
    [string]$InstallDirectory,
    [switch]$NoShellIntegration,
    [switch]$NoPrinterQueue,
    [switch]$NoLaunch
)

$ErrorActionPreference = 'Stop'

function Get-ScriptDirectory {
    if ($PSScriptRoot) { return $PSScriptRoot }
    if ($MyInvocation.MyCommand.Path) {
        return Split-Path -Parent $MyInvocation.MyCommand.Path
    }
    return (Get-Location).Path
}

$scriptDirectory = Get-ScriptDirectory

function Copy-WithRetry {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        try {
            Copy-Item -LiteralPath $Source -Destination $Destination -Force
            return
        } catch {
            if ($attempt -eq 19) { throw }
            Start-Sleep -Milliseconds 250
        }
    }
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

function Write-CanonXpsDriverPackage {
    param([string]$Directory)

    New-Item -ItemType Directory -Force -Path $Directory | Out-Null

    $inf = @'
;
; Canon LBP-1120 CAPT XPSDrv virtual queue driver.
; Uses inbox Microsoft XPSDrv/Unidrv core components and a small GPD model.
; The queue is consumed by CanonLbp1120Service, which renders XPS to CAPT.
;

[Version]
Signature="$Windows NT$"
Provider=%ProviderName%
ClassGUID={4D36E979-E325-11CE-BFC1-08002BE10318}
Class=Printer
DriverVer=06/16/2026,5.2.1.0

[Manufacturer]
%ProviderName%=Canon,NTx86,NTamd64,NTx86.6.0,NTamd64.6.0

[Canon.NTx86]
%PrinterName%=Install_PreVista

[Canon.NTamd64]
%PrinterName%=Install_PreVista

[Canon.NTx86.6.0]
%PrinterName%=Install_Vista

[Canon.NTamd64.6.0]
%PrinterName%=Install_Vista

[Install_PreVista]
CopyFiles=DriverFiles
DriverFile=mxdwdrv.dll
PrintProcessor="MS_XPS,filterpipelineprintproc.dll"
ConfigFile=UniDrvUI.dll
HelpFile=UniDrv.HLP
DataFile=CanonLbp1120XpsDrv.gpd
Include=NTPRINT.INF,MSXPSDRV.INF
Needs=UNIDRV.OEM,XPSGPD.OEM,XPSDRV.OEM

[Install_Vista]
CopyFiles=DriverFiles
DriverFile=mxdwdrv.dll
ConfigFile=UniDrvUI.dll
HelpFile=UniDrv.HLP
DataFile=CanonLbp1120XpsDrv.gpd
CoreDriverSections="{D20EA372-DD35-4950-9ED8-A6335AFE79F0},UNIDRV.OEM","{D20EA372-DD35-4950-9ED8-A6335AFE79F5},XPSDRV.OEM,XPSGPD.OEM"

[PrinterPackageInstallation.x86]
PackageAware=TRUE
CoreDriverDependencies={D20EA372-DD35-4950-9ED8-A6335AFE79F0},{D20EA372-DD35-4950-9ED8-A6335AFE79F5}

[PrinterPackageInstallation.amd64]
PackageAware=TRUE
CoreDriverDependencies={D20EA372-DD35-4950-9ED8-A6335AFE79F0},{D20EA372-DD35-4950-9ED8-A6335AFE79F5}

[DestinationDirs]
DefaultDestDir=66000

[DriverFiles]
CanonLbp1120XpsDrv.gpd

[SourceDisksNames]
1=%DiskName%,,

[SourceDisksFiles]
CanonLbp1120XpsDrv.gpd=1

[Strings]
ProviderName="dertravenb"
PrinterName="Canon LBP-1120 CAPT XPSDrv"
DiskName="Canon LBP-1120 CAPT XPSDrv"
'@

    $gpd = @'
*GPDFileVersion: "1.0"
*GPDSpecVersion: "1.0"
*GPDFileName: "CanonLbp1120XpsDrv.gpd"
*Include: "msxpsinc.gpd"
*Include: "StdNames.gpd"
*ModelName: "Canon LBP-1120 CAPT XPSDrv"
*MasterUnits: PAIR(1200, 1200)
*ResourceDLL: "unires.dll"
*PrinterType: PAGE
*MaxCopies: 99

*Feature: PaperSize
{
    *rcNameID: =PAPER_SIZE_DISPLAY
    *DefaultOption: A4

    *Option: A4
    {
        *rcNameID: =RCID_DMPAPER_SYSTEM_NAME
        *PageProtectMem: 4249
        *switch: Orientation
        {
            *case: PORTRAIT
            {
                *PrintableArea: PAIR(9352, 13628)
                *PrintableOrigin: PAIR(284, 200)
                *CursorOrigin: PAIR(284, 200)
            }
            *case: LANDSCAPE_CC270
            {
                *PrintableArea: PAIR(9520, 13556)
                *PrintableOrigin: PAIR(200, 236)
                *CursorOrigin: PAIR(200, 13792)
            }
        }
    }

    *Option: LETTER
    {
        *rcNameID: =RCID_DMPAPER_SYSTEM_NAME
        *PageProtectMem: 1028
        *switch: Orientation
        {
            *case: PORTRAIT
            {
                *PrintableArea: PAIR(9500, 12500)
                *PrintableOrigin: PAIR(400, 400)
                *CursorOrigin: PAIR(300, 300)
            }
            *case: LANDSCAPE_CC270
            {
                *PrintableArea: PAIR(9500, 12200)
                *PrintableOrigin: PAIR(450, 300)
                *CursorOrigin: PAIR(200, 12900)
            }
        }
    }
}

*Feature: Orientation
{
    *rcNameID: =ORIENTATION_DISPLAY
    *DefaultOption: PORTRAIT

    *Option: PORTRAIT
    {
        *rcNameID: =PORTRAIT_DISPLAY
    }

    *Option: LANDSCAPE_CC270
    {
        *rcNameID: =LANDSCAPE_DISPLAY
    }
}

*Feature: ColorMode
{
    *rcNameID: =COLOR_PRINTING_MODE_DISPLAY
    *DefaultOption: Grayscale

    *Option: Mono
    {
        *rcNameID: =MONO_DISPLAY
        *DevNumOfPlanes: 1
        *DevBPP: 1
        *Color?: FALSE
    }

    *Option: Grayscale
    {
        *rcNameID: =8BPP_DISPLAY
        *DevNumOfPlanes: 1
        *DevBPP: 8
        *DrvBPP: 8
        *PaletteSize: 256
        *Color?: FALSE
    }
}

*Feature: Resolution
{
    *rcNameID: =RESOLUTION_DISPLAY
    *DefaultOption: DPI600

    *Option: DPI600
    {
        *Name: "600 x 600 " =DOTS_PER_INCH
        *DPI: PAIR(600, 600)
        *TextDPI: PAIR(600, 600)
        *SpotDiameter: 100
    }
}

*Feature: InputBin
{
    *rcNameID: =PAPER_SOURCE_DISPLAY
    *DefaultOption: UPPER
    *ConcealFromUI?: TRUE

    *Option: UPPER
    {
        *rcNameID: =UPPER_TRAY_DISPLAY
    }
}
'@

    [IO.File]::WriteAllText((Join-Path $Directory 'CanonLbp1120XpsDrv.inf'), $inf, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $Directory 'CanonLbp1120XpsDrv.gpd'), $gpd, [Text.Encoding]::ASCII)
}

function Write-FallbackQueueInstaller {
    param([string]$Path)

    $content = @'
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$printerName = 'Canon LASER SHOT LBP-1120'
$comment = 'Canon LBP-1120 CAPT bridge for Windows 10/11 x64'
$dataDirectory = Join-Path $env:ProgramData 'Canon LBP-1120 Bridge'
$legacyFilePort = Join-Path $dataDirectory 'LegacyXpsPort.xps'
$fallbackPort = Join-Path $dataDirectory 'SpoolSink.xps'
$canonXpsDriverName = 'Canon LBP-1120 CAPT XPSDrv'
$scriptDirectory = if ($PSScriptRoot) { $PSScriptRoot } elseif ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { (Get-Location).Path }
$canonXpsDriverInf = Join-Path (Join-Path $scriptDirectory 'driver') 'CanonLbp1120XpsDrv.inf'
$ports = @('NUL:', $fallbackPort)
$driverCandidates = @('Microsoft XPS Document Writer', 'Microsoft XPS Document Writer v4')
$version = [Environment]::OSVersion.Version
if ($version.Major -eq 6 -and $version.Minor -eq 1) {
    $ports = @($legacyFilePort, $fallbackPort)
    $driverCandidates = @($canonXpsDriverName, 'Microsoft XPS Document Writer', 'Microsoft XPS Document Writer v4')
    Write-Host "Legacy print stack detected: using fixed XPS file-port: $legacyFilePort"
}

function Invoke-PrintUI {
    param([string]$Arguments)
    $rundll = Join-Path $env:WINDIR 'System32\rundll32.exe'
    $process = Start-Process -FilePath $rundll -ArgumentList ("printui.dll,PrintUIEntry " + $Arguments) -Wait -PassThru -WindowStyle Hidden
    return $process.ExitCode
}

function Ensure-SpoolerRunning {
    $service = Get-Service -Name Spooler -ErrorAction SilentlyContinue
    if (-not $service) {
        throw 'Windows Print Spooler service is missing.'
    }
    if ($service.Status -ne 'Running') {
        Write-Host 'Starting Windows Print Spooler service.'
        Start-Service -Name Spooler -ErrorAction Stop
    }
    (Get-Service -Name Spooler).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
}

function Get-WmiPrinterByName {
    param([string]$Name)
    $safeName = $Name.Replace("'", "''")
    return Get-WmiObject -Class Win32_Printer -Filter "Name='$safeName'" -ErrorAction SilentlyContinue
}

function Remove-CanonQueue {
    Invoke-PrintUI -Arguments ('/dl /q /n "{0}"' -f $printerName) | Out-Null
    $safeName = $printerName.Replace("'", "''")
    Get-WmiObject -Class Win32_PrintJob -Filter "Name LIKE '$safeName,%'" -ErrorAction SilentlyContinue |
        ForEach-Object { try { $_.Delete() | Out-Null } catch {} }
    $printer = Get-WmiPrinterByName -Name $printerName
    if ($printer) {
        try { $printer.Delete() | Out-Null } catch {}
    }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (-not (Get-WmiPrinterByName -Name $printerName)) { return $true }
        Start-Sleep -Milliseconds 500
    }
    Write-Warning 'Existing queue is still visible; restarting the Spooler and retrying removal.'
    try {
        Restart-Service -Name Spooler -Force -ErrorAction Stop
    } catch {
        sc.exe stop Spooler | Out-Null
        Start-Sleep -Seconds 2
        sc.exe start Spooler | Out-Null
    }
    Start-Sleep -Seconds 2
    Invoke-PrintUI -Arguments ('/dl /q /n "{0}"' -f $printerName) | Out-Null
    $printer = Get-WmiPrinterByName -Name $printerName
    if ($printer) {
        try { $printer.Delete() | Out-Null } catch {}
    }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (-not (Get-WmiPrinterByName -Name $printerName)) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Set-CanonQueuePort {
    param([string]$Port)

    $printer = Get-WmiPrinterByName -Name $printerName
    if (-not $printer) { return $false }
    try {
        $printer.PortName = $Port
        $printer.Put() | Out-Null
        Start-Sleep -Seconds 1
        $printer = Get-WmiPrinterByName -Name $printerName
        return ($printer -and $printer.PortName -eq $Port)
    } catch {
        Write-Warning "Could not retarget existing queue to ${Port}: $($_.Exception.Message)"
        return $false
    }
}

function Wait-CanonQueue {
    param(
        [string]$Port,
        [int]$Seconds = 12
    )

    for ($attempt = 0; $attempt -lt ($Seconds * 2); $attempt++) {
        $printer = Get-WmiPrinterByName -Name $printerName
        if ($printer -and $printer.PortName -eq $Port) {
            return $printer
        }
        Start-Sleep -Milliseconds 500
    }
    return (Get-WmiPrinterByName -Name $printerName)
}

function Ensure-WinspoolQueueHelpers {
    if ('CanonWinspoolQueueInstaller' -as [type]) { return }

    Add-Type -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class CanonWinspoolQueueInstaller
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PRINTER_INFO_2
    {
        public string pServerName;
        public string pPrinterName;
        public string pShareName;
        public string pPortName;
        public string pDriverName;
        public string pComment;
        public string pLocation;
        public IntPtr pDevMode;
        public string pSepFile;
        public string pPrintProcessor;
        public string pDatatype;
        public string pParameters;
        public IntPtr pSecurityDescriptor;
        public int Attributes;
        public int Priority;
        public int DefaultPriority;
        public int StartTime;
        public int UntilTime;
        public int Status;
        public int cJobs;
        public int AveragePPM;
    }

    [DllImport("winspool.drv", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr AddPrinter(string pName, int Level, ref PRINTER_INFO_2 pPrinter);

    [DllImport("winspool.drv", SetLastError = true)]
    private static extern bool ClosePrinter(IntPtr hPrinter);

    public static void AddPrinterQueue(string printerName, string portName, string driverName, string comment)
    {
        PRINTER_INFO_2 info = new PRINTER_INFO_2();
        info.pPrinterName = printerName;
        info.pPortName = portName;
        info.pDriverName = driverName;
        info.pComment = comment;
        info.pPrintProcessor = "winprint";
        info.pDatatype = "RAW";
        info.Attributes = 0;
        info.Priority = 1;
        info.DefaultPriority = 1;

        IntPtr printer = AddPrinter(null, 2, ref info);
        if (printer == IntPtr.Zero)
        {
            int error = Marshal.GetLastWin32Error();
            throw new InvalidOperationException("AddPrinter failed. Win32 error " + error + ": " + new Win32Exception(error).Message);
        }
        ClosePrinter(printer);
    }
}
"@
}

function Test-LocalPortExists {
    param([string]$Name)
    $portsKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Ports'
    $portsObject = Get-ItemProperty -Path $portsKey -ErrorAction SilentlyContinue
    return ($portsObject -and $portsObject.PSObject.Properties[$Name])
}

function Ensure-LocalPort {
    param([string]$Name)
    Ensure-SpoolerRunning
    if ($Name -match '^[A-Za-z]:\\') {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Name) | Out-Null
        if (-not (Test-Path -LiteralPath $Name -PathType Leaf)) {
            New-Item -ItemType File -Force -Path $Name | Out-Null
        }
    }
    if (Test-LocalPortExists -Name $Name) { return $true }
    $portsKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Ports'
    New-Item -Path $portsKey -Force | Out-Null
    New-ItemProperty -Path $portsKey -Name $Name -Value '' -PropertyType String -Force | Out-Null
    try {
        Restart-Service -Name Spooler -Force -ErrorAction Stop
    } catch {
        sc.exe stop Spooler | Out-Null
        Start-Sleep -Seconds 2
        sc.exe start Spooler | Out-Null
    }
    Ensure-SpoolerRunning
    Start-Sleep -Seconds 2
    return (Test-LocalPortExists -Name $Name)
}

function Get-XpsDriverCandidates {
if ($version.Major -eq 6 -and $version.Minor -eq 1) {
        $legacyNames = New-Object Collections.Generic.List[string]
        $legacyNames.Add($canonXpsDriverName)
        Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like 'Microsoft XPS Document Writer*' -or $_.Name -like '*XPS*' } |
            ForEach-Object {
                $driverName = ([string]$_.Name).Split(',')[0]
                if ($driverName -and -not $legacyNames.Contains($driverName)) { $legacyNames.Add($driverName) }
            }
        foreach ($defaultName in @('Microsoft XPS Document Writer', 'Microsoft XPS Document Writer v4')) {
            if (-not $legacyNames.Contains($defaultName)) { $legacyNames.Add($defaultName) }
        }
        return $legacyNames.ToArray()
    }

    $names = New-Object Collections.Generic.List[string]
    Get-WmiObject -Class Win32_Printer -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*XPS*' -or $_.DriverName -like '*XPS*' -or $_.DriverName -like '*Document Writer*' } |
        ForEach-Object {
            if ($_.DriverName -and -not $names.Contains($_.DriverName)) { $names.Add($_.DriverName) }
        }
    Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*XPS*' -or $_.Name -like '*Document Writer*' } |
        ForEach-Object {
            $driverName = ([string]$_.Name).Split(',')[0]
            if ($driverName -and -not $names.Contains($driverName)) { $names.Add($driverName) }
        }
    foreach ($defaultName in @('Microsoft XPS Document Writer', 'Microsoft XPS Document Writer v4')) {
        if (-not $names.Contains($defaultName)) { $names.Add($defaultName) }
    }
    return $names.ToArray()
}

function Test-PrinterDriverInstalled {
    param([string]$DriverName)
    $drivers = @(Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -eq $DriverName -or
            $_.Name -like ($DriverName + ',*')
        })
    return $drivers.Count -gt 0
}

function Install-CanonXpsDriver {
    if (Test-PrinterDriverInstalled -DriverName $canonXpsDriverName) {
        return 0
    }
    if (-not (Test-Path -LiteralPath $canonXpsDriverInf -PathType Leaf)) {
        throw "Canon XPSDrv driver INF is missing: $canonXpsDriverInf"
    }
    Write-Host "Installing Canon XPSDrv queue driver from INF: $canonXpsDriverInf"
    $exitCode = Invoke-PrintUI -Arguments ('/ia /q /m "{0}" /f "{1}"' -f $canonXpsDriverName, $canonXpsDriverInf)
    Start-Sleep -Seconds 1
    if (-not (Test-PrinterDriverInstalled -DriverName $canonXpsDriverName)) {
        $exitCode = Invoke-PrintUI -Arguments ('/ia /q /m "{0}" /h "x64" /v "Type 3 - User Mode" /f "{1}"' -f $canonXpsDriverName, $canonXpsDriverInf)
        Start-Sleep -Seconds 1
    }
    if (-not (Test-PrinterDriverInstalled -DriverName $canonXpsDriverName)) {
        if ($exitCode -eq 0) {
            Write-Warning ("PrintUI accepted {0}, but Win32_PrinterDriver did not list it yet. Continuing to queue creation." -f $canonXpsDriverName)
            return -1
        }
        throw ("Could not install {0}. PrintUI exit code: {1}. This driver package may need to be signed or installed with driver signature enforcement disabled/test mode." -f $canonXpsDriverName, $exitCode)
    }
    return $exitCode
}

function Enable-XpsServices {
    $dism = Join-Path $env:WINDIR 'System32\dism.exe'
    if (Test-Path -LiteralPath $dism -PathType Leaf) {
        & $dism /Online /Enable-Feature /FeatureName:Printing-XPSServices-Features /NoRestart | Out-Null
    }
}

Enable-XpsServices
Ensure-SpoolerRunning

$created = $null
$existing = Get-WmiPrinterByName -Name $printerName
if ($existing) {
    Write-Host "Removing existing Canon LBP-1120 queue before recreating it. Current port: $($existing.PortName)"
    if (-not (Remove-CanonQueue)) {
        Write-Warning 'Existing queue could not be removed; trying to retarget it to the new local port.'
        foreach ($port in $ports) {
            if (-not (Ensure-LocalPort -Name $port)) { continue }
            if (Set-CanonQueuePort -Port $port) {
                $created = Get-WmiPrinterByName -Name $printerName
                break
            }
        }
        if (-not $created) {
            $existing = Get-WmiPrinterByName -Name $printerName
            throw "Existing Canon LBP-1120 queue could not be removed or retargeted. Current port: $($existing.PortName). Delete the printer manually and run Setup again."
        }
    }
}

$lastExit = ''
$ntprint = Join-Path $env:WINDIR 'inf\ntprint.inf'
foreach ($port in $ports) {
    if ($created) { break }
    if (-not (Ensure-LocalPort -Name $port)) { continue }
    foreach ($driver in (Get-XpsDriverCandidates)) {
        $driverInstalled = $false
        if ($driver -eq $canonXpsDriverName) {
            $driverInstalled = ((Install-CanonXpsDriver) -ge 0)
            $lastExit = Invoke-PrintUI -Arguments ('/if /q /b "{0}" /r "{1}" /m "{2}" /f "{3}"' -f $printerName, $port, $driver, $canonXpsDriverInf)
        } elseif (Test-Path -LiteralPath $ntprint -PathType Leaf) {
            Invoke-PrintUI -Arguments ('/ia /q /m "{0}" /f "{1}"' -f $driver, $ntprint) | Out-Null
            $driverInstalled = Test-PrinterDriverInstalled -DriverName $driver
            $lastExit = Invoke-PrintUI -Arguments ('/if /q /b "{0}" /r "{1}" /m "{2}" /f "{3}"' -f $printerName, $port, $driver, $ntprint)
        } else {
            $driverInstalled = Test-PrinterDriverInstalled -DriverName $driver
            $lastExit = Invoke-PrintUI -Arguments ('/if /q /b "{0}" /r "{1}" /m "{2}"' -f $printerName, $port, $driver)
        }
        $created = Wait-CanonQueue -Port $port -Seconds 12
        if ($created -and $created.PortName -eq $port) {
            break
        }
        if ($created) {
            Write-Warning "Queue still has wrong port after creation attempt. Expected: $port; actual: $($created.PortName). Recreating."
            [void](Remove-CanonQueue)
            $created = $null
        }
        if (-not $created) {
            try {
                if ($driverInstalled -or (Test-PrinterDriverInstalled -DriverName $driver)) {
                    Write-Host "Trying direct Winspool AddPrinter fallback: $driver"
                    Ensure-WinspoolQueueHelpers
                    [CanonWinspoolQueueInstaller]::AddPrinterQueue($printerName, $port, $driver, $comment)
                    $created = Wait-CanonQueue -Port $port -Seconds 12
                    if ($created -and $created.PortName -eq $port) {
                        break
                    }
                } else {
                    Write-Warning "Skipping direct AddPrinter fallback because the driver is not visible through Win32_PrinterDriver: $driver"
                }
            } catch {
                Write-Warning "Direct AddPrinter fallback failed for ${driver}: $($_.Exception.Message)"
            }
        }
    }
    if ($created) { break }
}

if (-not $created) {
    $drivers = @(Get-XpsDriverCandidates)
    throw ("Could not create Canon LBP-1120 queue. Last PrintUI exit code: {0}. Drivers: {1}. Ports tried: {2}" -f $lastExit, ($drivers -join '; '), ($ports -join '; '))
}

if (-not ($ports -contains $created.PortName)) {
    throw ("Canon LBP-1120 queue was created with the wrong port: {0}. Expected one of: {1}. Delete the printer manually and run Setup again." -f $created.PortName, ($ports -join '; '))
}

try {
    $created.KeepPrintedJobs = $true
    $created.Comment = $comment
    $created.Put() | Out-Null
} catch {
    Write-Warning "Queue was created, but retained-job settings could not be applied: $($_.Exception.Message)"
}

Write-Host "Printer queue installed: $printerName"
Write-Host "Renderer driver: $($created.DriverName)"
Write-Host "Port: $($created.PortName)"
'@

    [IO.File]::WriteAllText($Path, $content, [Text.Encoding]::UTF8)
}

function Write-FallbackQueueUninstaller {
    param([string]$Path)

    $content = @'
[CmdletBinding()]
param()
$ErrorActionPreference = 'Continue'
$printerName = 'Canon LASER SHOT LBP-1120'
$safeName = $printerName.Replace("'", "''")
$printer = Get-WmiObject -Class Win32_Printer -Filter "Name='$safeName'" -ErrorAction SilentlyContinue
if ($printer) { try { $printer.Delete() | Out-Null } catch {} }
'@

    [IO.File]::WriteAllText($Path, $content, [Text.Encoding]::UTF8)
}

function Write-FallbackVerifyScript {
    param([string]$Path)

    $content = @'
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$printer = Get-WmiObject -Class Win32_Printer -Filter "Name='Canon LASER SHOT LBP-1120'" -ErrorAction SilentlyContinue
if ($printer) {
    Write-Host "[PASS] Windows printer queue is installed"
    $printer | Select-Object Name,DriverName,PortName,KeepPrintedJobs | Format-List
} else {
    Write-Host "[FAIL] Windows printer queue is installed"
    Get-WmiObject -Class Win32_Printer | Select-Object Name,DriverName,PortName | Format-Table -AutoSize
    throw 'Canon LBP-1120 queue is missing.'
}
$service = Get-Service -Name CanonLbp1120Service -ErrorAction SilentlyContinue
if ($service) {
    Write-Host "[PASS] Windows service is installed: $($service.Status)"
} else {
    throw 'CanonLbp1120Service is missing.'
}
$bridge = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'CanonLbp1120Bridge.exe'
if (Test-Path -LiteralPath $bridge -PathType Leaf) { & $bridge selftest }
Write-Host 'Canon LBP-1120 installation verification passed.'
'@

    [IO.File]::WriteAllText($Path, $content, [Text.Encoding]::UTF8)
}

function Write-FallbackDiagnosticsScript {
    param([string]$Path)

    $content = @'
[CmdletBinding()]
param([string]$OutputDirectory = ([Environment]::GetFolderPath('Desktop')))
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$report = Join-Path $OutputDirectory "Canon-LBP1120-Diagnostics-$timestamp.txt"
"Canon LBP-1120 fallback diagnostics" | Out-File -LiteralPath $report -Encoding UTF8
[Environment]::OSVersion.VersionString | Out-File -LiteralPath $report -Append -Encoding UTF8
Get-WmiObject -Class Win32_Printer | Select-Object Name,DriverName,PortName,KeepPrintedJobs | Format-List | Out-File -LiteralPath $report -Append -Encoding UTF8
Get-WmiObject -Class Win32_PrinterDriver | Where-Object { $_.Name -like '*XPS*' -or $_.Name -like '*Document Writer*' } | Select-Object Name | Format-List | Out-File -LiteralPath $report -Append -Encoding UTF8
Get-Service -Name CanonLbp1120Service -ErrorAction SilentlyContinue | Format-List * | Out-File -LiteralPath $report -Append -Encoding UTF8
Write-Host "Diagnostic report created: $report"
'@

    [IO.File]::WriteAllText($Path, $content, [Text.Encoding]::UTF8)
}

function Write-FallbackRepairScript {
    param([string]$Path)

    $content = @'
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$serviceExe = Join-Path $dir 'CanonLbp1120Service.exe'
$queueInstaller = Join-Path $dir 'Install-PrinterQueue.ps1'
if (-not (Get-Service -Name CanonLbp1120Service -ErrorAction SilentlyContinue)) {
    sc.exe create CanonLbp1120Service binPath= "`"$serviceExe`"" DisplayName= "Canon LBP-1120 Print Service" start= auto | Out-Null
}
sc.exe config CanonLbp1120Service start= delayed-auto | Out-Null
$queueError = $null
try {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $queueInstaller
} catch {
    $queueError = $_
}
if ($queueError) {
    sc.exe stop CanonLbp1120Service | Out-Null
    throw "Canon LBP-1120 repair recreated service files, but the printer queue could not be repaired. Details: $queueError"
}
Start-Service -Name CanonLbp1120Service -ErrorAction Stop
Write-Host 'Canon LBP-1120 repair completed.'
'@

    [IO.File]::WriteAllText($Path, $content, [Text.Encoding]::UTF8)
}

function Write-FallbackMainUninstaller {
    param([string]$Path)

    $content = @'
[CmdletBinding()]
param([switch]$NoPrompt)
$ErrorActionPreference = 'Continue'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
sc.exe stop CanonLbp1120Service | Out-Null
sc.exe delete CanonLbp1120Service | Out-Null
$queueUninstaller = Join-Path $dir 'Uninstall-PrinterQueue.ps1'
if (Test-Path -LiteralPath $queueUninstaller -PathType Leaf) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $queueUninstaller
}
$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
Remove-Item -LiteralPath (Join-Path $startMenu 'Canon LBP-1120.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Uninstall Canon LBP-1120.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Canon LBP-1120 Diagnostics.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Repair Canon LBP-1120.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $startMenu 'Verify Canon LBP-1120 Installation.lnk') -Force -ErrorAction SilentlyContinue
Write-Host 'Canon LBP-1120 uninstall fallback completed.'
'@

    [IO.File]::WriteAllText($Path, $content, [Text.Encoding]::UTF8)
}

function Ensure-InstalledScript {
    param(
        [string]$FileName,
        [scriptblock]$FallbackWriter
    )

    $source = Join-Path $sourceDirectory $FileName
    $target = Join-Path $InstallDirectory $FileName
    if (Test-Path -LiteralPath $source -PathType Leaf) {
        Copy-WithRetry -Source $source -Destination $target
    } elseif ($FallbackWriter) {
        Write-Warning "Package script is missing from the extracted payload; creating fallback: $FileName"
        & $FallbackWriter $target
    } else {
        Write-Warning "Optional package file is missing from the extracted payload: $FileName"
    }
}

function Get-NativePowerShellPath {
    $candidates = @()
    if ($env:WINDIR) {
        $candidates += (Join-Path $env:WINDIR 'Sysnative\WindowsPowerShell\v1.0\powershell.exe')
        $candidates += (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe')
    }
    $candidates += 'powershell.exe'
    foreach ($candidate in $candidates) {
        if ($candidate -eq 'powershell.exe' -or (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }
    return 'powershell.exe'
}

function Get-OsArchitectureInfo {
    $architecture = ''
    try {
        $os = Get-WmiObject -Class Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os -and $os.OSArchitecture) { $architecture = [string]$os.OSArchitecture }
    } catch {}

    $is64Bit = $false
    if ($architecture -match '64') {
        $is64Bit = $true
    } elseif ($env:PROCESSOR_ARCHITEW6432 -match '64') {
        $is64Bit = $true
    } elseif ($env:PROCESSOR_ARCHITECTURE -match '64') {
        $is64Bit = $true
    } else {
        try { $is64Bit = [Environment]::Is64BitOperatingSystem } catch { $is64Bit = $false }
    }

    $info = New-Object PSObject
    $info | Add-Member -MemberType NoteProperty -Name Is64Bit -Value $is64Bit
    $info | Add-Member -MemberType NoteProperty -Name OSArchitecture -Value $architecture
    $info | Add-Member -MemberType NoteProperty -Name ProcessArchitecture -Value $env:PROCESSOR_ARCHITECTURE
    $info | Add-Member -MemberType NoteProperty -Name Wow64Architecture -Value $env:PROCESSOR_ARCHITEW6432
    return $info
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

if ([Environment]::OSVersion.Version -lt (New-Object Version 10, 0)) {
    throw 'This package requires Windows 10 or newer.'
}

$architectureInfo = Get-OsArchitectureInfo
Write-Host ("Detected Windows architecture: OSArchitecture={0}; PROCESSOR_ARCHITECTURE={1}; PROCESSOR_ARCHITEW6432={2}; Is64Bit={3}" -f `
    $architectureInfo.OSArchitecture,
    $architectureInfo.ProcessArchitecture,
    $architectureInfo.Wow64Architecture,
    $architectureInfo.Is64Bit)
if (-not $architectureInfo.Is64Bit) {
    Write-Warning 'Windows reports a 32-bit operating system or a 32-bit-only runtime. Continuing with the AnyCPU user-mode bridge. If this PC should be 64-bit Windows, run Setup again after booting the 64-bit OS.'
}
Write-DotNetRuntimeStatus

if ($null -eq $InstallDirectory -or $InstallDirectory.Trim().Length -eq 0) {
    $InstallDirectory = Join-Path $env:ProgramFiles 'Canon LBP-1120 Bridge'
}

$sourceDirectory = $scriptDirectory
$required = @(
    'CanonLbp1120Bridge.exe',
    'CanonLbp1120App.exe',
    'CanonLbp1120Service.exe'
)
$optional = @(
    'README.txt',
    'DIAGNOSTICS.txt',
    'SIGNING.md',
    'XP-USB-CAPTURE-FINDINGS.md',
    'COPYING'
)

foreach ($file in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $sourceDirectory $file))) {
        throw "Package file is missing: $file"
    }
}

New-Item -ItemType Directory -Force -Path $InstallDirectory | Out-Null
$isolatedInstall = $NoShellIntegration -and $NoPrinterQueue -and $NoLaunch
if (-not $isolatedInstall) {
    Stop-BridgeService
    $oldProcesses = @(Get-Process -Name 'CanonLbp1120Spooler','CanonLbp1120Service','CanonLbp1120App','CanonLbp1120Bridge' `
        -ErrorAction SilentlyContinue)
    $oldProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
    foreach ($process in $oldProcesses) {
        try { $process.WaitForExit(5000) | Out-Null } catch { }
    }
}
foreach ($file in $required) {
    Copy-WithRetry -Source (Join-Path $sourceDirectory $file) -Destination $InstallDirectory
}

foreach ($file in $optional) {
    $optionalSource = Join-Path $sourceDirectory $file
    if (Test-Path -LiteralPath $optionalSource -PathType Leaf) {
        Copy-WithRetry -Source $optionalSource -Destination $InstallDirectory
    } else {
        Write-Warning "Optional package file is missing from the extracted payload: $file"
    }
}

$installedDriverDirectory = Join-Path $InstallDirectory 'driver'
$sourceDriverDirectory = Join-Path $sourceDirectory 'driver'
if ((Test-Path -LiteralPath (Join-Path $sourceDriverDirectory 'CanonLbp1120XpsDrv.inf') -PathType Leaf) -and
    (Test-Path -LiteralPath (Join-Path $sourceDriverDirectory 'CanonLbp1120XpsDrv.gpd') -PathType Leaf)) {
    New-Item -ItemType Directory -Force -Path $installedDriverDirectory | Out-Null
    Copy-WithRetry -Source (Join-Path $sourceDriverDirectory 'CanonLbp1120XpsDrv.inf') -Destination $installedDriverDirectory
    Copy-WithRetry -Source (Join-Path $sourceDriverDirectory 'CanonLbp1120XpsDrv.gpd') -Destination $installedDriverDirectory
} else {
    Write-Warning 'Canon XPSDrv driver package is missing from the extracted payload; creating fallback driver files.'
    Write-CanonXpsDriverPackage -Directory $installedDriverDirectory
}

Ensure-InstalledScript -FileName 'Install-PrinterQueue.ps1' -FallbackWriter ${function:Write-FallbackQueueInstaller}
Ensure-InstalledScript -FileName 'Uninstall-PrinterQueue.ps1' -FallbackWriter ${function:Write-FallbackQueueUninstaller}
Ensure-InstalledScript -FileName 'Repair-CanonLbp1120.ps1' -FallbackWriter ${function:Write-FallbackRepairScript}
Ensure-InstalledScript -FileName 'Collect-CanonLbp1120-Diagnostics.ps1' -FallbackWriter ${function:Write-FallbackDiagnosticsScript}
Ensure-InstalledScript -FileName 'Test-CanonLbp1120-Installation.ps1' -FallbackWriter ${function:Write-FallbackVerifyScript}
Ensure-InstalledScript -FileName 'Test-CanonLbp1120-Stress.ps1' -FallbackWriter $null
Ensure-InstalledScript -FileName 'Uninstall-CanonLbp1120.ps1' -FallbackWriter ${function:Write-FallbackMainUninstaller}

Remove-Item -LiteralPath (Join-Path $InstallDirectory 'Print-CanonLbp1120Document.ps1') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $InstallDirectory 'CanonDocumentPrinter.ps1') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $InstallDirectory 'CanonLbp1120Spooler.exe') -Force -ErrorAction SilentlyContinue

$bridge = Join-Path $InstallDirectory 'CanonLbp1120Bridge.exe'
$app = Join-Path $InstallDirectory 'CanonLbp1120App.exe'
$serviceExecutable = Join-Path $InstallDirectory 'CanonLbp1120Service.exe'
$uninstaller = Join-Path $InstallDirectory 'Uninstall-CanonLbp1120.ps1'
$queueInstaller = Join-Path $InstallDirectory 'Install-PrinterQueue.ps1'

$selfTestResult = Invoke-BridgeSelfTest -BridgePath $bridge
$selfTest = $selfTestResult.Output
if ($selfTestResult.ExitCode -ne 0) {
    Write-Warning ("Driver self-test failed before installation, but Setup will continue to create the service and printer queue. ExitCode={0}. Output={1}" -f `
        $selfTestResult.ExitCode,
        ($selfTestResult.Output -replace '[\r\n]+', ' '))
}

if (-not $isolatedInstall) {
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
    & sc.exe failureflag $serviceName 1 | Out-Null
    $eventSourceKey = "HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\$serviceName"
    $eventMessageFile = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'EventLogMessages.dll'
    New-Item -Path $eventSourceKey -Force | Out-Null
    Set-ItemProperty -Path $eventSourceKey -Name EventMessageFile -Value $eventMessageFile
    New-ItemProperty -Path $eventSourceKey -Name TypesSupported -PropertyType DWord -Value 7 -Force | Out-Null

    $dataDirectory = Join-Path $env:ProgramData 'Canon LBP-1120 Bridge'
    $jobsDirectory = Join-Path $dataDirectory 'Jobs'
    New-Item -ItemType Directory -Force -Path $jobsDirectory,(Join-Path $dataDirectory 'State'),(Join-Path $dataDirectory 'Receipts'),(Join-Path $dataDirectory 'Quarantine') | Out-Null
    & icacls.exe $dataDirectory /grant '*S-1-5-32-545:(OI)(CI)M' /T /C | Out-Null
    $legacyJobs = Join-Path $env:LOCALAPPDATA 'Canon LBP-1120 Bridge\Jobs'
    if (Test-Path -LiteralPath $legacyJobs) {
        Get-ChildItem -LiteralPath $legacyJobs -Filter '*.xps' -ErrorAction SilentlyContinue |
            Where-Object { -not $_.PSIsContainer } |
            Copy-Item -Destination $jobsDirectory -Force -ErrorAction SilentlyContinue
    }
}

if (-not $NoShellIntegration) {
    $shell = New-Object -ComObject WScript.Shell
    $nativePowerShell = Get-NativePowerShellPath
    $startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    $shortcut = $shell.CreateShortcut((Join-Path $startMenu 'Canon LBP-1120.lnk'))
    $shortcut.TargetPath = $app
    $shortcut.WorkingDirectory = $InstallDirectory
    $shortcut.Description = 'Canon LASER SHOT LBP-1120 Control Center'
    $shortcut.Save()

    $uninstallShortcut = $shell.CreateShortcut((Join-Path $startMenu 'Uninstall Canon LBP-1120.lnk'))
    $uninstallShortcut.TargetPath = $nativePowerShell
    $uninstallShortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$uninstaller`""
    $uninstallShortcut.WorkingDirectory = $InstallDirectory
    $uninstallShortcut.Description = 'Uninstall Canon LBP-1120 Bridge'
    $uninstallShortcut.Save()

    $diagnostics = Join-Path $InstallDirectory 'Collect-CanonLbp1120-Diagnostics.ps1'
    $diagnosticsShortcut = $shell.CreateShortcut((Join-Path $startMenu 'Canon LBP-1120 Diagnostics.lnk'))
    $diagnosticsShortcut.TargetPath = $nativePowerShell
    $diagnosticsShortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$diagnostics`""
    $diagnosticsShortcut.WorkingDirectory = $InstallDirectory
    $diagnosticsShortcut.Description = 'Create Canon LBP-1120 diagnostic report'
    $diagnosticsShortcut.Save()

    $repair = Join-Path $InstallDirectory 'Repair-CanonLbp1120.ps1'
    $repairShortcut = $shell.CreateShortcut((Join-Path $startMenu 'Repair Canon LBP-1120.lnk'))
    $repairShortcut.TargetPath = $nativePowerShell
    $repairShortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$repair`""
    $repairShortcut.WorkingDirectory = $InstallDirectory
    $repairShortcut.Description = 'Repair Canon LBP-1120 queue and background bridge'
    $repairShortcut.Save()

    $verify = Join-Path $InstallDirectory 'Test-CanonLbp1120-Installation.ps1'
    $verifyShortcut = $shell.CreateShortcut((Join-Path $startMenu 'Verify Canon LBP-1120 Installation.lnk'))
    $verifyShortcut.TargetPath = $nativePowerShell
    $verifyShortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$verify`""
    $verifyShortcut.WorkingDirectory = $InstallDirectory
    $verifyShortcut.Description = 'Verify Canon LBP-1120 service, queue, and CAPT renderer'
    $verifyShortcut.Save()

    $stress = Join-Path $InstallDirectory 'Test-CanonLbp1120-Stress.ps1'
    $stressShortcut = $shell.CreateShortcut((Join-Path $startMenu 'Stress-test Canon LBP-1120.lnk'))
    $stressShortcut.TargetPath = $nativePowerShell
    $stressShortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$stress`""
    $stressShortcut.WorkingDirectory = $InstallDirectory
    $stressShortcut.Description = 'Run offline Canon LBP-1120 600 dpi stress tests'
    $stressShortcut.Save()

    $startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    Get-ChildItem -LiteralPath $startup -Filter 'Canon LBP-1120*.lnk' -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue

    foreach ($extension in '.pdf','.doc','.docx','.rtf','.txt','.xps','.oxps','.png','.jpg','.jpeg','.bmp','.pbm') {
        Remove-Item -LiteralPath "HKCU:\Software\Classes\SystemFileAssociations\$extension\shell\CanonLbp1120" `
            -Recurse -Force -ErrorAction SilentlyContinue
    }

    $uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\CanonLbp1120Bridge'
    New-Item -Path $uninstallKey -Force | Out-Null
    Set-ItemProperty -Path $uninstallKey -Name DisplayName -Value 'Canon LASER SHOT LBP-1120 Bridge'
    Set-ItemProperty -Path $uninstallKey -Name DisplayVersion -Value '5.2.0'
    Set-ItemProperty -Path $uninstallKey -Name Publisher -Value 'Community CAPT Bridge'
    Set-ItemProperty -Path $uninstallKey -Name InstallLocation -Value $InstallDirectory
    Set-ItemProperty -Path $uninstallKey -Name DisplayIcon -Value $app
    Set-ItemProperty -Path $uninstallKey -Name UninstallString -Value "`"$nativePowerShell`" -NoProfile -ExecutionPolicy Bypass -File `"$uninstaller`""
    New-ItemProperty -Path $uninstallKey -Name NoModify -PropertyType DWord -Value 1 -Force | Out-Null
    New-ItemProperty -Path $uninstallKey -Name NoRepair -PropertyType DWord -Value 1 -Force | Out-Null
}

$queueInstallError = $null
if (-not $NoPrinterQueue) {
    try {
        & $queueInstaller
    } catch {
        $queueInstallError = $_
    }
}

if (-not $isolatedInstall -and -not $queueInstallError) {
    $serviceStartError = $null
    try {
        Start-Service -Name 'CanonLbp1120Service' -ErrorAction Stop
        (Get-Service -Name 'CanonLbp1120Service').WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
    } catch {
        $serviceStartError = $_
    }
}

if ($serviceStartError) {
    $serviceQuery = & sc.exe query CanonLbp1120Service 2>&1 | Out-String
    if ($queueInstallError) {
        throw ("Canon LBP-1120 files were installed, but the Windows printer queue and background service both need attention. " +
            "Queue error: {0}. Service start error: {1}. sc query: {2}" -f `
            $queueInstallError,
            $serviceStartError,
            ($serviceQuery -replace '[\r\n]+', ' '))
    }
    throw ("Canon LBP-1120 service and queue installation completed, but the background service could not be started. " +
        "This usually means .NET Framework 4.x/4.8 is missing or the service executable cannot run on this Windows install. " +
        "Service start error: {0}. sc query: {1}" -f $serviceStartError, ($serviceQuery -replace '[\r\n]+', ' '))
}

if ($queueInstallError) {
    if (-not $isolatedInstall) {
        Stop-BridgeService
    }
    throw "Canon LBP-1120 files and service were installed, but the background service was not started because the Windows printer queue could not be created. Details: $queueInstallError"
}

Write-Host "Canon LBP-1120 Bridge installed: $InstallDirectory"
Write-Host $selfTest

if (-not $NoLaunch) {
    Start-Process -FilePath $app
}
