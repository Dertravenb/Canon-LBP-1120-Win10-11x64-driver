[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$CertificateThumbprint,
    [string]$TimestampServer = 'http://timestamp.digicert.com'
)

$ErrorActionPreference = 'Stop'
$thumbprint = $CertificateThumbprint.Replace(' ', '').ToUpperInvariant()
$certificate = @(
    Get-ChildItem -Path Cert:\CurrentUser\My,Cert:\LocalMachine\My -ErrorAction SilentlyContinue |
        Where-Object { $_.Thumbprint -eq $thumbprint -and $_.HasPrivateKey }
)[0]
if (-not $certificate) {
    throw "A code-signing certificate with a private key was not found: $thumbprint"
}

function Sign-File {
    param([Parameter(Mandatory = $true)][string]$Path)

    $signature = Set-AuthenticodeSignature -FilePath $Path -Certificate $certificate `
        -HashAlgorithm SHA256 -TimestampServer $TimestampServer
    if ($signature.Status -ne 'Valid') {
        throw "Signing failed for $Path`: $($signature.Status) $($signature.StatusMessage)"
    }
    Write-Host "Signed: $Path"
}

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'build.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }

$outputs = Join-Path $PSScriptRoot 'outputs'
foreach ($name in 'CanonLbp1120Bridge.exe','CanonLbp1120App.exe','CanonLbp1120Service.exe') {
    Sign-File (Join-Path $outputs $name)
}

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File `
    (Join-Path $PSScriptRoot 'build-release.ps1') -SkipBuild
if ($LASTEXITCODE -ne 0) { throw 'Release packaging failed.' }

Sign-File (Join-Path $outputs 'Setup-Canon-LBP1120.exe')

Write-Host 'Signed release completed.'
Get-AuthenticodeSignature -FilePath @(
    (Join-Path $outputs 'CanonLbp1120Bridge.exe'),
    (Join-Path $outputs 'CanonLbp1120App.exe'),
    (Join-Path $outputs 'CanonLbp1120Service.exe'),
    (Join-Path $outputs 'Setup-Canon-LBP1120.exe')
) | Format-Table Path,Status,SignerCertificate -AutoSize
