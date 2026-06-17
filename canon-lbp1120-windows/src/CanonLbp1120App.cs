using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Management;
using System.ServiceProcess;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace CanonLbp1120ControlCenter
{
    internal static class Program
    {
        [STAThread]
        private static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }

    internal sealed class MainForm : Form
    {
        private const string PrinterName = "Canon LASER SHOT LBP-1120";
        private const string ServiceName = "CanonLbp1120Service";
        private const string DeviceMatch = "vid_04a9&pid_262b";

        private readonly TextBox logBox;
        private readonly Button[] actionButtons;
        private readonly StatusCard queueStatus;
        private readonly StatusCard usbStatus;
        private readonly StatusCard bridgeStatus;
        private readonly StatusCard captStatus;
        private readonly System.Windows.Forms.Timer refreshTimer;
        private volatile bool refreshInProgress;

        public MainForm()
        {
            Text = "Canon LBP-1120 Control Center";
            StartPosition = FormStartPosition.CenterScreen;
            MinimumSize = new Size(700, 700);
            Size = new Size(820, 760);
            Font = new Font("Segoe UI", 10f);
            BackColor = Color.FromArgb(246, 248, 252);

            Panel header = new Panel();
            header.Dock = DockStyle.Top;
            header.Height = 104;
            header.BackColor = Color.FromArgb(32, 91, 180);
            Controls.Add(header);

            Label title = new Label();
            title.AutoSize = false;
            title.Text = "Canon LBP-1120 Control Center";
            title.ForeColor = Color.White;
            title.Font = new Font("Segoe UI", 20f, FontStyle.Bold);
            title.Location = new Point(28, 19);
            title.Size = new Size(720, 36);
            header.Controls.Add(title);

            Label subtitle = new Label();
            subtitle.AutoSize = false;
            subtitle.Text = "Windows 10/11 x64";
            subtitle.ForeColor = Color.FromArgb(224, 235, 255);
            subtitle.Font = new Font("Segoe UI", 11f);
            subtitle.Location = new Point(31, 60);
            subtitle.Size = new Size(720, 26);
            header.Controls.Add(subtitle);

            TableLayoutPanel statusGrid = new TableLayoutPanel();
            statusGrid.Dock = DockStyle.Top;
            statusGrid.Height = 158;
            statusGrid.Padding = new Padding(24, 18, 24, 6);
            statusGrid.ColumnCount = 2;
            statusGrid.RowCount = 2;
            statusGrid.BackColor = BackColor;
            statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            statusGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            statusGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
            statusGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
            Controls.Add(statusGrid);

            queueStatus = new StatusCard("System Queue");
            usbStatus = new StatusCard("USB");
            bridgeStatus = new StatusCard("Background Bridge");
            captStatus = new StatusCard("CAPT / Jobs");
            statusGrid.Controls.Add(queueStatus.Root, 0, 0);
            statusGrid.Controls.Add(usbStatus.Root, 1, 0);
            statusGrid.Controls.Add(bridgeStatus.Root, 0, 1);
            statusGrid.Controls.Add(captStatus.Root, 1, 1);

            TableLayoutPanel grid = new TableLayoutPanel();
            grid.Dock = DockStyle.Top;
            grid.Height = 252;
            grid.Padding = new Padding(24, 8, 24, 10);
            grid.ColumnCount = 2;
            grid.RowCount = 4;
            grid.BackColor = BackColor;
            grid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            grid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            for (int i = 0; i < 4; i++) grid.RowStyles.Add(new RowStyle(SizeType.Absolute, 58));
            Controls.Add(grid);

            actionButtons = new Button[]
            {
                CreateButton("Print Test Page", PrintTestPage),
                CreateButton("Check CAPT Status", CheckCaptStatus),
                CreateButton("Open System Queue", OpenSystemQueue),
                CreateButton("Restart Print Service", RestartPrintService),
                CreateButton("Create Diagnostic ZIP", CreateDiagnosticZip),
                CreateButton("Run Offline Stress Tests", RunOfflineStressTests),
                CreateButton("Open Service Log", OpenServiceLog)
            };

            for (int i = 0; i < actionButtons.Length; i++)
            {
                grid.Controls.Add(actionButtons[i], i % 2, i / 2);
            }

            Panel logPanel = new Panel();
            logPanel.Dock = DockStyle.Fill;
            logPanel.Padding = new Padding(24, 0, 24, 24);
            logPanel.BackColor = BackColor;
            Controls.Add(logPanel);

            Label logTitle = new Label();
            logTitle.Text = "Result";
            logTitle.Dock = DockStyle.Top;
            logTitle.Height = 30;
            logTitle.Font = new Font("Segoe UI", 11f, FontStyle.Bold);
            logTitle.ForeColor = Color.FromArgb(38, 44, 58);
            logPanel.Controls.Add(logTitle);

            logBox = new TextBox();
            logBox.Dock = DockStyle.Fill;
            logBox.Multiline = true;
            logBox.ReadOnly = true;
            logBox.ScrollBars = ScrollBars.Vertical;
            logBox.BorderStyle = BorderStyle.FixedSingle;
            logBox.BackColor = Color.White;
            logBox.ForeColor = Color.FromArgb(30, 34, 42);
            logBox.Font = new Font("Consolas", 9.5f);
            logPanel.Controls.Add(logBox);

            AppendLog("Ready. Choose an action.");
            SetInitialStatuses();
            RefreshStatusesAsync();

            refreshTimer = new System.Windows.Forms.Timer();
            refreshTimer.Interval = 5000;
            refreshTimer.Tick += delegate { RefreshStatusesAsync(); };
            refreshTimer.Start();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            if (refreshTimer != null) refreshTimer.Stop();
            base.OnFormClosed(e);
        }

        private Button CreateButton(string text, EventHandler handler)
        {
            Button button = new Button();
            button.Text = text;
            button.Dock = DockStyle.Fill;
            button.Margin = new Padding(6);
            button.FlatStyle = FlatStyle.Flat;
            button.FlatAppearance.BorderSize = 0;
            button.BackColor = Color.White;
            button.ForeColor = Color.FromArgb(31, 55, 91);
            button.Font = new Font("Segoe UI", 10.5f, FontStyle.Bold);
            button.Cursor = Cursors.Hand;
            button.Click += handler;
            return button;
        }

        private void SetInitialStatuses()
        {
            Color neutral = Color.FromArgb(115, 123, 138);
            queueStatus.Set("Checking...", "", neutral);
            usbStatus.Set("Checking...", "", neutral);
            bridgeStatus.Set("Checking...", "", neutral);
            captStatus.Set("Checking...", "", neutral);
        }

        private void RefreshStatusesAsync()
        {
            if (refreshInProgress || IsDisposed) return;
            refreshInProgress = true;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    UpdateQueueStatus();
                    UpdateUsbStatus();
                    UpdateBridgeStatus();
                    UpdateCaptStatus();
                }
                finally
                {
                    refreshInProgress = false;
                }
            });
        }

        private void UpdateQueueStatus()
        {
            try
            {
                using (ManagementObject printer = GetCanonPrinter())
                {
                    if (printer == null)
                    {
                        queueStatus.Set("Not Installed", "Printer was not found in the system queue.", BadColor());
                        return;
                    }

                    string port = GetProperty(printer, "PortName");
                    string driver = GetProperty(printer, "DriverName");
                    int jobs = GetIntProperty(printer, "JobCount");
                    bool offline = GetBoolProperty(printer, "WorkOffline");
                    string value = offline ? "Offline" : "Installed";
                    Color color = offline ? WarnColor() : GoodColor();
                    queueStatus.Set(value, "Jobs: " + jobs + " | Port: " + port + " | Driver: " + driver, color);
                }
            }
            catch (Exception ex)
            {
                queueStatus.Set("Error", ex.Message, BadColor());
            }
        }

        private void UpdateUsbStatus()
        {
            try
            {
                string bridge = GetBridgePath();
                if (!File.Exists(bridge))
                {
                    usbStatus.Set("Missing bridge.exe", bridge, BadColor());
                    return;
                }

                string output = RunProcess(bridge, "devices", 10000);
                if (output.IndexOf(DeviceMatch, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    usbStatus.Set("Connected", FirstUsefulLine(output), GoodColor());
                }
                else
                {
                    usbStatus.Set("Not Found", FirstUsefulLine(output), BadColor());
                }
            }
            catch (Exception ex)
            {
                usbStatus.Set("Error", ex.Message, BadColor());
            }
        }

        private void UpdateBridgeStatus()
        {
            try
            {
                using (ServiceController service = new ServiceController(ServiceName))
                {
                    ServiceControllerStatus status = service.Status;
                    if (status == ServiceControllerStatus.Running)
                    {
                        bridgeStatus.Set("Running", "Windows service " + ServiceName + " is running.", GoodColor());
                    }
                    else if (status == ServiceControllerStatus.StartPending || status == ServiceControllerStatus.StopPending)
                    {
                        bridgeStatus.Set("Changing State", status.ToString(), WarnColor());
                    }
                    else
                    {
                        bridgeStatus.Set("Stopped", status.ToString(), BadColor());
                    }
                }
            }
            catch (InvalidOperationException)
            {
                bridgeStatus.Set("Not Installed", "Service " + ServiceName + " was not found.", BadColor());
            }
            catch (Exception ex)
            {
                bridgeStatus.Set("Error", ex.Message, BadColor());
            }
        }

        private void UpdateCaptStatus()
        {
            try
            {
                string statusPath = Path.Combine(GetDataDirectory(), "service-status.state");
                if (!File.Exists(statusPath))
                {
                    captStatus.Set("No Data", "The service has not written a status file yet.", WarnColor());
                    return;
                }

                Dictionary<string, string> values = ReadStateFile(statusPath);
                string state = GetValue(values, "State");
                string jobId = GetValue(values, "JobId");
                string message = DecodeB64(GetValue(values, "MessageB64"));
                string updated = FormatUpdated(GetValue(values, "UpdatedUtc"));

                Color color = StateColor(state);
                string value = TranslateState(state);
                string detail = message;
                if (!String.IsNullOrWhiteSpace(jobId) && jobId != "0") detail += " | Job " + jobId;
                if (!String.IsNullOrWhiteSpace(updated)) detail += " | " + updated;
                captStatus.Set(value, detail.Trim(), color);
            }
            catch (Exception ex)
            {
                captStatus.Set("Error", ex.Message, BadColor());
            }
        }

        private void PrintTestPage(object sender, EventArgs e)
        {
            RunCapturedAction("Print Test Page", delegate
            {
                string rundll = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "rundll32.exe");
                string arguments = "printui.dll,PrintUIEntry /k /n " + Quote(PrinterName);
                return RunProcess(rundll, arguments, 60000);
            });
        }

        private void CheckCaptStatus(object sender, EventArgs e)
        {
            RunCapturedAction("CAPT Status Check", delegate
            {
                return RunProcess(GetBridgePath(), "status", 60000);
            });
        }

        private void OpenSystemQueue(object sender, EventArgs e)
        {
            try
            {
                string rundll = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "rundll32.exe");
                StartDetached(rundll, "printui.dll,PrintUIEntry /o /n " + Quote(PrinterName), false);
                AppendLog("System printer queue opened.");
            }
            catch (Exception ex)
            {
                AppendLog("Queue open error: " + ex.Message);
            }
        }

        private void RestartPrintService(object sender, EventArgs e)
        {
            try
            {
                string script =
                    "$ErrorActionPreference='Stop';" +
                    "Stop-Service -Name '" + ServiceName + "' -Force -ErrorAction SilentlyContinue;" +
                    "Restart-Service -Name 'Spooler' -Force -ErrorAction Stop;" +
                    "Start-Service -Name '" + ServiceName + "' -ErrorAction Stop;";
                string encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
                StartDetached(GetPowerShellPath(),
                    "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + encoded, true);
                AppendLog("Print service restart launched with administrator rights.");
                RefreshStatusesAsync();
            }
            catch (Exception ex)
            {
                AppendLog("Service restart launch error: " + ex.Message);
            }
        }

        private void CreateDiagnosticZip(object sender, EventArgs e)
        {
            RunPowerShellScript("Create Diagnostic ZIP", "Collect-CanonLbp1120-Diagnostics.ps1", 300000);
        }

        private void RunOfflineStressTests(object sender, EventArgs e)
        {
            RunPowerShellScript("Offline Stress Tests", "Test-CanonLbp1120-Stress.ps1", 300000);
        }

        private void OpenServiceLog(object sender, EventArgs e)
        {
            try
            {
                string logPath = Path.Combine(GetDataDirectory(), "service.log");
                if (!File.Exists(logPath))
                {
                    AppendLog("Service log has not been created yet: " + logPath);
                    return;
                }

                StartDetached("notepad.exe", Quote(logPath), false);
                AppendLog("Service log opened: " + logPath);
            }
            catch (Exception ex)
            {
                AppendLog("Service log open error: " + ex.Message);
            }
        }

        private void RunPowerShellScript(string title, string scriptName, int timeoutMilliseconds)
        {
            RunCapturedAction(title, delegate
            {
                string script = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, scriptName);
                if (!File.Exists(script)) throw new FileNotFoundException("File not found", script);
                return RunProcess(GetPowerShellPath(),
                    "-NoProfile -ExecutionPolicy Bypass -File " + Quote(script),
                    timeoutMilliseconds);
            });
        }

        private void RunCapturedAction(string title, Func<string> action)
        {
            SetButtonsEnabled(false);
            AppendLog("");
            AppendLog(">>> " + title);
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    string output = action();
                    AppendLog(output.Trim().Length == 0 ? "Command completed." : output.Trim());
                }
                catch (Exception ex)
                {
                    AppendLog("Error: " + ex.Message);
                }
                finally
                {
                    SetButtonsEnabled(true);
                    RefreshStatusesAsync();
                }
            });
        }

        private string RunProcess(string fileName, string arguments, int timeoutMilliseconds)
        {
            ProcessStartInfo start = new ProcessStartInfo();
            start.FileName = fileName;
            start.Arguments = arguments;
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.RedirectStandardOutput = true;
            start.RedirectStandardError = true;
            start.StandardOutputEncoding = Encoding.UTF8;
            start.StandardErrorEncoding = Encoding.UTF8;

            using (Process process = Process.Start(start))
            {
                StringBuilder output = new StringBuilder();
                Thread stdout = new Thread(delegate() { output.Append(process.StandardOutput.ReadToEnd()); });
                Thread stderr = new Thread(delegate() { output.Append(process.StandardError.ReadToEnd()); });
                stdout.Start();
                stderr.Start();

                if (!process.WaitForExit(timeoutMilliseconds))
                {
                    try { process.Kill(); } catch { }
                    throw new System.TimeoutException("The command did not finish before the timeout.");
                }

                stdout.Join(2000);
                stderr.Join(2000);
                string text = output.ToString();
                if (process.ExitCode != 0)
                {
                    throw new InvalidOperationException("Exit code " + process.ExitCode + "." +
                        (text.Trim().Length == 0 ? "" : Environment.NewLine + text.Trim()));
                }
                return text;
            }
        }

        private void StartDetached(string fileName, string arguments, bool elevate)
        {
            ProcessStartInfo start = new ProcessStartInfo();
            start.FileName = fileName;
            start.Arguments = arguments;
            start.UseShellExecute = true;
            if (elevate) start.Verb = "runas";
            Process.Start(start);
        }

        private void SetButtonsEnabled(bool enabled)
        {
            if (InvokeRequired)
            {
                BeginInvoke(new MethodInvoker(delegate { SetButtonsEnabled(enabled); }));
                return;
            }

            foreach (Button button in actionButtons) button.Enabled = enabled;
        }

        private void AppendLog(string text)
        {
            if (InvokeRequired)
            {
                BeginInvoke(new MethodInvoker(delegate { AppendLog(text); }));
                return;
            }

            logBox.AppendText("[" + DateTime.Now.ToString("HH:mm:ss") + "] " + text + Environment.NewLine);
        }

        private ManagementObject GetCanonPrinter()
        {
            string safe = PrinterName.Replace("\\", "\\\\").Replace("'", "''");
            using (ManagementObjectSearcher searcher =
                new ManagementObjectSearcher("SELECT * FROM Win32_Printer WHERE Name='" + safe + "'"))
            {
                foreach (ManagementObject printer in searcher.Get())
                {
                    return printer;
                }
            }
            return null;
        }

        private static string GetProperty(ManagementObject obj, string name)
        {
            try
            {
                object value = obj[name];
                return value == null ? "" : Convert.ToString(value);
            }
            catch { return ""; }
        }

        private static int GetIntProperty(ManagementObject obj, string name)
        {
            try
            {
                object value = obj[name];
                return value == null ? 0 : Convert.ToInt32(value);
            }
            catch { return 0; }
        }

        private static bool GetBoolProperty(ManagementObject obj, string name)
        {
            try
            {
                object value = obj[name];
                return value != null && Convert.ToBoolean(value);
            }
            catch { return false; }
        }

        private static Dictionary<string, string> ReadStateFile(string path)
        {
            Dictionary<string, string> values = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (string line in File.ReadAllLines(path, Encoding.UTF8))
            {
                int index = line.IndexOf('=');
                if (index <= 0) continue;
                values[line.Substring(0, index)] = line.Substring(index + 1);
            }
            return values;
        }

        private static string GetValue(Dictionary<string, string> values, string key)
        {
            string value;
            return values.TryGetValue(key, out value) ? value : "";
        }

        private static string DecodeB64(string value)
        {
            if (String.IsNullOrWhiteSpace(value)) return "";
            try { return Encoding.UTF8.GetString(Convert.FromBase64String(value)); }
            catch { return ""; }
        }

        private static string FormatUpdated(string value)
        {
            DateTime parsed;
            if (!DateTime.TryParse(value, out parsed)) return "";
            return "updated " + parsed.ToLocalTime().ToString("HH:mm:ss");
        }

        private static string TranslateState(string state)
        {
            if (String.Equals(state, "Idle", StringComparison.OrdinalIgnoreCase)) return "Idle";
            if (String.Equals(state, "WaitingForPrinter", StringComparison.OrdinalIgnoreCase)) return "Waiting for Printer";
            if (String.Equals(state, "RenderingAndSending", StringComparison.OrdinalIgnoreCase)) return "Printing";
            if (String.Equals(state, "QueueError", StringComparison.OrdinalIgnoreCase)) return "Queue Error";
            if (String.Equals(state, "Stopped", StringComparison.OrdinalIgnoreCase)) return "Stopped";
            return String.IsNullOrWhiteSpace(state) ? "Unknown" : state;
        }

        private static Color StateColor(string state)
        {
            if (String.Equals(state, "Idle", StringComparison.OrdinalIgnoreCase)) return GoodColor();
            if (String.Equals(state, "RenderingAndSending", StringComparison.OrdinalIgnoreCase)) return Color.FromArgb(32, 91, 180);
            if (String.Equals(state, "WaitingForPrinter", StringComparison.OrdinalIgnoreCase)) return WarnColor();
            if (String.Equals(state, "QueueError", StringComparison.OrdinalIgnoreCase)) return BadColor();
            if (String.Equals(state, "Stopped", StringComparison.OrdinalIgnoreCase)) return BadColor();
            return WarnColor();
        }

        private static string FirstUsefulLine(string output)
        {
            if (String.IsNullOrWhiteSpace(output)) return "";
            string[] lines = output.Replace("\r", "").Split('\n');
            foreach (string line in lines)
            {
                string trimmed = line.Trim();
                if (trimmed.Length > 0) return trimmed.Length > 120 ? trimmed.Substring(0, 120) + "..." : trimmed;
            }
            return "";
        }

        private static string GetBridgePath()
        {
            return Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "CanonLbp1120Bridge.exe");
        }

        private static string GetDataDirectory()
        {
            return Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                "Canon LBP-1120 Bridge");
        }

        private static string GetPowerShellPath()
        {
            string windir = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            string sysnative = Path.Combine(windir, @"Sysnative\WindowsPowerShell\v1.0\powershell.exe");
            if (File.Exists(sysnative)) return sysnative;
            return Path.Combine(windir, @"System32\WindowsPowerShell\v1.0\powershell.exe");
        }

        private static string Quote(string value)
        {
            return "\"" + value.Replace("\"", "\\\"") + "\"";
        }

        private static Color GoodColor() { return Color.FromArgb(35, 143, 84); }
        private static Color WarnColor() { return Color.FromArgb(194, 126, 0); }
        private static Color BadColor() { return Color.FromArgb(196, 57, 57); }

        private sealed class StatusCard
        {
            public readonly Panel Root;
            private readonly Panel marker;
            private readonly Label valueLabel;
            private readonly Label detailLabel;

            public StatusCard(string title)
            {
                Root = new Panel();
                Root.Dock = DockStyle.Fill;
                Root.Margin = new Padding(6);
                Root.BackColor = Color.White;

                marker = new Panel();
                marker.Dock = DockStyle.Left;
                marker.Width = 5;
                marker.BackColor = Color.FromArgb(115, 123, 138);
                Root.Controls.Add(marker);

                Label titleLabel = new Label();
                titleLabel.AutoSize = false;
                titleLabel.Text = title;
                titleLabel.Font = new Font("Segoe UI", 9.5f, FontStyle.Bold);
                titleLabel.ForeColor = Color.FromArgb(79, 88, 105);
                titleLabel.Location = new Point(16, 8);
                titleLabel.Size = new Size(310, 20);
                Root.Controls.Add(titleLabel);

                valueLabel = new Label();
                valueLabel.AutoSize = false;
                valueLabel.Text = "Checking...";
                valueLabel.Font = new Font("Segoe UI", 12f, FontStyle.Bold);
                valueLabel.ForeColor = Color.FromArgb(30, 34, 42);
                valueLabel.Location = new Point(16, 28);
                valueLabel.Size = new Size(310, 24);
                Root.Controls.Add(valueLabel);

                detailLabel = new Label();
                detailLabel.AutoSize = false;
                detailLabel.Text = "";
                detailLabel.Font = new Font("Segoe UI", 8.5f);
                detailLabel.ForeColor = Color.FromArgb(102, 112, 128);
                detailLabel.Location = new Point(16, 52);
                detailLabel.Size = new Size(330, 18);
                Root.Controls.Add(detailLabel);
            }

            public void Set(string value, string detail, Color color)
            {
                if (Root.InvokeRequired)
                {
                    Root.BeginInvoke(new MethodInvoker(delegate { Set(value, detail, color); }));
                    return;
                }

                marker.BackColor = color;
                valueLabel.Text = value ?? "";
                detailLabel.Text = detail ?? "";
            }
        }
    }
}
