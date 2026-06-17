[CmdletBinding()]
param(
    [string]$OutputDirectory = ([Environment]::GetFolderPath('Desktop')),
    [switch]$IncludePrivateData
)

$ErrorActionPreference = 'Continue'
function Get-ScriptDirectory {
    if ($PSScriptRoot) { return $PSScriptRoot }
    if ($MyInvocation.MyCommand.Path) {
        return Split-Path -Parent $MyInvocation.MyCommand.Path
    }
    return (Get-Location).Path
}

$scriptDirectory = Get-ScriptDirectory
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$work = Join-Path $env:TEMP "Canon-LBP1120-Diagnostics-$timestamp"
$report = Join-Path $work 'Canon-LBP1120-Diagnostics.txt'
$zip = Join-Path $OutputDirectory "Canon-LBP1120-Diagnostics-$timestamp.zip"
$install = Join-Path $env:ProgramFiles 'Canon LBP-1120 Bridge'
$data = Join-Path $env:ProgramData 'Canon LBP-1120 Bridge'
$serviceName = 'CanonLbp1120Service'
$printerName = 'Canon LASER SHOT LBP-1120'
$bridge = if (Test-Path (Join-Path $scriptDirectory 'CanonLbp1120Bridge.exe')) {
    Join-Path $scriptDirectory 'CanonLbp1120Bridge.exe'
} else {
    Join-Path $install 'CanonLbp1120Bridge.exe'
}

New-Item -ItemType Directory -Force -Path $work,$OutputDirectory | Out-Null

function Get-ShortToken {
    param([string]$Text)
    if ($null -eq $Text -or $Text.Trim().Length -eq 0) { return '' }
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($algorithm.ComputeHash($bytes))).Replace('-', '').Substring(0, 12).ToLowerInvariant()
    } finally {
        $algorithm.Dispose()
    }
}

function Protect-Text {
    [CmdletBinding()]
    param([Parameter(ValueFromPipeline = $true)][AllowNull()][string]$Text)
    process {
        if ($null -eq $Text) { return '' }
        $protected = $Text -replace '(?i)[A-Z]:\\Users\\[^\\\r\n]+', '%USERPROFILE%'
        $protected = $protected -replace '(?i)(DocumentB64|ErrorB64|MessageB64)=\S+', '$1=[redacted]'
        $protected = $protected -replace '(?i)(Captured|Processing) Windows print job (\d+) \([^)]+\)', '$1 Windows print job $2 ([redacted])'
        return $protected
    }
}

function Read-StateFile {
    param([string]$Path)
    $values = @{}
    Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue | ForEach-Object {
        $separator = $_.IndexOf('=')
        if ($separator -gt 0) { $values[$_.Substring(0, $separator)] = $_.Substring($separator + 1) }
    }
    return $values
}

function New-InfoObject {
    param([hashtable]$Properties)
    $object = New-Object PSObject
    foreach ($key in $Properties.Keys) {
        $object | Add-Member -MemberType NoteProperty -Name $key -Value $Properties[$key]
    }
    return $object
}

function Test-CommandExists {
    param([string]$Name)
    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Test-Is64BitOperatingSystemSafe {
    try {
        if ([Environment]::Is64BitOperatingSystem) { return $true }
    } catch {}
    try {
        $os = Get-WmiObject -Class Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os -and $os.OSArchitecture -match '64') { return $true }
    } catch {}
    if ($env:PROCESSOR_ARCHITEW6432 -match '64') { return $true }
    if ($env:PROCESSOR_ARCHITECTURE -match '64') { return $true }
    return $false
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

function Get-CanonPrinterInfo {
    Import-Module PrintManagement -ErrorAction SilentlyContinue
    if (Test-CommandExists 'Get-Printer') {
        return Get-Printer -Name $printerName -ErrorAction SilentlyContinue
    }
    return Get-WmiPrinterByName -Name $printerName
}

function Get-CanonPortInfo {
    Import-Module PrintManagement -ErrorAction SilentlyContinue
    $printer = Get-CanonPrinterInfo
    $portName = if ($printer) { $printer.PortName } else { $null }
    if (Test-CommandExists 'Get-PrinterPort') {
        if ($portName) {
            return Get-PrinterPort -Name $portName -ErrorAction SilentlyContinue
        }
        return Get-PrinterPort -Name 'NUL:' -ErrorAction SilentlyContinue
    }
    if ($portName) {
        return "Legacy queue path: queue port is $portName"
    }
    return 'Legacy queue path: queue port is managed through PrintUI/WMI.'
}

function Get-CanonPrintJobs {
    Import-Module PrintManagement -ErrorAction SilentlyContinue
    if (Test-CommandExists 'Get-PrintJob') {
        return Get-PrintJob -PrinterName $printerName -ErrorAction SilentlyContinue
    }
    $safeName = $printerName.Replace("'", "''")
    return Get-WmiObject -Class Win32_PrintJob -Filter "Name LIKE '$safeName,%'" -ErrorAction SilentlyContinue
}

function Compress-DiagnosticDirectory {
    param([string]$SourceDirectory, [string]$DestinationZip)

    if (Test-CommandExists 'Compress-Archive') {
        Compress-Archive -Path (Join-Path $SourceDirectory '*') -DestinationPath $DestinationZip -CompressionLevel Optimal -Force
        return
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path -LiteralPath $DestinationZip) {
        Remove-Item -LiteralPath $DestinationZip -Force -ErrorAction SilentlyContinue
    }
    [IO.Compression.ZipFile]::CreateFromDirectory($SourceDirectory, $DestinationZip)
}

function Add-Section {
    param([string]$Title, [scriptblock]$Body)
    "===== $Title =====" | Out-File -LiteralPath $report -Append -Encoding utf8
    try {
        & $Body 2>&1 | Out-String -Width 240 | Protect-Text |
            Out-File -LiteralPath $report -Append -Encoding utf8
    } catch {
        ($_ | Out-String | Protect-Text) | Out-File -LiteralPath $report -Append -Encoding utf8
    }
    '' | Out-File -LiteralPath $report -Append -Encoding utf8
}

Add-Section 'Summary' {
    New-InfoObject @{
        Generated = Get-Date
        PrivacyMode = if ($IncludePrivateData) { 'Private data explicitly included' } else { 'Anonymized default' }
        ComputerToken = Get-ShortToken $env:COMPUTERNAME
        OS = [Environment]::OSVersion.VersionString
        Is64BitOS = Test-Is64BitOperatingSystemSafe
        ProcessArchitecture = $env:PROCESSOR_ARCHITECTURE
        Wow64Architecture = $env:PROCESSOR_ARCHITEW6432
        BridgeExists = Test-Path -LiteralPath $bridge
    } | Format-List
}
Add-Section 'Bridge self-test' { if (Test-Path $bridge) { & $bridge selftest } }
Add-Section 'USB printer interfaces' { if (Test-Path $bridge) { & $bridge devices } }
Add-Section 'CAPT status probe' { if (Test-Path $bridge) { & $bridge status } }
Add-Section 'Connected PnP devices matching Canon/LBP/1120' {
    pnputil /enum-devices /connected |
        Select-String -Pattern 'Canon|LBP|1120|VID_04A9|PID_262B' -Context 3,6
}
Add-Section 'Windows printer queue' {
    Get-CanonPrinterInfo |
        Select-Object Name,DriverName,PortName,PrinterStatus,KeepPrintedJobs,JobCount,Published,Shared |
        Format-List
}
Add-Section 'Windows printer port' { Get-CanonPortInfo | Select-Object Name,Description | Format-List }
Add-Section 'XPS printer drivers' {
    Get-WmiObject -Class Win32_PrinterDriver -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -like '*XPS*' -or
            $_.Name -like 'Microsoft XPS Document Writer*'
        } |
        Select-Object Name,DriverPath,InfName |
        Format-Table -AutoSize
}
Add-Section 'Local spool ports registry' {
    $ports = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Ports' -ErrorAction SilentlyContinue
    if ($ports) {
        $ports.PSObject.Properties |
            Where-Object { $_.Name -like '*NUL*' -or $_.Name -like '*XPS*' -or $_.Name -like '*Canon*' } |
            Select-Object Name,Value |
            Format-Table -AutoSize
    }
}
Add-Section 'Pending Windows print jobs (anonymized)' {
    Get-CanonPrintJobs | ForEach-Object {
        New-InfoObject @{
            ID = $_.ID
            DocumentToken = Get-ShortToken ([string]$_.DocumentName)
            JobStatus = $_.JobStatus
            TotalPages = $_.TotalPages
            Size = $_.Size
            SubmittedTime = $_.SubmittedTime
        }
    } | Format-Table -AutoSize
}
Add-Section 'Bridge service state' {
    $path = Join-Path $data 'service-status.state'
    if (Test-Path -LiteralPath $path) {
        $state = Read-StateFile $path
        New-InfoObject @{
            State = $state.State
            JobId = $state.JobId
            UpdatedUtc = $state.UpdatedUtc
        } | Format-List
    }
}
Add-Section 'Persistent job states (anonymized)' {
    Get-ChildItem (Join-Path $data 'State') -Filter '*.state' -ErrorAction SilentlyContinue | ForEach-Object {
        $state = Read-StateFile $_.FullName
        New-InfoObject @{
            JobId = $state.JobId
            State = $state.State
            TotalPages = $state.TotalPages
            Size = $state.Size
            Sha256 = if ($state.Sha256) { $state.Sha256.Substring(0, [Math]::Min(12, $state.Sha256.Length)) } else { '' }
            UpdatedUtc = $state.UpdatedUtc
        }
    } | Sort-Object UpdatedUtc | Format-Table -AutoSize
}
Add-Section 'Duplicate-print receipts' {
    $receipts = @(Get-ChildItem (Join-Path $data 'Receipts') -Filter '*.receipt' -ErrorAction SilentlyContinue)
    New-InfoObject @{
        ReceiptCount = $receipts.Count
        LatestWriteTime = ($receipts | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
    } | Format-List
}
Add-Section 'Active print profile' {
    $settings = Join-Path $data 'print-settings.state'
    if (Test-Path -LiteralPath $settings) {
        Get-Content -LiteralPath $settings | Where-Object { $_ -notmatch 'B64=' }
    }
}
Add-Section 'Quarantine summary' {
    $files = @(Get-ChildItem (Join-Path $data 'Quarantine') -Filter '*.xps' -ErrorAction SilentlyContinue)
    New-InfoObject @{
        QuarantinedJobCount = $files.Count
        TotalBytes = ($files | Measure-Object Length -Sum).Sum
        LatestWriteTime = ($files | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
    } | Format-List
}
Add-Section 'Recent history summary (anonymized)' {
    $history = Join-Path $data 'job-history.tsv'
    if (Test-Path -LiteralPath $history) {
        Get-Content -LiteralPath $history | Select-Object -Last 50 | ForEach-Object {
            $fields = $_ -split "`t"
            if ($fields.Count -ge 6) {
                New-InfoObject @{
                    TimeUtc = $fields[0]
                    JobId = $fields[1]
                    State = $fields[2]
                    Sha256 = $fields[3].Substring(0, [Math]::Min(12, $fields[3].Length))
                    Pages = $fields[4]
                    Size = $fields[5]
                    Profile = if ($fields.Count -gt 9) { $fields[9] } else { '' }
                    RetryCount = if ($fields.Count -gt 13) { $fields[13] } else { '' }
                }
            }
        } | Format-Table -AutoSize
    }
}
Add-Section 'Canon service Application events (last 7 days)' {
    $sourceKey = "HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\$serviceName"
    if (Test-Path -LiteralPath $sourceKey) {
        if (Test-CommandExists 'Get-WinEvent') {
            Get-WinEvent -FilterHashtable @{
                LogName = 'Application'
                ProviderName = $serviceName
                StartTime = (Get-Date).AddDays(-7)
            } -ErrorAction SilentlyContinue |
                Select-Object TimeCreated,Id,LevelDisplayName,Message |
                Format-List
        } else {
            Get-EventLog -LogName Application -Source $serviceName -After (Get-Date).AddDays(-7) `
                -ErrorAction SilentlyContinue |
                Select-Object TimeGenerated,EntryType,EventID,Message |
                Format-List
        }
    } else {
        'Event source is not registered. Run Setup or Repair 5.2.0.'
    }
}
Add-Section 'Bridge processes' {
    Get-Process -Name 'CanonLbp1120Service','CanonLbp1120App','CanonLbp1120Bridge' -ErrorAction SilentlyContinue |
        Select-Object Id,ProcessName,Path,StartTime | Format-Table -AutoSize
}
Add-Section 'Windows service' {
    Get-ServiceConfig |
        Select-Object Name,State,StartMode,StartName,ExitCode | Format-List
}
Add-Section 'Retained Windows spool summary' {
    $files = @(Get-ChildItem (Join-Path $env:WINDIR 'System32\spool\PRINTERS') -Filter '*.SPL' -ErrorAction SilentlyContinue)
    New-InfoObject @{
        SplFileCount = $files.Count
        TotalBytes = ($files | Measure-Object Length -Sum).Sum
        LatestWriteTime = ($files | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
    } | Format-List
}
Add-Section 'Legacy file-port job summary' {
    $jobs = @(Get-ChildItem (Join-Path $programData 'Jobs') -Filter 'port-*.xps' -ErrorAction SilentlyContinue)
    $portFile = Join-Path $programData 'LegacyXpsPort.xps'
    New-InfoObject @{
        FixedFilePort = $portFile
        FixedFilePortExists = Test-Path -LiteralPath $portFile -PathType Leaf
        RetainedFilePortJobCount = $jobs.Count
        RetainedFilePortBytes = ($jobs | Measure-Object Length -Sum).Sum
        LatestFilePortJobWriteTime = ($jobs | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
    } | Format-List
}
Add-Section 'Legacy TCP port check' { netstat -ano | Select-String ':9112' }
Add-Section 'Installed bridge files' {
    Get-ChildItem $install -ErrorAction SilentlyContinue |
        Where-Object { -not $_.PSIsContainer } |
        Select-Object Name,Length,LastWriteTime | Format-Table -AutoSize
}

$serviceLog = Join-Path $data 'service.log'
if (Test-Path -LiteralPath $serviceLog) {
    (Get-Content -LiteralPath $serviceLog -ErrorAction SilentlyContinue | ForEach-Object { Protect-Text $_ }) |
        Set-Content -LiteralPath (Join-Path $work 'service-redacted.log') -Encoding utf8
}

if ($IncludePrivateData) {
    $private = Join-Path $work 'Private'
    New-Item -ItemType Directory -Force -Path $private | Out-Null
    foreach ($path in @(
        $serviceLog,
        (Join-Path $data 'job-history.tsv'),
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Canon-LBP1120-Install.log')
    )) {
        if (Test-Path -LiteralPath $path) { Copy-Item -LiteralPath $path -Destination $private -Force }
    }
    if (Test-Path -LiteralPath (Join-Path $data 'State')) {
        Copy-Item -LiteralPath (Join-Path $data 'State') -Destination $private -Recurse -Force
    }
}

Compress-DiagnosticDirectory -SourceDirectory $work -DestinationZip $zip
Write-Host "Diagnostic report created: $zip"
if (-not $IncludePrivateData) {
    Write-Host 'Private document names, user name, raw history, and raw state files were excluded.'
}
