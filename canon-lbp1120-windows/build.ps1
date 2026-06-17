[CmdletBinding()]
param(
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $PSScriptRoot 'outputs'
}
$source = Join-Path $PSScriptRoot 'src\CanonLbp1120Bridge.cs'
$xpsSource = Join-Path $PSScriptRoot 'src\XpsDirectRenderer.cs'
$optionsSource = Join-Path $PSScriptRoot 'src\PrintOptions.cs'
$output = Join-Path $OutputDirectory 'CanonLbp1120Bridge.exe'
$appCodeSource = Join-Path $PSScriptRoot 'src\CanonLbp1120App.cs'
$appOutput = Join-Path $OutputDirectory 'CanonLbp1120App.exe'
$serviceSource = Join-Path $PSScriptRoot 'src\CanonLbp1120Service.cs'
$serviceOutput = Join-Path $OutputDirectory 'CanonLbp1120Service.exe'
$serviceReferences = @(
    'System.dll',
    'System.Core.dll',
    'System.ServiceProcess.dll'
)
$bridgeReferences = @('System.dll','System.Core.dll','System.Drawing.dll') + (@(
    'WindowsBase',
    'PresentationCore',
    'PresentationFramework',
    'ReachFramework',
    'System.Printing',
    'System.Xaml'
) | ForEach-Object {
    $assemblyName = $_
    Add-Type -AssemblyName $assemblyName
    ([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq $assemblyName } | Select-Object -First 1).Location
})

New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
Remove-Item -LiteralPath $output -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $appOutput -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $serviceOutput -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $OutputDirectory 'CanonLbp1120Spooler.exe') -Force -ErrorAction SilentlyContinue

Add-Type `
    -Path $source,$xpsSource,$optionsSource `
    -OutputAssembly $output `
    -OutputType ConsoleApplication `
    -ReferencedAssemblies $bridgeReferences

Add-Type `
    -Path $serviceSource,$optionsSource `
    -OutputAssembly $serviceOutput `
    -OutputType ConsoleApplication `
    -ReferencedAssemblies $serviceReferences

if (-not (Test-Path -LiteralPath $appCodeSource -PathType Leaf)) {
    throw "Control Center source is missing: $appCodeSource"
}
Add-Type `
    -Path $appCodeSource `
    -OutputAssembly $appOutput `
    -OutputType WindowsApplication `
    -ReferencedAssemblies 'System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll','System.ServiceProcess.dll','System.Management.dll'

Write-Host "Built: $output"
Write-Host "Built: $appOutput"
Write-Host "Built: $serviceOutput"
