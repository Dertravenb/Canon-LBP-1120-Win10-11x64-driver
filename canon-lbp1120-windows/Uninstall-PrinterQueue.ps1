[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
$printerName = 'Canon LASER SHOT LBP-1120'
$portNames = @('\\.\pipe\CanonLbp1120Print', 'Canon LBP-1120 CAPT Bridge')

function Test-CommandExists {
    param([string]$Name)
    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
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

Import-Module PrintManagement -ErrorAction SilentlyContinue
if (Test-CommandExists 'Remove-Printer') {
    if (Test-CommandExists 'Get-PrintJob') {
        Get-PrintJob -PrinterName $printerName -ErrorAction SilentlyContinue |
            Remove-PrintJob -ErrorAction SilentlyContinue
    }
    Remove-Printer -Name $printerName -ErrorAction SilentlyContinue
} else {
    Invoke-PrintUI -Arguments ('/dl /q /n "{0}"' -f $printerName) | Out-Null
    $printer = Get-WmiPrinterByName -Name $printerName
    if ($printer) {
        try { $printer.Delete() | Out-Null } catch {}
    }
}

Start-Sleep -Milliseconds 500
if (Test-CommandExists 'Remove-PrinterPort') {
    foreach ($portName in $portNames) {
        Remove-PrinterPort -Name $portName -ErrorAction SilentlyContinue
    }
}
