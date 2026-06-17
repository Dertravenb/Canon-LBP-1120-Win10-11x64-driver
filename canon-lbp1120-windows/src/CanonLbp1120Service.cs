using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.ServiceProcess;
using System.Text;
using System.Threading;

namespace CanonLbp1120
{
    internal static class ServiceProgram
    {
        internal const string ServiceName = "CanonLbp1120Service";
        internal static bool DryRun;

        private static int Main(string[] args)
        {
            for (int index = 0; index < args.Length; index++)
            {
                if (String.Equals(args[index], "--dry-run", StringComparison.OrdinalIgnoreCase))
                {
                    DryRun = true;
                }
            }

            if (args.Length == 2 &&
                String.Equals(args[0], "--process-file", StringComparison.OrdinalIgnoreCase))
            {
                using (BridgeWorker worker = new BridgeWorker())
                {
                    return worker.ProcessStandaloneFile(args[1]) ? 0 : 1;
                }
            }

            if (args.Length == 1 &&
                String.Equals(args[0], "--process-queue-once", StringComparison.OrdinalIgnoreCase))
            {
                using (BridgeWorker worker = new BridgeWorker())
                {
                    return worker.ProcessQueueOnce();
                }
            }

            if (Environment.UserInteractive ||
                (args.Length > 0 &&
                 String.Equals(args[0], "--console", StringComparison.OrdinalIgnoreCase)))
            {
                using (BridgeWorker worker = new BridgeWorker())
                {
                    Console.CancelKeyPress += delegate(object sender, ConsoleCancelEventArgs eventArgs)
                    {
                        eventArgs.Cancel = true;
                        worker.Stop();
                    };
                    worker.RunConsole();
                }
                return 0;
            }

            ServiceBase.Run(new CanonLbp1120Service());
            return 0;
        }
    }

    internal sealed class CanonLbp1120Service : ServiceBase
    {
        private BridgeWorker _worker;

        public CanonLbp1120Service()
        {
            ServiceName = ServiceProgram.ServiceName;
            CanStop = true;
            CanShutdown = true;
            AutoLog = false;
        }

        protected override void OnStart(string[] args)
        {
            _worker = new BridgeWorker();
            _worker.Start();
        }

        protected override void OnStop()
        {
            if (_worker == null) return;
            _worker.Stop();
            _worker.Dispose();
            _worker = null;
        }

        protected override void OnShutdown()
        {
            OnStop();
            base.OnShutdown();
        }
    }

    internal sealed class BridgeWorker : IDisposable
    {
        private const string PrinterName = "Canon LASER SHOT LBP-1120";
        private const int PollMilliseconds = 1000;
        private const int DisconnectedRetryMilliseconds = 10000;
        private const int JobTimeoutMilliseconds = 24 * 60 * 60 * 1000;
        private const int JobStatusSpooling = 0x00000008;
        private const int JobStatusDeleting = 0x00000004;
        private const int JobStatusPaused = 0x00000001;

        private static readonly string DataDirectory = GetDataDirectory();
        private static readonly string JobsDirectory = Path.Combine(DataDirectory, "Jobs");
        internal static readonly string StateDirectory = Path.Combine(DataDirectory, "State");
        internal static readonly string ReceiptsDirectory = Path.Combine(DataDirectory, "Receipts");
        internal static readonly string QuarantineDirectory = Path.Combine(DataDirectory, "Quarantine");
        private static readonly string SettingsPath = Path.Combine(DataDirectory, "print-settings.state");
        private static readonly string LogPath = Path.Combine(DataDirectory, "service.log");
        private static readonly string HistoryPath = Path.Combine(DataDirectory, "job-history.tsv");
        private static readonly string ServiceStatusPath = Path.Combine(DataDirectory, "service-status.state");
        private static readonly string LegacyXpsPortPath = Path.Combine(DataDirectory, "LegacyXpsPort.xps");
        private static readonly string SpoolDirectory = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.System),
            "spool", "PRINTERS");
        private static readonly object LogLock = new object();

        private readonly ManualResetEvent _stopEvent = new ManualResetEvent(false);
        private readonly object _bridgeProcessLock = new object();
        private volatile bool _stopping;
        private Thread _workerThread;
        private Process _activeBridgeProcess;
        private DateTime _lastQueueErrorLog = DateTime.MinValue;
        private DateTime _lastPrinterUnavailableLog = DateTime.MinValue;
        private DateTime _nextPrinterProbeUtc = DateTime.MinValue;

        private static string GetDataDirectory()
        {
            string configured = Environment.GetEnvironmentVariable("CANON_LBP1120_DATA_DIR");
            if (!String.IsNullOrWhiteSpace(configured))
            {
                return configured;
            }
            return Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                "Canon LBP-1120 Bridge");
        }

        public void Start()
        {
            EnsureDataDirectories();
            WriteServiceStatus("Idle", 0, "Service started.");
            LogEvent("Canon LBP-1120 service 5.2.0 started; monitoring retained XPS jobs from the Windows print queue and legacy file-port jobs.",
                EventLogEntryType.Information, 1000);
            if (ServiceProgram.DryRun) Log("DRY RUN MODE: jobs are validated and removed without USB output.");
            _workerThread = new Thread(QueueLoop);
            _workerThread.IsBackground = true;
            _workerThread.Name = "Canon LBP-1120 Windows spool queue worker";
            _workerThread.Start();
        }

        public void RunConsole()
        {
            Start();
            _stopEvent.WaitOne();
        }

        public void Stop()
        {
            if (_stopping) return;
            _stopping = true;
            _stopEvent.Set();
            lock (_bridgeProcessLock)
            {
                try
                {
                    if (_activeBridgeProcess != null && !_activeBridgeProcess.HasExited)
                    {
                        _activeBridgeProcess.Kill();
                    }
                }
                catch { }
            }
            if (_workerThread != null) _workerThread.Join(5000);
            WriteServiceStatus("Stopped", 0, "Service stopped.");
            LogEvent("Canon LBP-1120 service stopped.", EventLogEntryType.Information, 1001);
        }

        public void Dispose()
        {
            Stop();
            _stopEvent.Dispose();
        }

        public bool ProcessStandaloneFile(string path)
        {
            EnsureDataDirectories();
            JobContext context = JobContext.ForStandalone(Path.GetFullPath(path));
            return ProcessJob(context);
        }

        public int ProcessQueueOnce()
        {
            EnsureDataDirectories();
            int before = CountWindowsQueueJobsSafe() + CountRetainedLegacyPortJobs();
            if (File.Exists(LegacyXpsPortPath)) before++;
            try { ProcessWindowsQueue(); }
            catch (Exception ex) { LogQueuePollingError("Windows queue polling", ex); }
            try { ProcessLegacyFilePort(); }
            catch (Exception ex) { LogQueuePollingError("Legacy file-port polling", ex); }
            int after = CountWindowsQueueJobsSafe() + CountRetainedLegacyPortJobs();
            if (File.Exists(LegacyXpsPortPath)) after++;
            Log("One-shot queue verification completed: before=" + before + ", after=" + after + ".");
            return after == 0 ? 0 : 2;
        }

        private void QueueLoop()
        {
            while (!_stopping)
            {
                try
                {
                    ProcessWindowsQueue();
                }
                catch (Exception ex)
                {
                    LogQueuePollingError("Windows queue polling", ex);
                }

                try
                {
                    ProcessLegacyFilePort();
                }
                catch (Exception ex)
                {
                    LogQueuePollingError("Legacy file-port polling", ex);
                }
                if (_stopEvent.WaitOne(PollMilliseconds)) return;
            }
        }

        private static int CountWindowsQueueJobsSafe()
        {
            try { return NativePrintQueue.GetJobs(PrinterName).Count; }
            catch { return 0; }
        }

        private void LogQueuePollingError(string source, Exception ex)
        {
            if ((DateTime.UtcNow - _lastQueueErrorLog).TotalMinutes >= 1)
            {
                WriteServiceStatus("QueueError", 0, source + ": " + ex.Message);
                LogEvent(source + " error: " + ex, EventLogEntryType.Error, 1301);
                _lastQueueErrorLog = DateTime.UtcNow;
            }
        }

        private void ProcessWindowsQueue()
        {
            List<PrinterJob> jobs = NativePrintQueue.GetJobs(PrinterName);
            jobs.Sort(delegate(PrinterJob left, PrinterJob right) { return left.Id.CompareTo(right.Id); });
            for (int index = 0; index < jobs.Count; index++)
            {
                if (_stopping) return;
                PrinterJob job = jobs[index];
                if ((job.Status & (JobStatusSpooling | JobStatusDeleting | JobStatusPaused)) != 0) continue;

                string spoolPath = Path.Combine(SpoolDirectory, job.Id.ToString("D5") + ".SPL");
                if (!File.Exists(spoolPath)) continue;

                FileInfo spool = new FileInfo(spoolPath);
                if (spool.Length == 0) continue;
                long stableTimestamp = job.SubmittedUtcTicks > 0
                    ? job.SubmittedUtcTicks : spool.LastWriteTimeUtc.Ticks;
                string baseName = "job-" + job.Id.ToString("D5") + "-" +
                    spool.Length + "-" + stableTimestamp;
                string localPath = Path.Combine(JobsDirectory, baseName + ".xps");
                string statePath = Path.Combine(StateDirectory, baseName + ".state");
                string receiptPath = Path.Combine(ReceiptsDirectory, baseName + ".receipt");
                string optionsPath = Path.Combine(JobsDirectory, baseName + ".options");
                JobContext context = new JobContext(job.Id, job.Document, job.TotalPages,
                    spool.Length, baseName, localPath, statePath, receiptPath, optionsPath);
                LoadPreviousState(context);

                if (String.Equals(context.PreviousState, "Quarantined", StringComparison.OrdinalIgnoreCase) ||
                    File.Exists(GetQuarantineMarkerPath(context)))
                {
                    DeleteQueueJob(job.Id);
                    continue;
                }

                if (File.Exists(receiptPath))
                {
                    if (DeleteQueueJob(job.Id))
                    {
                        WriteJobState(context, "Completed", "Confirmed receipt found; Windows job removed.", null);
                        TryDelete(localPath);
                        Log("Removed already confirmed Windows print job " + job.Id + " without reprinting.");
                    }
                    continue;
                }

                if (!File.Exists(localPath))
                {
                    if (!CopyCompletedSpoolFile(spoolPath, localPath)) continue;
                    SnapshotOptions(optionsPath);
                    context.Options = PrintOptions.Load(optionsPath);
                    context.Sha256 = ComputeSha256(localPath);
                    WriteJobState(context, "Captured", "Retained XPS job captured from Windows spooler.", null);
                    LogEvent("Captured Windows print job " + job.Id + ", SHA-256 " +
                        ShortHash(context.Sha256) + ".", EventLogEntryType.Information, 1100);
                }
                else
                {
                    if (!File.Exists(optionsPath)) SnapshotOptions(optionsPath);
                    context.Options = PrintOptions.Load(optionsPath);
                    context.Sha256 = ComputeSha256(localPath);
                }

                if (!ProcessJob(context)) continue;

                WriteReceipt(context);
                WriteJobState(context, "Confirmed", "CAPT/USB completion confirmed; receipt committed.", null);
                if (DeleteQueueJob(job.Id))
                {
                    WriteJobState(context, "Completed", "Windows print job removed after confirmed receipt.", null);
                    AppendHistory(context, "Completed", null);
                    TryDelete(localPath);
                    TryDelete(optionsPath);
                    LogEvent("Completed and removed Windows print job " + job.Id + ", SHA-256 " +
                        ShortHash(context.Sha256) + ".", EventLogEntryType.Information, 1101);
                }
                else
                {
                    WriteJobState(context, "Confirmed", "Receipt committed; waiting to remove Windows job.", null);
                    LogEvent("Printed Windows job " + job.Id +
                        ", but could not remove it yet; the receipt prevents duplicate printing.",
                        EventLogEntryType.Warning, 1201);
                }
            }
            CleanupOrphanedLocalJobs(jobs);
            CleanupOldRecords();
            if (jobs.Count == 0) WriteServiceStatus("Idle", 0, "No pending Windows print jobs.");
        }

        private void ProcessLegacyFilePort()
        {
            CaptureCompletedLegacyPortFile();
            ProcessRetainedLegacyPortJobs();
        }

        private static int CountRetainedLegacyPortJobs()
        {
            try { return Directory.GetFiles(JobsDirectory, "port-*.xps").Length; }
            catch { return 0; }
        }

        private static void CaptureCompletedLegacyPortFile()
        {
            if (!File.Exists(LegacyXpsPortPath)) return;

            FileInfo sourceInfo;
            try
            {
                sourceInfo = new FileInfo(LegacyXpsPortPath);
                if (sourceInfo.Length == 0) return;
                if ((DateTime.UtcNow - sourceInfo.LastWriteTimeUtc).TotalSeconds < 2) return;
            }
            catch
            {
                return;
            }

            Directory.CreateDirectory(JobsDirectory);
            string baseName = "port-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff") +
                "-" + sourceInfo.Length + "-" + Guid.NewGuid().ToString("N").Substring(0, 8);
            string destinationPath = Path.Combine(JobsDirectory, baseName + ".xps");
            string temporaryPath = destinationPath + ".tmp";

            try
            {
                using (FileStream source = new FileStream(
                    LegacyXpsPortPath, FileMode.Open, FileAccess.Read,
                    FileShare.None, 65536))
                using (FileStream destination = new FileStream(
                    temporaryPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
                {
                    source.CopyTo(destination, 65536);
                    destination.Flush(true);
                }

                File.Move(temporaryPath, destinationPath);
                TryDelete(LegacyXpsPortPath);
                string optionsPath = Path.Combine(JobsDirectory, baseName + ".options");
                SnapshotOptions(optionsPath);
                LogEvent("Captured legacy XPS file-port job " + baseName + ".",
                    EventLogEntryType.Information, 1102);
            }
            catch (IOException)
            {
                TryDelete(temporaryPath);
            }
            catch (UnauthorizedAccessException)
            {
                TryDelete(temporaryPath);
            }
        }

        private void ProcessRetainedLegacyPortJobs()
        {
            string[] localFiles;
            try
            {
                localFiles = Directory.GetFiles(JobsDirectory, "port-*.xps");
                Array.Sort(localFiles, StringComparer.OrdinalIgnoreCase);
            }
            catch
            {
                return;
            }

            for (int index = 0; index < localFiles.Length; index++)
            {
                if (_stopping) return;
                string localPath = localFiles[index];
                string baseName = Path.GetFileNameWithoutExtension(localPath);
                string optionsPath = Path.Combine(JobsDirectory, baseName + ".options");
                if (!File.Exists(optionsPath)) SnapshotOptions(optionsPath);

                FileInfo info;
                try { info = new FileInfo(localPath); }
                catch { continue; }

                JobContext context = new JobContext(0, "Legacy XPS file-port job", 0,
                    info.Length, baseName, localPath,
                    Path.Combine(StateDirectory, baseName + ".state"),
                    Path.Combine(ReceiptsDirectory, baseName + ".receipt"),
                    optionsPath);
                LoadPreviousState(context);

                if (String.Equals(context.PreviousState, "Quarantined", StringComparison.OrdinalIgnoreCase) ||
                    File.Exists(GetQuarantineMarkerPath(context)))
                {
                    TryDelete(localPath);
                    TryDelete(optionsPath);
                    continue;
                }

                if (File.Exists(context.ReceiptPath))
                {
                    WriteJobState(context, "Completed", "Confirmed receipt found; retained file-port job removed.", null);
                    TryDelete(localPath);
                    TryDelete(optionsPath);
                    continue;
                }

                context.Sha256 = ComputeSha256(localPath);
                if (!ProcessJob(context)) continue;

                WriteReceipt(context);
                WriteJobState(context, "Completed", "Legacy file-port job printed and removed.", null);
                AppendHistory(context, "Completed", null);
                TryDelete(localPath);
                TryDelete(optionsPath);
            }
        }

        private static void CleanupOrphanedLocalJobs(List<PrinterJob> jobs)
        {
            HashSet<int> activeIds = new HashSet<int>();
            for (int index = 0; index < jobs.Count; index++) activeIds.Add(jobs[index].Id);

            string[] localFiles = Directory.GetFiles(JobsDirectory, "job-*");
            for (int index = 0; index < localFiles.Length; index++)
            {
                string name = Path.GetFileName(localFiles[index]);
                int id;
                if (name.Length < 9 || !Int32.TryParse(name.Substring(4, 5), out id)) continue;
                if (activeIds.Contains(id)) continue;
                if ((DateTime.UtcNow - File.GetLastWriteTimeUtc(localFiles[index])).TotalMinutes < 5) continue;
                TryDelete(localFiles[index]);
            }
        }

        private static void CleanupOldRecords()
        {
            CleanupOldFiles(StateDirectory, "*.state", 30);
        }

        private static void CleanupOldFiles(string directory, string pattern, int ageDays)
        {
            try
            {
                string[] files = Directory.GetFiles(directory, pattern);
                for (int index = 0; index < files.Length; index++)
                {
                    if ((DateTime.UtcNow - File.GetLastWriteTimeUtc(files[index])).TotalDays > ageDays)
                    {
                        TryDelete(files[index]);
                    }
                }
            }
            catch { }
        }

        private static bool CopyCompletedSpoolFile(string sourcePath, string destinationPath)
        {
            string temporaryPath = destinationPath + ".tmp";
            try
            {
                using (FileStream source = new FileStream(
                    sourcePath, FileMode.Open, FileAccess.Read,
                    FileShare.ReadWrite | FileShare.Delete, 65536))
                using (FileStream destination = new FileStream(
                    temporaryPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
                {
                    source.CopyTo(destination, 65536);
                    destination.Flush(true);
                }
                File.Move(temporaryPath, destinationPath);
                return true;
            }
            catch (IOException)
            {
                TryDelete(temporaryPath);
                return false;
            }
            catch (UnauthorizedAccessException)
            {
                TryDelete(temporaryPath);
                return false;
            }
        }

        private bool ProcessJob(JobContext context)
        {
            try
            {
                if (_stopping) return false;
                if (context.NextRetryUtc > DateTime.UtcNow) return false;
                if (!IsDryRun() && DateTime.UtcNow < _nextPrinterProbeUtc) return false;
                if (!IsUsbPrinterAvailable())
                {
                    _nextPrinterProbeUtc = DateTime.UtcNow.AddMilliseconds(DisconnectedRetryMilliseconds);
                    WriteJobState(context, "WaitingForPrinter",
                        "Canon LBP-1120 USB printer is not connected.", null);
                    WriteServiceStatus("WaitingForPrinter", context.JobId,
                        "Pending job retained until the USB printer is connected.");
                    if ((DateTime.UtcNow - _lastPrinterUnavailableLog).TotalMinutes >= 1)
                    {
                        LogEvent("Windows print jobs retained: Canon LBP-1120 USB printer is not connected.",
                            EventLogEntryType.Warning, 1200);
                        _lastPrinterUnavailableLog = DateTime.UtcNow;
                    }
                    return false;
                }

                _nextPrinterProbeUtc = DateTime.MinValue;
                using (FileStream engineLock = TryAcquirePrintEngine())
                {
                    if (engineLock == null)
                    {
                        WriteJobState(context, "WaitingForPrintEngine",
                            "Another Canon LBP-1120 print operation is active.", null);
                        return false;
                    }
                    WriteJobState(context, "RenderingAndSending", "Rendering XPS and sending one CAPT/USB session.", null);
                    WriteServiceStatus("RenderingAndSending", context.JobId, "Rendering and sending current job.");
                    RunBridgeXps(context);
                    WriteJobState(context, "PrinterConfirmed", "Printer confirmed CAPT job completion.", null);
                    WriteServiceStatus("Idle", 0, "Last job confirmed by printer.");
                    Log("CAPT/USB print completed for Windows job " + context.JobId + ".");
                    return true;
                }
            }
            catch (Exception ex)
            {
                FailureCategory failure = ClassifyFailure(ex.Message);
                context.RetryCount++;
                context.NextRetryUtc = DateTime.UtcNow.AddSeconds(
                    Math.Min(300, 10 * Math.Pow(2, Math.Min(5, context.RetryCount - 1))));
                if (failure.QuarantineEligible && context.RetryCount >= context.Options.MaxRetries)
                {
                    QuarantineJob(context, ex.Message);
                    return false;
                }
                WriteJobState(context, failure.State, "Print failed; retained for retry.", ex.Message);
                WriteServiceStatus(failure.State, context.JobId, ex.Message);
                LogEvent("Print job " + context.JobId + " failed (" + failure.Label +
                    ") and remains in the Windows queue for retry: " + ex,
                    EventLogEntryType.Error, failure.EventId);
                return false;
            }
        }

        private static FailureCategory ClassifyFailure(string message)
        {
            string text = (message ?? "").ToLowerInvariant();
            if (text.Contains("paper") || text.Contains("cover") || text.Contains("toner"))
                return new FailureCategory("WaitingForPaper", "paper/cover/toner", 1202, false);
            if (text.Contains("usb") || text.Contains("win32 error") || text.Contains("access denied"))
                return new FailureCategory("UsbError", "USB transport", 1302, false);
            if (text.Contains("xps") || text.Contains("invalid") || text.Contains("document sequence") ||
                text.Contains("contains no pages") || text.Contains("page range") || text.Contains("selected page"))
                return new FailureCategory("DocumentError", "document/XPS", 1304, true);
            if (text.Contains("capt") || text.Contains("printer") || text.Contains("job_end") ||
                text.Contains("completed-page") || text.Contains("raster"))
                return new FailureCategory("CaptProtocolError", "CAPT protocol", 1303, false);
            return new FailureCategory("FailedRetrying", "unclassified", 1300, false);
        }

        private void RunBridgeXps(JobContext context)
        {
            string xpsPath = context.LocalPath;
            string bridge = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "CanonLbp1120Bridge.exe");
            bool dryRun = IsDryRun();
            ProcessStartInfo start = new ProcessStartInfo();
            start.FileName = bridge;
            start.Arguments = dryRun
                ? "validatexps " + Quote(xpsPath) + " " + Quote(context.OptionsPath)
                : "printxps " + Quote(xpsPath) + " " + Quote("vid_04a9&pid_262b") + " " +
                    Quote(context.OptionsPath);
            start.WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory;
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.RedirectStandardOutput = true;
            start.RedirectStandardError = true;
            Log((dryRun ? "Validating" : "Starting direct one-session XPS-to-USB job") + ": " + xpsPath);

            Process process = Process.Start(start);
            lock (_bridgeProcessLock)
            {
                _activeBridgeProcess = process;
            }
            try
            {
                StringBuilder error = new StringBuilder();
                process.OutputDataReceived += delegate(object sender, DataReceivedEventArgs args)
                {
                    if (args.Data != null) Log("CAPT: " + args.Data);
                };
                process.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs args)
                {
                    if (args.Data != null) error.AppendLine(args.Data);
                };
                process.BeginOutputReadLine();
                process.BeginErrorReadLine();
                if (!process.WaitForExit(JobTimeoutMilliseconds))
                {
                    try { process.Kill(); } catch { }
                    throw new System.TimeoutException(
                        "The CAPT bridge did not finish the job within 24 hours and was stopped.");
                }
                process.WaitForExit();
                if (process.ExitCode != 0)
                {
                    throw new InvalidOperationException(error.ToString().Trim());
                }
            }
            finally
            {
                lock (_bridgeProcessLock)
                {
                    if (Object.ReferenceEquals(_activeBridgeProcess, process))
                    {
                        _activeBridgeProcess = null;
                    }
                }
                process.Dispose();
            }
        }

        private static bool IsUsbPrinterAvailable()
        {
            if (IsDryRun())
            {
                return true;
            }

            try
            {
                string bridge = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "CanonLbp1120Bridge.exe");
                ProcessStartInfo start = new ProcessStartInfo();
                start.FileName = bridge;
                start.Arguments = "devices";
                start.WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory;
                start.UseShellExecute = false;
                start.CreateNoWindow = true;
                start.RedirectStandardOutput = true;
                start.RedirectStandardError = true;
                using (Process process = Process.Start(start))
                {
                    string output = process.StandardOutput.ReadToEnd();
                    process.StandardError.ReadToEnd();
                    process.WaitForExit();
                    return output.IndexOf("vid_04a9&pid_262b", StringComparison.OrdinalIgnoreCase) >= 0;
                }
            }
            catch (Exception ex)
            {
                Log("USB availability check failed: " + ex.Message);
                return false;
            }
        }

        private static bool IsDryRun()
        {
            return ServiceProgram.DryRun ||
                String.Equals(Environment.GetEnvironmentVariable("CANON_LBP1120_DRY_RUN"), "1",
                    StringComparison.Ordinal);
        }

        private static bool DeleteQueueJob(int jobId)
        {
            if (String.Equals(Environment.GetEnvironmentVariable("CANON_LBP1120_TEST_DELETE_FAIL"), "1",
                StringComparison.Ordinal))
            {
                return false;
            }
            return NativePrintQueue.DeleteJob(PrinterName, jobId);
        }

        private static string Quote(string value)
        {
            return "\"" + value.Replace("\"", "\\\"") + "\"";
        }

        private static void EnsureDataDirectories()
        {
            Directory.CreateDirectory(JobsDirectory);
            Directory.CreateDirectory(StateDirectory);
            Directory.CreateDirectory(ReceiptsDirectory);
            Directory.CreateDirectory(QuarantineDirectory);
            if (!File.Exists(SettingsPath)) new PrintOptions().Save(SettingsPath);
        }

        private static FileStream TryAcquirePrintEngine()
        {
            try
            {
                return new FileStream(Path.Combine(DataDirectory, "print-engine.lock"),
                    FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        private static void SnapshotOptions(string destinationPath)
        {
            try { PrintOptions.Load(SettingsPath).Save(destinationPath); }
            catch { new PrintOptions().Save(destinationPath); }
        }

        private static void LoadPreviousState(JobContext context)
        {
            try
            {
                if (!File.Exists(context.StatePath)) return;
                Dictionary<string, string> values = ReadValues(context.StatePath);
                if (values.ContainsKey("State")) context.PreviousState = values["State"];
                int retryCount;
                if (values.ContainsKey("RetryCount") && Int32.TryParse(values["RetryCount"], out retryCount))
                    context.RetryCount = retryCount;
                DateTime nextRetry;
                if (values.ContainsKey("NextRetryUtc") &&
                    DateTime.TryParse(values["NextRetryUtc"], null,
                        System.Globalization.DateTimeStyles.RoundtripKind, out nextRetry))
                    context.NextRetryUtc = nextRetry;
            }
            catch { }
        }

        private static Dictionary<string, string> ReadValues(string path)
        {
            Dictionary<string, string> values = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (string line in File.ReadAllLines(path))
            {
                int separator = line.IndexOf('=');
                if (separator > 0) values[line.Substring(0, separator)] = line.Substring(separator + 1);
            }
            return values;
        }

        private static void QuarantineJob(JobContext context, string error)
        {
            try
            {
                WriteJobState(context, "Quarantined", "Automatic retries exhausted; job moved to quarantine.", error);
                AppendHistory(context, "Quarantined", error);
                string quarantinedXps = Path.Combine(QuarantineDirectory, context.BaseName + ".xps");
                string quarantinedOptions = Path.Combine(QuarantineDirectory, context.BaseName + ".options");
                TryDelete(quarantinedXps);
                TryDelete(quarantinedOptions);
                if (File.Exists(context.LocalPath)) File.Move(context.LocalPath, quarantinedXps);
                if (File.Exists(context.OptionsPath)) File.Move(context.OptionsPath, quarantinedOptions);
                AtomicWrite(GetQuarantineMarkerPath(context),
                    "Version=1" + Environment.NewLine + "JobId=" + context.JobId + Environment.NewLine +
                    "QuarantinedUtc=" + DateTime.UtcNow.ToString("o") + Environment.NewLine);
                DeleteQueueJob(context.JobId);
                LogEvent("Windows print job " + context.JobId +
                    " moved to quarantine after " + context.RetryCount + " failed attempt(s).",
                    EventLogEntryType.Error, 1305);
            }
            catch (Exception quarantineError)
            {
                LogEvent("Could not quarantine Windows print job " + context.JobId + ": " + quarantineError,
                    EventLogEntryType.Error, 1306);
            }
        }

        private static string GetQuarantineMarkerPath(JobContext context)
        {
            return Path.Combine(QuarantineDirectory, context.BaseName + ".quarantined");
        }

        private static string ComputeSha256(string path)
        {
            using (SHA256 algorithm = SHA256.Create())
            using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                byte[] hash = algorithm.ComputeHash(stream);
                StringBuilder text = new StringBuilder(hash.Length * 2);
                for (int index = 0; index < hash.Length; index++) text.Append(hash[index].ToString("x2"));
                return text.ToString();
            }
        }

        private static string ShortHash(string hash)
        {
            if (String.IsNullOrEmpty(hash)) return "unknown";
            return hash.Substring(0, Math.Min(12, hash.Length));
        }

        private static string Encode(string value)
        {
            return Convert.ToBase64String(Encoding.UTF8.GetBytes(value ?? ""));
        }

        private static void WriteJobState(JobContext context, string state, string message, string error)
        {
            try
            {
                if (String.IsNullOrEmpty(context.Sha256) && File.Exists(context.LocalPath))
                {
                    context.Sha256 = ComputeSha256(context.LocalPath);
                }
                string[] lines = new string[] {
                    "Version=1",
                    "JobId=" + context.JobId,
                    "DocumentB64=" + Encode(context.Document),
                    "TotalPages=" + context.TotalPages,
                    "Size=" + context.Size,
                    "Sha256=" + (context.Sha256 ?? ""),
                    "Profile=" + context.Options.Profile,
                    "PageRange=" + context.Options.PageRange,
                    "Copies=" + context.Options.Copies,
                    "Duplex=" + context.Options.Duplex,
                    "RetryCount=" + context.RetryCount,
                    "NextRetryUtc=" + (context.NextRetryUtc == DateTime.MinValue ? "" : context.NextRetryUtc.ToString("o")),
                    "State=" + state,
                    "MessageB64=" + Encode(message),
                    "ErrorB64=" + Encode(error),
                    "UpdatedUtc=" + DateTime.UtcNow.ToString("o")
                };
                AtomicWrite(context.StatePath, String.Join(Environment.NewLine, lines) + Environment.NewLine);
            }
            catch (Exception ex)
            {
                Log("Could not write job state for " + context.JobId + ": " + ex.Message);
            }
        }

        private static void WriteReceipt(JobContext context)
        {
            string[] lines = new string[] {
                "Version=1",
                "JobId=" + context.JobId,
                "Sha256=" + (context.Sha256 ?? ""),
                "ConfirmedUtc=" + DateTime.UtcNow.ToString("o")
            };
            AtomicWrite(context.ReceiptPath, String.Join(Environment.NewLine, lines) + Environment.NewLine);
        }

        private static void WriteServiceStatus(string state, int jobId, string message)
        {
            try
            {
                string[] lines = new string[] {
                    "Version=1",
                    "State=" + state,
                    "JobId=" + jobId,
                    "MessageB64=" + Encode(message),
                    "UpdatedUtc=" + DateTime.UtcNow.ToString("o")
                };
                AtomicWrite(ServiceStatusPath, String.Join(Environment.NewLine, lines) + Environment.NewLine);
            }
            catch { }
        }

        private static void AppendHistory(JobContext context, string state, string error)
        {
            try
            {
                string line = DateTime.UtcNow.ToString("o") + "\t" + context.JobId + "\t" +
                    state + "\t" + (context.Sha256 ?? "") + "\t" + context.TotalPages + "\t" +
                    context.Size + "\t" + Encode(context.Document) + "\t" + Encode(error) + "\t" +
                    context.BaseName + "\t" + context.Options.Profile + "\t" + context.Options.PageRange + "\t" +
                    context.Options.Copies + "\t" + context.Options.Duplex + "\t" + context.RetryCount +
                    Environment.NewLine;
                File.AppendAllText(HistoryPath, line, Encoding.UTF8);
            }
            catch (Exception ex)
            {
                Log("Could not append job history: " + ex.Message);
            }
        }

        private static void AtomicWrite(string path, string content)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            string temporary = path + ".tmp-" + Guid.NewGuid().ToString("N");
            byte[] bytes = new UTF8Encoding(false).GetBytes(content);
            using (FileStream stream = new FileStream(
                temporary, FileMode.Create, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            {
                stream.Write(bytes, 0, bytes.Length);
                stream.Flush(true);
            }
            if (File.Exists(path))
            {
                string backup = path + ".bak";
                try
                {
                    File.Replace(temporary, path, backup, true);
                    TryDelete(backup);
                    return;
                }
                catch { TryDelete(backup); }
                TryDelete(path);
            }
            if (File.Exists(path))
            {
                File.Copy(temporary, path, true);
                TryDelete(temporary);
                return;
            }
            File.Move(temporary, path);
        }

        private static void LogEvent(string message, EventLogEntryType type, int eventId)
        {
            Log(message);
            try
            {
                EventLog.WriteEntry(ServiceProgram.ServiceName, message, type, eventId);
            }
            catch { }
        }

        private static void Log(string message)
        {
            if (String.IsNullOrWhiteSpace(message)) return;
            lock (LogLock)
            {
                try
                {
                    Directory.CreateDirectory(DataDirectory);
                    File.AppendAllText(LogPath,
                        DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + message + Environment.NewLine);
                }
                catch { }
            }
        }

        private static void TryDelete(string path)
        {
            try { File.Delete(path); } catch { }
        }
    }

    internal sealed class PrinterJob
    {
        public int Id;
        public int Status;
        public string Document;
        public int TotalPages;
        public long SubmittedUtcTicks;
    }

    internal sealed class FailureCategory
    {
        public string State;
        public string Label;
        public int EventId;
        public bool QuarantineEligible;

        public FailureCategory(string state, string label, int eventId, bool quarantineEligible)
        {
            State = state;
            Label = label;
            EventId = eventId;
            QuarantineEligible = quarantineEligible;
        }
    }

    internal sealed class JobContext
    {
        public int JobId;
        public string Document;
        public int TotalPages;
        public long Size;
        public string BaseName;
        public string LocalPath;
        public string StatePath;
        public string ReceiptPath;
        public string OptionsPath;
        public string Sha256;
        public PrintOptions Options;
        public int RetryCount;
        public DateTime NextRetryUtc;
        public string PreviousState;

        public JobContext(int jobId, string document, int totalPages, long size,
            string baseName, string localPath, string statePath, string receiptPath, string optionsPath)
        {
            JobId = jobId;
            Document = document ?? "Windows document";
            TotalPages = totalPages;
            Size = size;
            BaseName = baseName;
            LocalPath = localPath;
            StatePath = statePath;
            ReceiptPath = receiptPath;
            OptionsPath = optionsPath;
            Options = PrintOptions.Load(optionsPath);
        }

        public static JobContext ForStandalone(string path)
        {
            FileInfo info = new FileInfo(path);
            string baseName = "standalone-" + Guid.NewGuid().ToString("N");
            return new JobContext(0, info.Name, 0, info.Length, baseName, path,
                Path.Combine(BridgeWorker.StateDirectory, baseName + ".state"),
                Path.Combine(BridgeWorker.ReceiptsDirectory, baseName + ".receipt"),
                Path.Combine(BridgeWorker.StateDirectory, baseName + ".options"));
        }
    }

    internal static class NativePrintQueue
    {
        private const int JobControlDelete = 5;
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct JobInfo1
        {
            public int JobId;
            public IntPtr PrinterName;
            public IntPtr MachineName;
            public IntPtr UserName;
            public IntPtr Document;
            public IntPtr DataType;
            public IntPtr StatusText;
            public int Status;
            public int Priority;
            public int Position;
            public int TotalPages;
            public int PagesPrinted;
            public SystemTime Submitted;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SystemTime
        {
            public ushort Year;
            public ushort Month;
            public ushort DayOfWeek;
            public ushort Day;
            public ushort Hour;
            public ushort Minute;
            public ushort Second;
            public ushort Milliseconds;
        }

        [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool OpenPrinter(string printerName, out IntPtr printer, IntPtr defaults);

        [DllImport("winspool.drv", SetLastError = true)]
        private static extern bool ClosePrinter(IntPtr printer);

        [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool EnumJobs(
            IntPtr printer, int firstJob, int numberOfJobs, int level,
            IntPtr buffer, int bufferSize, out int bytesNeeded, out int jobsReturned);

        [DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetJob(
            IntPtr printer, int jobId, int level, IntPtr job, int command);

        public static List<PrinterJob> GetJobs(string printerName)
        {
            IntPtr printer;
            if (!OpenPrinter(printerName, out printer, IntPtr.Zero))
            {
                throw new InvalidOperationException("Cannot open Windows printer queue. Win32 error: " +
                    Marshal.GetLastWin32Error());
            }

            try
            {
                int bytesNeeded;
                int jobsReturned;
                EnumJobs(printer, 0, 999, 1, IntPtr.Zero, 0, out bytesNeeded, out jobsReturned);
                if (bytesNeeded == 0) return new List<PrinterJob>();

                IntPtr buffer = Marshal.AllocHGlobal(bytesNeeded);
                try
                {
                    if (!EnumJobs(printer, 0, 999, 1, buffer, bytesNeeded, out bytesNeeded, out jobsReturned))
                    {
                        throw new InvalidOperationException("Cannot enumerate Windows print jobs. Win32 error: " +
                            Marshal.GetLastWin32Error());
                    }

                    List<PrinterJob> result = new List<PrinterJob>();
                    int size = Marshal.SizeOf(typeof(JobInfo1));
                    for (int index = 0; index < jobsReturned; index++)
                    {
                        JobInfo1 native = (JobInfo1)Marshal.PtrToStructure(
                            IntPtr.Add(buffer, index * size), typeof(JobInfo1));
                        PrinterJob job = new PrinterJob();
                        job.Id = native.JobId;
                        job.Status = native.Status;
                        job.Document = native.Document == IntPtr.Zero
                            ? "Windows document"
                            : Marshal.PtrToStringUni(native.Document);
                        job.TotalPages = native.TotalPages;
                        job.SubmittedUtcTicks = GetSubmittedUtcTicks(native.Submitted);
                        result.Add(job);
                    }
                    return result;
                }
                finally
                {
                    Marshal.FreeHGlobal(buffer);
                }
            }
            finally
            {
                ClosePrinter(printer);
            }
        }

        public static bool DeleteJob(string printerName, int jobId)
        {
            IntPtr printer;
            if (!OpenPrinter(printerName, out printer, IntPtr.Zero)) return false;
            try
            {
                return SetJob(printer, jobId, 0, IntPtr.Zero, JobControlDelete);
            }
            finally
            {
                ClosePrinter(printer);
            }
        }

        private static long GetSubmittedUtcTicks(SystemTime submitted)
        {
            try
            {
                if (submitted.Year == 0) return 0;
                return new DateTime(submitted.Year, submitted.Month, submitted.Day,
                    submitted.Hour, submitted.Minute, submitted.Second, submitted.Milliseconds,
                    DateTimeKind.Utc).Ticks;
            }
            catch { return 0; }
        }
    }
}
