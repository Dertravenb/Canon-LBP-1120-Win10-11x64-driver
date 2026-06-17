[CmdletBinding()]
param(
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$outputs = Join-Path $PSScriptRoot 'outputs'
$stage = Join-Path $PSScriptRoot 'work\release\Canon-LBP1120-Windows-x64'
$diagnosticsStage = Join-Path $PSScriptRoot 'work\release\Canon-LBP1120-Diagnostics'
$setup = Join-Path $outputs 'Setup-Canon-LBP1120.exe'

Get-ChildItem -LiteralPath $outputs -Filter 'Canon-LBP1120-Diagnostics-20*.zip' -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $outputs 'Repair-Canon-LBP1120.zip') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $PSScriptRoot 'work\release\Canon-LBP1120-Setup.sed') `
    -Force -ErrorAction SilentlyContinue

if (-not $SkipBuild) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'build.ps1')
    if ($LASTEXITCODE -ne 0) {
        throw 'Build failed.'
    }
}

Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $diagnosticsStage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $stage | Out-Null
$files = @(
    @{ Source = 'outputs\CanonLbp1120Bridge.exe'; Target = 'CanonLbp1120Bridge.exe' },
    @{ Source = 'outputs\CanonLbp1120App.exe'; Target = 'CanonLbp1120App.exe' },
    @{ Source = 'outputs\CanonLbp1120Service.exe'; Target = 'CanonLbp1120Service.exe' },
    @{ Source = 'Install-CanonLbp1120.ps1'; Target = 'Install-CanonLbp1120.ps1' },
    @{ Source = 'Uninstall-CanonLbp1120.ps1'; Target = 'Uninstall-CanonLbp1120.ps1' },
    @{ Source = 'Install-PrinterQueue.ps1'; Target = 'Install-PrinterQueue.ps1' },
    @{ Source = 'Uninstall-PrinterQueue.ps1'; Target = 'Uninstall-PrinterQueue.ps1' },
    @{ Source = 'Repair-CanonLbp1120.ps1'; Target = 'Repair-CanonLbp1120.ps1' },
    @{ Source = 'Collect-CanonLbp1120-Diagnostics.ps1'; Target = 'Collect-CanonLbp1120-Diagnostics.ps1' },
    @{ Source = 'Test-CanonLbp1120-Installation.ps1'; Target = 'Test-CanonLbp1120-Installation.ps1' },
    @{ Source = 'Test-CanonLbp1120-Stress.ps1'; Target = 'Test-CanonLbp1120-Stress.ps1' },
    @{ Source = 'driver\CanonLbp1120XpsDrv.inf'; Target = 'driver\CanonLbp1120XpsDrv.inf' },
    @{ Source = 'driver\CanonLbp1120XpsDrv.gpd'; Target = 'driver\CanonLbp1120XpsDrv.gpd' },
    @{ Source = 'README.txt'; Target = 'README.txt' },
    @{ Source = 'DIAGNOSTICS.txt'; Target = 'DIAGNOSTICS.txt' },
    @{ Source = 'SIGNING.md'; Target = 'SIGNING.md' },
    @{ Source = 'XP-USB-CAPTURE-FINDINGS.md'; Target = 'XP-USB-CAPTURE-FINDINGS.md' },
    @{ Source = 'COPYING'; Target = 'COPYING' },
    @{ Source = 'installer\Install.cmd'; Target = 'Install.cmd' },
    @{ Source = 'installer\Repair.cmd'; Target = 'Repair-Canon-LBP1120.cmd' },
    @{ Source = 'installer\Diagnostics.cmd'; Target = 'Collect-Diagnostics.cmd' }
)
foreach ($file in $files) {
    $target = Join-Path $stage $file.Target
    $targetDirectory = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $targetDirectory)) {
        New-Item -ItemType Directory -Force -Path $targetDirectory | Out-Null
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file.Source) -Destination $target -Force
}

$zip = Join-Path $outputs 'Canon-LBP1120-Windows-x64.zip'
Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'README.txt') `
    -Destination (Join-Path $outputs 'README.txt') -Force

$diagnosticsFiles = @(
    @{ Source = 'outputs\CanonLbp1120Bridge.exe'; Target = 'CanonLbp1120Bridge.exe' },
    @{ Source = 'Collect-CanonLbp1120-Diagnostics.ps1'; Target = 'Collect-CanonLbp1120-Diagnostics.ps1' },
    @{ Source = 'installer\Diagnostics.cmd'; Target = 'Collect-Diagnostics.cmd' },
    @{ Source = 'DIAGNOSTICS.txt'; Target = 'DIAGNOSTICS.txt' }
)
New-Item -ItemType Directory -Force -Path $diagnosticsStage | Out-Null
foreach ($file in $diagnosticsFiles) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file.Source) -Destination (Join-Path $diagnosticsStage $file.Target) -Force
}
$diagnosticsZip = Join-Path $outputs 'Canon-LBP1120-Diagnostics-Tool.zip'
Compress-Archive -Path $diagnosticsStage -DestinationPath $diagnosticsZip -CompressionLevel Optimal -Force

$payload = foreach ($file in $files) {
    $bytes = [IO.File]::ReadAllBytes((Join-Path $stage $file.Target))
    $base64 = [Convert]::ToBase64String($bytes)
    $payloadName = $file.Target.Replace('\', '\\').Replace('"', '\"')
    "new Payload(`"$payloadName`", `"$base64`")"
}
$payloadEntries = $payload -join ",`r`n            "

$setupSource = @"
using System;
using System.Diagnostics;
using System.IO;
using System.Security.Principal;
using System.Text;
using System.Windows.Forms;

internal static class CanonLbp1120Setup
{
    private sealed class Payload
    {
        public string Name;
        public string Data;
        public Payload(string name, string data) { Name = name; Data = data; }
    }

    [STAThread]
    private static void Main(string[] args)
    {
        bool testMode = args.Length >= 2 && args[0] == "--test-dir";
        bool elevatedMarker = Array.IndexOf(args, "--elevated") >= 0;
        bool quiet = Array.IndexOf(args, "--quiet") >= 0;
        if (!testMode && !elevatedMarker && !IsAdministrator())
        {
            try
            {
                ProcessStartInfo elevate = new ProcessStartInfo();
                elevate.FileName = Process.GetCurrentProcess().MainModule.FileName;
                elevate.Arguments = quiet ? "--elevated --quiet" : "--elevated";
                elevate.UseShellExecute = true;
                elevate.Verb = "runas";
                using (Process process = Process.Start(elevate))
                {
                    process.WaitForExit();
                    Environment.ExitCode = process.ExitCode;
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show("Administrator permission is required." + Environment.NewLine + ex.Message,
                    "Canon LBP-1120", MessageBoxButtons.OK, MessageBoxIcon.Error);
                Environment.ExitCode = 1;
            }
            return;
        }

        string temporary = Path.Combine(Path.GetTempPath(), "Canon-LBP1120-" + Guid.NewGuid().ToString("N"));
        string logPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            "Canon-LBP1120-Install.log");
        try
        {
            Directory.CreateDirectory(temporary);
            Payload[] files = new Payload[] {
            $payloadEntries
            };
            foreach (Payload file in files)
            {
                string target = Path.Combine(temporary, file.Name);
                string directory = Path.GetDirectoryName(target);
                if (!Directory.Exists(directory)) Directory.CreateDirectory(directory);
                File.WriteAllBytes(target, Convert.FromBase64String(file.Data));
            }

            string installer = Path.Combine(temporary, "Install-CanonLbp1120.ps1");
            string extra = " -NoLaunch";
            if (testMode)
            {
                extra = " -InstallDirectory \"" + args[1] + "\" -NoShellIntegration -NoPrinterQueue -NoLaunch";
            }

            ProcessStartInfo start = new ProcessStartInfo();
            start.FileName = GetPowerShellPath();
            start.Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + installer + "\"" + extra;
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.RedirectStandardOutput = true;
            start.RedirectStandardError = true;

            using (Process process = Process.Start(start))
            {
                string output = process.StandardOutput.ReadToEnd();
                string error = process.StandardError.ReadToEnd();
                process.WaitForExit();
                try
                {
                    File.WriteAllText(logPath, output + Environment.NewLine + error, Encoding.UTF8);
                }
                catch { }
                if (process.ExitCode != 0)
                {
                    throw new InvalidOperationException(output + Environment.NewLine + error);
                }
            }

            if (!testMode && !quiet)
            {
                string installDirectory = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                    "Canon LBP-1120 Bridge");
                Process.Start(new ProcessStartInfo("explorer.exe",
                    "\"" + Path.Combine(installDirectory, "CanonLbp1120App.exe") + "\"")
                    { UseShellExecute = true });
            }

            if (!testMode && !quiet)
            {
                MessageBox.Show("Canon LBP-1120 Bridge installed successfully.", "Canon LBP-1120",
                    MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
        }
        catch (Exception ex)
        {
            if (!testMode)
            {
                MessageBox.Show("Installation failed:" + Environment.NewLine + ex.Message, "Canon LBP-1120",
                    MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            try
            {
                File.AppendAllText(logPath, Environment.NewLine + ex.ToString(), Encoding.UTF8);
            }
            catch { }
            if (!testMode)
            {
                MessageBox.Show("Diagnostic log:" + Environment.NewLine + logPath, "Canon LBP-1120",
                    MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            Environment.ExitCode = 1;
        }
        finally
        {
            try { Directory.Delete(temporary, true); } catch { }
        }
    }

    private static bool IsAdministrator()
    {
        WindowsIdentity identity = WindowsIdentity.GetCurrent();
        WindowsPrincipal principal = new WindowsPrincipal(identity);
        return principal.IsInRole(WindowsBuiltInRole.Administrator);
    }

    private static string GetPowerShellPath()
    {
        string windir = Environment.GetEnvironmentVariable("WINDIR");
        if (!String.IsNullOrEmpty(windir))
        {
            string sysnative = Path.Combine(windir, "Sysnative\\WindowsPowerShell\\v1.0\\powershell.exe");
            if (File.Exists(sysnative)) return sysnative;

            string system32 = Path.Combine(windir, "System32\\WindowsPowerShell\\v1.0\\powershell.exe");
            if (File.Exists(system32)) return system32;
        }
        return "powershell.exe";
    }
}
"@

Remove-Item -LiteralPath $setup -Force -ErrorAction SilentlyContinue
Add-Type -TypeDefinition $setupSource -OutputAssembly $setup -OutputType WindowsApplication `
    -ReferencedAssemblies 'System.dll','System.Core.dll','System.Windows.Forms.dll'

Write-Host "Built: $setup"
Write-Host "Built: $zip"
Write-Host "Built: $diagnosticsZip"
