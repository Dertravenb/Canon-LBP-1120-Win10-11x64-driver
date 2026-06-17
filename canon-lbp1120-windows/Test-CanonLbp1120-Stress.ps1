[CmdletBinding()]
param(
    [switch]$Extended,
    [string]$OutputDirectory = (Join-Path $env:TEMP 'Canon-LBP1120-Stress')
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
$bridge = Join-Path $scriptDirectory 'CanonLbp1120Bridge.exe'
if (-not (Test-Path -LiteralPath $bridge)) {
    $bridge = Join-Path $env:ProgramFiles 'Canon LBP-1120 Bridge\CanonLbp1120Bridge.exe'
}
if (-not (Test-Path -LiteralPath $bridge)) { throw 'CanonLbp1120Bridge.exe was not found.' }

Remove-Item -LiteralPath $OutputDirectory -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$result = Join-Path $OutputDirectory 'stress-results.txt'

$source = @"
using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Xps;
using System.Windows.Xps.Packaging;

public static class CanonStressXps
{
    public static void Create(string path, int pages)
    {
        const double width = 793.76;
        const double height = 1122.56;
        FixedDocument document = new FixedDocument();
        document.DocumentPaginator.PageSize = new Size(width, height);
        for (int number = 1; number <= pages; number++)
        {
            FixedPage page = new FixedPage();
            page.Width = width;
            page.Height = height;
            AddText(page, "Canon LBP-1120 stress page " + number + " / " + pages, 45, 45, 26);
            for (int line = 0; line < 45; line++)
                AddText(page, "Page " + number + ", line " + line + ": ABCDEFGHIJKLMNOPQRSTUVWXYZ 0123456789",
                    45, 105 + line * 20, 11);
            AddText(page, "BOTTOM " + number, 45, height - 60, 18);
            PageContent content = new PageContent();
            ((IAddChild)content).AddChild(page);
            document.Pages.Add(content);
        }
        using (XpsDocument xps = new XpsDocument(path, FileAccess.Write))
        {
            XpsDocument.CreateXpsDocumentWriter(xps).Write(document);
        }
    }

    private static void AddText(FixedPage page, string text, double x, double y, double size)
    {
        TextBlock block = new TextBlock();
        block.Text = text;
        block.FontFamily = new FontFamily("Arial");
        block.FontSize = size;
        block.Foreground = Brushes.Black;
        FixedPage.SetLeft(block, x);
        FixedPage.SetTop(block, y);
        page.Children.Add(block);
    }
}
"@

$references = @('System.dll','System.Core.dll') + (@('WindowsBase','PresentationCore','PresentationFramework',
    'ReachFramework','System.Printing','System.Xaml') | ForEach-Object {
        $name = $_
        Add-Type -AssemblyName $name
        ([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq $name } |
            Select-Object -First 1).Location
    })
Add-Type -TypeDefinition $source -ReferencedAssemblies $references

function Invoke-Bridge {
    param([string[]]$Arguments, [string]$ExpectedPattern)
    $output = & $bridge @Arguments 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $output -notmatch $ExpectedPattern) {
        throw "Bridge test failed: $($Arguments -join ' ')`r`n$output"
    }
    $output | Add-Content -LiteralPath $result -Encoding UTF8
}

& $bridge selftest 2>&1 | Add-Content -LiteralPath $result -Encoding UTF8
if ($LASTEXITCODE -ne 0) { throw '600 dpi/CAPT self-test failed.' }

$counts = if ($Extended) { 1,10,100,500 } else { 1,10 }
foreach ($count in $counts) {
    $xps = Join-Path $OutputDirectory "stress-$count-pages.xps"
    [CanonStressXps]::Create($xps, $count)
    $options = Join-Path $OutputDirectory "stress-$count.options"
    @(
        'Version=1'
        'Profile=Text'
        'Threshold=190'
        'Brightness=0'
        'Contrast=10'
        "PageRange=$(if ($count -gt 10) { "1,$count" } else { '' })"
        'Copies=1'
        'Duplex=None'
        'MaxRetries=3'
    ) | Set-Content -LiteralPath $options -Encoding ASCII
    Invoke-Bridge -Arguments @('validatexps',$xps,$options) -ExpectedPattern 'Direct XPS validation completed'
}

$twoPage = Join-Path $OutputDirectory 'stress-2-pages.xps'
[CanonStressXps]::Create($twoPage, 2)
$duplexOptions = Join-Path $OutputDirectory 'duplex.options'
@('Version=1','Profile=Photo','Threshold=180','Brightness=10','Contrast=15',
  'PageRange=1-2','Copies=2','Duplex=EvenReverse','MaxRetries=3') |
    Set-Content -LiteralPath $duplexOptions -Encoding ASCII
Invoke-Bridge -Arguments @('validatexps',$twoPage,$duplexOptions) -ExpectedPattern '2 selected output page\(s\)'

$preview = Join-Path $OutputDirectory 'preview'
Invoke-Bridge -Arguments @('previewxps',$twoPage,$preview,$duplexOptions) -ExpectedPattern 'Preview completed: 2 page\(s\)'
if (@(Get-ChildItem $preview -Filter '*.png').Count -ne 2) { throw 'Preview did not create two PNG pages.' }

$corrupt = Join-Path $OutputDirectory 'corrupt.xps'
[IO.File]::WriteAllText($corrupt, 'not an XPS document')
$previousPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $bridge validatexps $corrupt 2>$null | Out-Null
$corruptExitCode = $LASTEXITCODE
$ErrorActionPreference = $previousPreference
if ($corruptExitCode -eq 0) { throw 'Corrupt XPS was incorrectly accepted.' }

"PASS: Canon LBP-1120 offline stress tests completed. Extended=$Extended" |
    Add-Content -LiteralPath $result -Encoding UTF8
Write-Host "Stress tests passed: $result"
