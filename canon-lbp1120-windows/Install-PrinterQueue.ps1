[CmdletBinding()]
param(
    [switch]$ForceLegacy
)

$ErrorActionPreference = 'Stop'
$printerName = 'Canon LASER SHOT LBP-1120'
$preferredPortName = 'NUL:'
$legacyFilePortName = Join-Path (Join-Path $env:ProgramData 'Canon LBP-1120 Bridge') 'LegacyXpsPort.xps'
$fallbackPortName = Join-Path (Join-Path $env:ProgramData 'Canon LBP-1120 Bridge') 'SpoolSink.xps'
$portName = $preferredPortName
$oldPortNames = @('Canon LBP-1120 CAPT Bridge', '\\.\pipe\CanonLbp1120Print')
$canonXpsDriverName = 'Canon LBP-1120 CAPT XPSDrv'
$driverCandidates = @('Microsoft XPS Document Writer v4', 'Microsoft XPS Document Writer')
$queueComment = 'Canon LBP-1120 CAPT bridge for Windows 10/11 x64'
$scriptDirectory = if ($PSScriptRoot) { $PSScriptRoot } elseif ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { (Get-Location).Path }
$canonXpsDriverDirectory = Join-Path $scriptDirectory 'driver'
$canonXpsDriverInf = Join-Path $canonXpsDriverDirectory 'CanonLbp1120XpsDrv.inf'

function Test-CommandExists {
    param([string]$Name)
    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Test-NeedsLegacyQueue {
    $version = [Environment]::OSVersion.Version
    return ($version.Major -eq 6 -and $version.Minor -eq 1)
}

if (Test-NeedsLegacyQueue) {
    $preferredPortName = $legacyFilePortName
    $portName = $preferredPortName
    $driverCandidates = @($canonXpsDriverName)
    Write-Host "Legacy print stack detected: using fixed XPS file-port: $portName"
}

function Import-PrintManagementIfAvailable {
    Import-Module PrintManagement -ErrorAction SilentlyContinue
    return (Test-CommandExists 'Get-Printer') -and
        (Test-CommandExists 'Add-Printer') -and
        (Test-CommandExists 'Get-PrinterDriver')
}

function Enable-XpsServices {
    Write-Host 'Ensuring Windows XPS Services are enabled.'
    if (Test-CommandExists 'Enable-WindowsOptionalFeature') {
        try {
            Enable-WindowsOptionalFeature -Online -FeatureName Printing-XPSServices-Features -All -NoRestart -ErrorAction Stop | Out-Null
            return
        } catch {
            Write-Warning "Could not enable XPS Services through PowerShell: $($_.Exception.Message)"
        }
    }

    $dism = Join-Path $env:WINDIR 'System32\dism.exe'
    if (Test-Path -LiteralPath $dism -PathType Leaf) {
        try {
            & $dism /Online /Enable-Feature /FeatureName:Printing-XPSServices-Features /NoRestart | Out-Null
            return
        } catch {
            Write-Warning "Could not enable XPS Services through DISM: $($_.Exception.Message)"
        }
    }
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

function Ensure-WinspoolHelpers {
    if ('CanonWinspoolInstaller' -as [type]) { return }

    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class CanonWinspoolInstaller
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PRINTER_DEFAULTS
    {
        public string pDatatype;
        public IntPtr pDevMode;
        public int DesiredAccess;
    }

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
    private static extern bool OpenPrinter(string pPrinterName, out IntPtr phPrinter, ref PRINTER_DEFAULTS pDefault);

    [DllImport("winspool.drv", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool XcvData(
        IntPtr hXcv,
        string pszDataName,
        byte[] pInputData,
        int cbInputData,
        IntPtr pOutputData,
        int cbOutputData,
        out int pcbOutputNeeded,
        out int pdwStatus);

    [DllImport("winspool.drv", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr AddPrinter(string pName, int Level, ref PRINTER_INFO_2 pPrinter);

    [DllImport("winspool.drv", SetLastError = true)]
    private static extern bool ClosePrinter(IntPtr hPrinter);

    public static void AddLocalPort(string portName)
    {
        PRINTER_DEFAULTS defaults = new PRINTER_DEFAULTS();
        defaults.DesiredAccess = 0x00000001; // SERVER_ACCESS_ADMINISTER

        IntPtr handle;
        if (!OpenPrinter(",XcvMonitor Local Port", out handle, ref defaults))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not open the Local Port monitor.");

        try
        {
            byte[] input = Encoding.Unicode.GetBytes(portName + "\0");
            int outputNeeded;
            int monitorStatus;
            bool ok = XcvData(handle, "AddPort", input, input.Length, IntPtr.Zero, 0, out outputNeeded, out monitorStatus);
            if (!ok)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Local Port monitor rejected AddPort.");
            if (monitorStatus != 0 && monitorStatus != 183)
                throw new Win32Exception(monitorStatus, "Local Port monitor returned an error while adding the port.");
        }
        finally
        {
            ClosePrinter(handle);
        }
    }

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
'@
}

function Test-LocalPortExists {
    param([string]$Name)

    if (Test-CommandExists 'Get-PrinterPort') {
        if (Get-PrinterPort -Name $Name -ErrorAction SilentlyContinue) { return $true }
    }

    $portsKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Ports'
    $ports = Get-ItemProperty -Path $portsKey -ErrorAction SilentlyContinue
    if ($ports -and $ports.PSObject.Properties[$Name]) { return $true }
    return $false
}

function Get-AcceptableQueuePorts {
    return @($preferredPortName, $fallbackPortName)
}

function Test-IsFileBackedPort {
    param([string]$Name)
    return $Name -match '^[A-Za-z]:\\'
}

function Ensure-LegacyLocalPort {
    Ensure-SpoolerRunning
    foreach ($candidatePort in (Get-AcceptableQueuePorts)) {
        if (Test-IsFileBackedPort -Name $candidatePort) {
            $fallbackDirectory = Split-Path -Parent $candidatePort
            New-Item -ItemType Directory -Force -Path $fallbackDirectory | Out-Null
            if (-not (Test-Path -LiteralPath $candidatePort -PathType Leaf)) {
                New-Item -ItemType File -Force -Path $candidatePort | Out-Null
            }
        }

        if (Test-LocalPortExists -Name $candidatePort) {
            $script:portName = $candidatePort
            Write-Host "Local spool port already exists: $script:portName"
            return $script:portName
        }

        Write-Host "Creating local spool port through Winspool: $candidatePort"
        try {
            Ensure-WinspoolHelpers
            [CanonWinspoolInstaller]::AddLocalPort($candidatePort)
        } catch {
            Write-Warning "Could not create $candidatePort through Winspool: $($_.Exception.Message)"
            try {
                $portsKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Ports'
                New-Item -Path $portsKey -Force | Out-Null
                New-ItemProperty -Path $portsKey -Name $candidatePort -Value '' -PropertyType String -Force | Out-Null
                Write-Warning 'The port was added to the spooler registry. Restarting the Spooler so Windows can see it.'
                Restart-Service -Name Spooler -Force -ErrorAction Stop
                Ensure-SpoolerRunning
                Start-Sleep -Seconds 2
            } catch {
                Write-Warning "Registry fallback for local port failed: $($_.Exception.Message)"
            }
        }

        if (Test-LocalPortExists -Name $candidatePort) {
            $script:portName = $candidatePort
            Write-Host "Local spool port selected: $script:portName"
            return $script:portName
        }
    }

    throw ("No usable local spool port could be created. Tried: {0}" -f ((Get-AcceptableQueuePorts) -join '; '))
}

function Get-LegacyDriverCandidates {
    if (Test-NeedsLegacyQueue) {
        $legacyNames = New-Object Collections.Generic.List[string]
        $legacyNames.Add($canonXpsDriverName)
        Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -like 'Microsoft XPS Document Writer*' -or
                $_.Name -like '*XPS*'
            } |
            ForEach-Object {
                $driverName = ([string]$_.Name).Split(',')[0]
                if ($driverName -and -not $legacyNames.Contains($driverName)) {
                    $legacyNames.Add($driverName)
                }
            }
        foreach ($candidate in @('Microsoft XPS Document Writer', 'Microsoft XPS Document Writer v4')) {
            if (-not $legacyNames.Contains($candidate)) {
                $legacyNames.Add($candidate)
            }
        }
        return $legacyNames.ToArray()
    }

    $names = New-Object Collections.Generic.List[string]

    Get-WmiObject -Class Win32_Printer -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -like '*XPS*' -or
            $_.DriverName -like '*XPS*' -or
            $_.Name -like '*Document Writer*' -or
            $_.DriverName -like '*Document Writer*'
        } |
        ForEach-Object {
            if ($_.DriverName -and -not $names.Contains($_.DriverName)) {
                $names.Add($_.DriverName)
            }
        }

    Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -like '*XPS*' -or
            $_.Name -like '*Document Writer*'
        } |
        ForEach-Object {
            $driverName = ([string]$_.Name).Split(',')[0]
            if ($driverName -and -not $names.Contains($driverName)) {
                $names.Add($driverName)
            }
        }

    foreach ($candidate in $driverCandidates) {
        if (-not $names.Contains($candidate)) {
            $names.Add($candidate)
        }
    }

    return $names.ToArray()
}

function Get-LegacyXpsDrivers {
    Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -like "$canonXpsDriverName*" -or
            $_.Name -like 'Microsoft XPS Document Writer*' -or
            $_.Name -like '*XPS*'
        } |
        Select-Object -ExpandProperty Name
}

function Test-LegacyXpsDriverInstalled {
    param([string]$DriverName)

    $drivers = @(Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -eq $DriverName -or
            $_.Name -like ($DriverName + ',*')
        })
    return $drivers.Count -gt 0
}

function Install-CanonXpsDriver {
    if (Test-LegacyXpsDriverInstalled -DriverName $canonXpsDriverName) {
        return $true
    }
    if (-not (Test-Path -LiteralPath $canonXpsDriverInf -PathType Leaf)) {
        throw "Canon XPSDrv driver INF is missing: $canonXpsDriverInf"
    }

    Write-Host "Installing Canon XPSDrv queue driver from INF: $canonXpsDriverInf"
    $exitCode = Invoke-PrintUI -Arguments ('/ia /q /m "{0}" /f "{1}"' -f $canonXpsDriverName, $canonXpsDriverInf) -IgnoreExitCode
    Start-Sleep -Seconds 1
    if (Test-LegacyXpsDriverInstalled -DriverName $canonXpsDriverName) {
        return $true
    }

    $exitCode = Invoke-PrintUI -Arguments ('/ia /q /m "{0}" /h "x64" /v "Type 3 - User Mode" /f "{1}"' -f $canonXpsDriverName, $canonXpsDriverInf) -IgnoreExitCode
    Start-Sleep -Seconds 1
    if (Test-LegacyXpsDriverInstalled -DriverName $canonXpsDriverName) {
        return $true
    }

    if ($exitCode -eq 0) {
        Write-Warning ("PrintUI accepted {0}, but Win32_PrinterDriver did not list it yet. Continuing to queue creation." -f `
            $canonXpsDriverName)
        return $false
    }

    throw ("Could not install {0}. PrintUI exit code: {1}. This driver package may need to be signed or installed with driver signature enforcement disabled/test mode." -f `
        $canonXpsDriverName,
        $exitCode)
}

function Install-LegacyXpsDriver {
    param([string]$DriverName)

    if ($DriverName -eq $canonXpsDriverName) {
        return (Install-CanonXpsDriver)
    }

    if (Test-LegacyXpsDriverInstalled -DriverName $DriverName) {
        return $true
    }

    $ntprint = Join-Path $env:WINDIR 'inf\ntprint.inf'
    if (-not (Test-Path -LiteralPath $ntprint -PathType Leaf)) {
        Write-Warning "Windows printer driver INF was not found: $ntprint"
        return $false
    }

    Write-Host "Installing inbox XPS driver from ntprint.inf: $DriverName"
    Invoke-PrintUI -Arguments ('/ia /q /m "{0}" /f "{1}"' -f $DriverName, $ntprint) -IgnoreExitCode | Out-Null
    Start-Sleep -Seconds 1
    return (Test-LegacyXpsDriverInstalled -DriverName $DriverName)
}

function Get-ModernXpsDriver {
    foreach ($candidate in $driverCandidates) {
        if (Get-PrinterDriver -Name $candidate -ErrorAction SilentlyContinue) {
            return $candidate
        }
    }

    Enable-XpsServices
    foreach ($candidate in $driverCandidates) {
        try { Add-PrinterDriver -Name $candidate -ErrorAction SilentlyContinue } catch {}
        if (Get-PrinterDriver -Name $candidate -ErrorAction SilentlyContinue) {
            return $candidate
        }
    }

    throw 'Required Windows XPS printer driver is unavailable. Enable XPS Services, restart Windows, and run Setup again.'
}

function Get-WmiPrinterByName {
    param([string]$Name)
    $safeName = $Name.Replace("'", "''")
    return Get-WmiObject -Class Win32_Printer -Filter "Name='$safeName'" -ErrorAction SilentlyContinue
}

function Invoke-PrintUI {
    param(
        [string]$Arguments,
        [switch]$IgnoreExitCode
    )

    $rundll = Join-Path $env:WINDIR 'System32\rundll32.exe'
    $process = Start-Process -FilePath $rundll -ArgumentList ("printui.dll,PrintUIEntry " + $Arguments) `
        -Wait -PassThru -WindowStyle Hidden
    if (-not $IgnoreExitCode -and $process.ExitCode -ne 0) {
        throw "PrintUI failed with exit code $($process.ExitCode): $Arguments"
    }
    return $process.ExitCode
}

function Remove-PrinterQueueLegacy {
    param([string]$Name)

    Invoke-PrintUI -Arguments ('/dl /q /n "{0}"' -f $Name) -IgnoreExitCode | Out-Null
    $safeName = $Name.Replace("'", "''")
    Get-WmiObject -Class Win32_PrintJob -Filter "Name LIKE '$safeName,%'" -ErrorAction SilentlyContinue |
        ForEach-Object { try { $_.Delete() | Out-Null } catch {} }
    $printer = Get-WmiPrinterByName -Name $Name
    if ($printer) {
        try { $printer.Delete() | Out-Null } catch {}
    }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (-not (Get-WmiPrinterByName -Name $Name)) { return $true }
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
    Invoke-PrintUI -Arguments ('/dl /q /n "{0}"' -f $Name) -IgnoreExitCode | Out-Null
    $printer = Get-WmiPrinterByName -Name $Name
    if ($printer) {
        try { $printer.Delete() | Out-Null } catch {}
    }
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (-not (Get-WmiPrinterByName -Name $Name)) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Set-LegacyQueuePort {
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

function Wait-LegacyQueue {
    param(
        [string]$ExpectedPort,
        [string]$ExpectedDriver,
        [int]$Seconds = 12
    )

    for ($attempt = 0; $attempt -lt ($Seconds * 2); $attempt++) {
        $printer = Get-WmiPrinterByName -Name $printerName
        if ($printer -and $printer.PortName -eq $ExpectedPort -and
            ($printer.DriverName -eq $ExpectedDriver -or $printer.DriverName -like '*XPS*')) {
            return $printer
        }
        Start-Sleep -Milliseconds 500
    }
    return (Get-WmiPrinterByName -Name $printerName)
}

function Install-PrinterQueueModern {
    $driverName = Get-ModernXpsDriver

    $port = Get-PrinterPort -Name $portName -ErrorAction SilentlyContinue
    if (-not $port) {
        Add-PrinterPort -Name $portName
    }

    $printer = Get-Printer -Name $printerName -ErrorAction SilentlyContinue
    if ($printer) {
        if ($printer.DriverName -ne $driverName -or $printer.PortName -ne $portName) {
            Get-PrintJob -PrinterName $printerName -ErrorAction SilentlyContinue |
                Remove-PrintJob -ErrorAction SilentlyContinue
            Remove-Printer -Name $printerName
            Start-Sleep -Milliseconds 500
            $printer = $null
        }
    }

    if (-not $printer) {
        Add-Printer -Name $printerName -DriverName $driverName -PortName $portName -Comment $queueComment
    }

    Set-Printer -Name $printerName -KeepPrintedJobs $true -Comment $queueComment
    foreach ($oldPortName in $oldPortNames) {
        if (Get-PrinterPort -Name $oldPortName -ErrorAction SilentlyContinue) {
            Remove-PrinterPort -Name $oldPortName -ErrorAction SilentlyContinue
        }
    }

    return $driverName
}

function Install-PrinterQueueLegacy {
    Enable-XpsServices
    Ensure-SpoolerRunning
    [void](Ensure-LegacyLocalPort)

    $printer = Get-WmiPrinterByName -Name $printerName
    if ($printer) {
        $driverOk = $false
        foreach ($candidate in (Get-LegacyDriverCandidates)) {
            if ($printer.DriverName -eq $candidate -or $printer.DriverName -like '*XPS*') { $driverOk = $true }
        }
        $portOk = $false
        foreach ($candidatePort in (Get-AcceptableQueuePorts)) {
            if ($printer.PortName -eq $candidatePort) { $portOk = $true }
        }
        if (-not $driverOk -or -not $portOk) {
            Write-Host "Removing existing Canon LBP-1120 queue before recreating it. Current port: $($printer.PortName)"
            if (Remove-PrinterQueueLegacy -Name $printerName) {
                $printer = $null
            } else {
                Write-Warning 'Existing queue could not be removed; trying to retarget it to the new local port.'
                if (Set-LegacyQueuePort -Port $portName) {
                    $printer = Get-WmiPrinterByName -Name $printerName
                } else {
                    $printer = Get-WmiPrinterByName -Name $printerName
                    throw "Existing Canon LBP-1120 queue could not be removed or retargeted. Current port: $($printer.PortName). Delete the printer manually and run Setup again."
                }
            }
        }
    }

    if (-not $printer) {
        $lastPrintUiExitCode = $null
        foreach ($candidate in (Get-LegacyDriverCandidates)) {
            $driverInstalled = Install-LegacyXpsDriver -DriverName $candidate
            $ntprint = Join-Path $env:WINDIR 'inf\ntprint.inf'
            $infArgument = ''
            if ($candidate -eq $canonXpsDriverName -and (Test-Path -LiteralPath $canonXpsDriverInf -PathType Leaf)) {
                $infArgument = (' /f "{0}"' -f $canonXpsDriverInf)
            } elseif (Test-Path -LiteralPath $ntprint -PathType Leaf) {
                $infArgument = (' /f "{0}"' -f $ntprint)
            }

            Write-Host "Trying Windows XPS driver through PrintUI: $candidate"
            $lastPrintUiExitCode = Invoke-PrintUI -Arguments ('/if /q /b "{0}" /r "{1}" /m "{2}"{3}' -f $printerName, $portName, $candidate, $infArgument) `
                -IgnoreExitCode
            $printer = Wait-LegacyQueue -ExpectedPort $portName -ExpectedDriver $candidate -Seconds 12
            if ($printer -and $printer.PortName -eq $portName -and
                ($printer.DriverName -eq $candidate -or $printer.DriverName -like '*XPS*')) {
                break
            }
            if ($printer) {
                Write-Warning "Queue still has wrong port after creation attempt. Expected: $portName; actual: $($printer.PortName). Recreating."
                [void](Remove-PrinterQueueLegacy -Name $printerName)
                $printer = $null
            }

            if (-not $printer) {
                try {
                    if ($driverInstalled -or (Test-LegacyXpsDriverInstalled -DriverName $candidate)) {
                        Write-Host "Trying direct Winspool AddPrinter fallback: $candidate"
                        Ensure-WinspoolHelpers
                        [CanonWinspoolInstaller]::AddPrinterQueue($printerName, $portName, $candidate, $queueComment)
                        Start-Sleep -Milliseconds 800
                        $printer = Get-WmiPrinterByName -Name $printerName
                        if ($printer -and $printer.PortName -eq $portName) {
                            break
                        }
                    } else {
                        Write-Warning "Skipping direct AddPrinter fallback because the driver is not visible through Win32_PrinterDriver: $candidate"
                    }
                } catch {
                    Write-Warning "Direct AddPrinter fallback failed for ${candidate}: $($_.Exception.Message)"
                }
            }
        }
    }

    if (-not $printer) {
        $detectedDrivers = @(Get-LegacyXpsDrivers)
        $detectedPrinters = @(Get-WmiObject -Class Win32_Printer -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty Name)
        throw ("Could not create the Canon LBP-1120 Windows printer queue. " +
            "Last PrintUI exit code: {0}. Selected port: {1}. NUL port exists: {2}. Fallback port exists: {3}. Detected XPS drivers: {4}. Installed printers: {5}. " +
            "Enable XPS Services, install .NET Framework 4.8, reboot, and run Repair Canon LBP-1120." -f
            $lastPrintUiExitCode,
            $portName,
            (Test-LocalPortExists -Name $preferredPortName),
            (Test-LocalPortExists -Name $fallbackPortName),
            (($detectedDrivers -join '; ') -replace '[\r\n]+', ' '),
            (($detectedPrinters -join '; ') -replace '[\r\n]+', ' '))
    }

    if ($printer -and $printer.PortName -ne $portName) {
        throw ("Canon LBP-1120 queue was created with the wrong port: {0}. Expected: {1}. Delete the printer manually and run Setup again." -f $printer.PortName, $portName)
    }

    try {
        $printer.KeepPrintedJobs = $true
        $printer.Comment = $queueComment
        $printer.Put() | Out-Null
    } catch {
        Write-Warning "Could not enable retained jobs through WMI: $($_.Exception.Message)"
    }

    return $printer.DriverName
}

function Set-DefaultPrintTicket {
    try {
        Add-Type -AssemblyName ReachFramework
        Add-Type -AssemblyName System.Printing
        $server = New-Object System.Printing.LocalPrintServer
        $queue = $server.GetPrintQueue($printerName)
        $ticket = $queue.DefaultPrintTicket
        $ticket.PageResolution = New-Object System.Printing.PageResolution(600, 600)
        $ticket.PageMediaSize = New-Object System.Printing.PageMediaSize([System.Printing.PageMediaSizeName]::ISOA4)
        $ticket.PageOrientation = [System.Printing.PageOrientation]::Portrait
        $queue.DefaultPrintTicket = $ticket
        try {
            $queue.Commit()
            Write-Host 'Default print profile: A4, portrait, 600 x 600 dpi; CAPT output is monochrome'
        } catch {
            $userQueue = $server.GetPrintQueue($printerName)
            $userTicket = $userQueue.UserPrintTicket
            $userTicket.PageResolution = New-Object System.Printing.PageResolution(600, 600)
            $userTicket.PageMediaSize = New-Object System.Printing.PageMediaSize([System.Printing.PageMediaSizeName]::ISOA4)
            $userTicket.PageOrientation = [System.Printing.PageOrientation]::Portrait
            $userQueue.UserPrintTicket = $userTicket
            $userQueue.Commit()
            Write-Host 'User print profile: A4, portrait, 600 x 600 dpi; CAPT output is monochrome'
        }
    } catch {
        Write-Warning "Could not apply the default 600 dpi PrintTicket: $($_.Exception.Message)"
    }
}

function Write-PrinterSummary {
    if (Test-CommandExists 'Get-Printer') {
        Get-Printer -Name $printerName -ErrorAction SilentlyContinue |
            Format-List Name,DriverName,PortName,PrinterStatus
        return
    }

    Get-WmiPrinterByName -Name $printerName |
        Select-Object Name,DriverName,PortName,PrinterStatus,KeepPrintedJobs |
        Format-List
}

$useModern = (Import-PrintManagementIfAvailable) -and -not (Test-NeedsLegacyQueue) -and -not $ForceLegacy
if ($useModern) {
    $driverName = Install-PrinterQueueModern
} else {
    $driverName = Install-PrinterQueueLegacy
}

Set-DefaultPrintTicket

Write-Host "Printer queue installed: $printerName"
Write-Host "Renderer driver: $driverName"
Write-PrinterSummary
