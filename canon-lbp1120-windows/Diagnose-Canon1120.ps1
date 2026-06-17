[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

Write-Host 'Canon 1120 diagnostics'
Write-Host '======================'
Write-Host

$matches = pnputil /enum-devices /connected |
    Select-String -Pattern 'Canon|LBP|1120|VID_04A9' -Context 2,4

if ($matches) {
    Write-Host 'Potential Canon device entries:'
    $matches | ForEach-Object { $_.ToString() }
} else {
    Write-Warning 'Canon/LBP/1120 device is not currently visible. Connect USB and power on the printer.'
}

Write-Host
Write-Host 'USB printer-class interfaces visible to the bridge:'
$bridge = Join-Path $PSScriptRoot 'outputs\CanonLbp1120Bridge.exe'
if (Test-Path -LiteralPath $bridge) {
    & $bridge devices
} else {
    Write-Warning 'Bridge executable is not built. Run: powershell -ExecutionPolicy Bypass -File .\build.ps1'
}

Write-Host
Write-Host 'Expected old LASER SHOT LBP-1120 hardware ID includes:'
Write-Host '  USBPRINT\CanonLASER_SHOT_LBP-91D2'
Write-Host
Write-Host 'Do not use this bridge for i-SENSYS LBP112 or imageCLASS D1120.'
