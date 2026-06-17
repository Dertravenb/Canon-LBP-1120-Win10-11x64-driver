/*
 * Canon LASER SHOT LBP-1120 Windows x64 print bridge.
 *
 * CAPT compression and protocol flow build on the public LBP-1120 CAPT
 * implementations credited in the project documentation.
 */

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace CanonLbp1120
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                if (args.Length == 0 || IsHelp(args[0]))
                {
                    PrintHelp();
                    return 0;
                }

                string command = args[0].ToLowerInvariant();
                if (command == "devices")
                {
                    PrintDevices();
                    return 0;
                }

                if (command == "status")
                {
                    string deviceMatch = args.Length >= 2 ? args[1] : "vid_04a9&pid_262b";
                    IList<string> devices = UsbPrinterDevice.Enumerate();
                    string path = FindDevice(devices, deviceMatch);
                    if (path == null)
                    {
                        Console.WriteLine("Canon LBP-1120 USB printer not found.");
                        PrintDevices();
                        return 1;
                    }

                    Console.WriteLine("Opening USB printer: {0}", path);
                    using (UsbPrinterDevice device = new UsbPrinterDevice(path))
                    {
                        CaptProtocol protocol = new CaptProtocol(device);
                        protocol.ProbeStatus();
                    }
                    return 0;
                }

                if (command == "reset")
                {
                    string deviceMatch = args.Length >= 2 ? args[1] : "vid_04a9&pid_262b";
                    IList<string> devices = UsbPrinterDevice.Enumerate();
                    string path = FindDevice(devices, deviceMatch);
                    if (path == null)
                    {
                        throw new InvalidOperationException("Canon LBP-1120 USB printer not found.");
                    }

                    Console.WriteLine("Opening USB printer: {0}", path);
                    using (UsbPrinterDevice device = new UsbPrinterDevice(path))
                    {
                        device.SoftReset(5000);
                    }
                    Console.WriteLine("USB printer soft reset completed.");
                    return 0;
                }

                if (command == "selftest")
                {
                    RunSelfTest();
                    return 0;
                }

                if (command == "convert" && args.Length == 3)
                {
                    PageBitmap page = PageBitmap.Load(args[1]);
                    IList<byte[]> packets = CaptEncoder.Encode(page);
                    WritePacketFile(args[2], packets);
                    Console.WriteLine("CAPT packet file written: {0}", Path.GetFullPath(args[2]));
                    PrintPacketSummary(packets);
                    return 0;
                }

                if (command == "convertthreshold" && args.Length == 4)
                {
                    int threshold = Int32.Parse(args[2]);
                    PageBitmap page = PageBitmap.Load(args[1], 1, threshold);
                    IList<byte[]> packets = CaptEncoder.Encode(page);
                    WritePacketFile(args[3], packets);
                    Console.WriteLine("CAPT packet file written: {0}", Path.GetFullPath(args[3]));
                    PrintPacketSummary(packets);
                    return 0;
                }

                if (command == "validatexps" && args.Length >= 2)
                {
                    XpsDirectRenderer.Validate(args[1], LoadOptions(args, 2));
                    Console.WriteLine("Direct XPS validation completed.");
                    return 0;
                }

                if (command == "previewxps" && args.Length >= 3)
                {
                    int pages = XpsDirectRenderer.Preview(args[1], args[2], LoadOptions(args, 3));
                    Console.WriteLine("Preview completed: {0} page(s).", pages);
                    return 0;
                }

                if (command == "printxps" && args.Length >= 2)
                {
                    string deviceMatch = args.Length >= 3 ? args[2] : "vid_04a9&pid_262b";
                    IList<string> devices = UsbPrinterDevice.Enumerate();
                    string path = FindDevice(devices, deviceMatch);
                    if (path == null)
                    {
                        throw new InvalidOperationException(
                            "Canon USB printer was not found. Connect and power on the printer, then run: devices");
                    }

                    Console.WriteLine("Opening direct XPS USB printer: {0}", path);
                    using (UsbPrinterDevice device = new UsbPrinterDevice(path))
                    {
                        CaptProtocol protocol = new CaptProtocol(device);
                        XpsDirectRenderer.Print(args[1], protocol, LoadOptions(args, 3));
                    }
                    Console.WriteLine("Direct XPS print job completed.");
                    return 0;
                }

                if (command == "print" && args.Length >= 2)
                {
                    string deviceMatch = args.Length >= 3 ? args[2] : "vid_04a9&pid_262b";
                    IList<byte[]> packets = CreateTransportSafePackets(args[1]);
                    PrintPacketSummary(packets);

                    IList<string> devices = UsbPrinterDevice.Enumerate();
                    string path = FindDevice(devices, deviceMatch);
                    if (path == null)
                    {
                        throw new InvalidOperationException(
                            "Canon USB printer was not found. Connect and power on the printer, then run: devices");
                    }

                    Console.WriteLine("Opening USB printer: {0}", path);
                    using (UsbPrinterDevice device = new UsbPrinterDevice(path))
                    {
                        CaptProtocol protocol = new CaptProtocol(device);
                        protocol.PrintPage(packets);
                    }

                    Console.WriteLine("Print data sent.");
                    return 0;
                }

                if (command == "printcapt" && args.Length >= 2)
                {
                    string deviceMatch = args.Length >= 3 ? args[2] : "vid_04a9&pid_262b";
                    IList<byte[]> packets = ReadPacketFile(args[1]);
                    PrintPacketSummary(packets);

                    IList<string> devices = UsbPrinterDevice.Enumerate();
                    string path = FindDevice(devices, deviceMatch);
                    if (path == null)
                    {
                        throw new InvalidOperationException(
                            "Canon USB printer was not found. Connect and power on the printer, then run: devices");
                    }

                    Console.WriteLine("Opening USB printer: {0}", path);
                    using (UsbPrinterDevice device = new UsbPrinterDevice(path))
                    {
                        CaptProtocol protocol = new CaptProtocol(device);
                        protocol.PrintPage(packets);
                    }

                    Console.WriteLine("Raw CAPT print data sent.");
                    return 0;
                }

                if (command == "printcaptflow" && args.Length >= 2)
                {
                    string deviceMatch = args.Length >= 3 ? args[2] : "vid_04a9&pid_262b";
                    IList<byte[]> packets = ReadPacketFile(args[1]);
                    PrintPacketSummary(packets);

                    IList<string> devices = UsbPrinterDevice.Enumerate();
                    string path = FindDevice(devices, deviceMatch);
                    if (path == null)
                    {
                        throw new InvalidOperationException(
                            "Canon USB printer was not found. Connect and power on the printer, then run: devices");
                    }

                    Console.WriteLine("Opening flow-controlled USB printer: {0}", path);
                    using (UsbPrinterDevice device = new UsbPrinterDevice(path))
                    {
                        CaptProtocol protocol = new CaptProtocol(device);
                        protocol.PrintPage(packets);
                    }

                    Console.WriteLine("Flow-controlled raw CAPT print data sent.");
                    return 0;
                }

                if (command == "printcaptjob" && args.Length >= 2)
                {
                    string deviceMatch = args.Length >= 3 ? args[2] : "vid_04a9&pid_262b";
                    byte[] pageSetup;
                    IList<byte[]> packets = ReadCaptFilterJob(args[1], out pageSetup);
                    PrintPacketSummary(packets);

                    IList<string> devices = UsbPrinterDevice.Enumerate();
                    string path = FindDevice(devices, deviceMatch);
                    if (path == null)
                    {
                        throw new InvalidOperationException(
                            "Canon USB printer was not found. Connect and power on the printer, then run: devices");
                    }

                    Console.WriteLine("Opening flow-controlled USB printer: {0}", path);
                    using (UsbPrinterDevice device = new UsbPrinterDevice(path))
                    {
                        CaptProtocol protocol = new CaptProtocol(device);
                        protocol.PrintPage(packets, pageSetup);
                    }

                    Console.WriteLine("Flow-controlled captfilter job sent.");
                    return 0;
                }

                Console.Error.WriteLine("Invalid arguments.");
                PrintHelp();
                return 2;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("ERROR: {0}", ex.Message);
                return 1;
            }
        }

        private static bool IsHelp(string value)
        {
            return value == "-h" || value == "--help" || value == "/?";
        }

        private static void PrintHelp()
        {
            Console.WriteLine("Canon LASER SHOT LBP-1120 Windows x64 CAPT bridge 5.2.0");
            Console.WriteLine();
            Console.WriteLine("Usage:");
            Console.WriteLine("  CanonLbp1120Bridge.exe devices");
            Console.WriteLine("  CanonLbp1120Bridge.exe status [device-path-match]");
            Console.WriteLine("  CanonLbp1120Bridge.exe reset [device-path-match]");
            Console.WriteLine("  CanonLbp1120Bridge.exe selftest");
            Console.WriteLine("  CanonLbp1120Bridge.exe convert <input.pbm|png|jpg|bmp> <output.capt>");
            Console.WriteLine("  CanonLbp1120Bridge.exe convertthreshold <input.png|jpg|bmp> <0..255> <output.capt>");
            Console.WriteLine("  CanonLbp1120Bridge.exe validatexps <input.xps|oxps> [options-file]");
            Console.WriteLine("  CanonLbp1120Bridge.exe previewxps <input.xps|oxps> <output-directory> [options-file]");
            Console.WriteLine("  CanonLbp1120Bridge.exe printxps <input.xps|oxps> [device-path-match] [options-file]");
            Console.WriteLine("  CanonLbp1120Bridge.exe print <input.pbm|png|jpg|bmp> [device-path-match]");
            Console.WriteLine("  CanonLbp1120Bridge.exe printcapt <input.capt> [device-path-match]");
            Console.WriteLine("  CanonLbp1120Bridge.exe printcaptflow <input.capt> [device-path-match]");
            Console.WriteLine("  CanonLbp1120Bridge.exe printcaptjob <captfilter-output> [device-path-match]");
            Console.WriteLine();
            Console.WriteLine("The printer must be Canon LASER SHOT LBP-1120 (USB VID_04A9&PID_262B).");
        }

        private static void PrintDevices()
        {
            IList<string> devices = UsbPrinterDevice.Enumerate();
            if (devices.Count == 0)
            {
                Console.WriteLine("No connected USB printer-class devices found.");
                return;
            }

            for (int i = 0; i < devices.Count; i++)
            {
                Console.WriteLine("[{0}] {1}", i, devices[i]);
            }
        }

        private static PrintOptions LoadOptions(string[] args, int index)
        {
            return args.Length > index ? PrintOptions.Load(args[index]) : new PrintOptions();
        }

        private static string FindDevice(IList<string> devices, string match)
        {
            for (int i = 0; i < devices.Count; i++)
            {
                if (devices[i].IndexOf(match, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    return devices[i];
                }
            }
            return null;
        }

        private static void RunSelfTest()
        {
            PageBitmap page = PageBitmap.CreateTestPage();
            IList<byte[]> packets = CaptEncoder.Encode(page);
            if (packets.Count == 0 || packets[packets.Count - 1][packets[packets.Count - 1].Length - 1] != 0x42)
            {
                throw new InvalidOperationException("CAPT encoder self-test failed.");
            }
            Console.WriteLine("Basic SCoA test:");
            PrintPacketSummary(packets);

            PageBitmap coveragePage = PageBitmap.CreateCoverageTestPage();
            IList<byte[]> coveragePackets = CaptEncoder.Encode(coveragePage);
            Console.WriteLine("Full printable-area SCoA test:");
            PrintPacketSummary(coveragePackets);

            PageBitmap fitCoveragePage = PageBitmap.CreateFitCoverageTestPage();
            IList<byte[]> fitCoveragePackets = CaptEncoder.Encode(fitCoveragePage);
            Console.WriteLine("Complete source-frame fit test:");
            PrintPacketSummary(fitCoveragePackets);

            CaptProtocol.ValidateA4PageSetup(CaptProtocol.CreateA4PageSetup());
            Console.WriteLine(
                "Self-test passed: 600 dpi A4 geometry, all source edges, bottom printable row, " +
                "and lossless SCoA verified.");
        }

        private static void WritePacketFile(string path, IList<byte[]> packets)
        {
            using (FileStream stream = File.Create(path))
            {
                for (int i = 0; i < packets.Count; i++)
                {
                    stream.Write(packets[i], 0, packets[i].Length);
                }
            }
        }

        private static IList<byte[]> ReadPacketFile(string path)
        {
            byte[] data = File.ReadAllBytes(path);
            List<byte[]> packets = new List<byte[]>();
            int offset = 0;
            while (offset < data.Length)
            {
                if (data.Length - offset < 4 || data[offset] != 0xa0 || data[offset + 1] != 0xc0)
                {
                    throw new InvalidDataException("Invalid CAPT packet header at byte " + offset + ".");
                }
                int length = data[offset + 2] | (data[offset + 3] << 8);
                if (length < 4 || offset + length > data.Length)
                {
                    throw new InvalidDataException("Invalid CAPT packet size at byte " + offset + ".");
                }
                byte[] packet = new byte[length];
                Buffer.BlockCopy(data, offset, packet, 0, length);
                packets.Add(packet);
                offset += length;
            }
            return packets;
        }

        private static IList<byte[]> ReadCaptFilterJob(string path, out byte[] pageSetup)
        {
            byte[] data = File.ReadAllBytes(path);
            List<byte[]> packets = new List<byte[]>();
            pageSetup = null;
            int offset = 0;
            while (offset < data.Length)
            {
                if (data.Length - offset < 4)
                {
                    throw new InvalidDataException("Incomplete captfilter record at byte " + offset + ".");
                }
                int length = data[offset + 2] | (data[offset + 3] << 8);
                if (length < 4 || offset + length > data.Length)
                {
                    throw new InvalidDataException("Invalid captfilter record size at byte " + offset + ".");
                }
                if (data[offset] == 0xa0 && data[offset + 1] == 0xd0)
                {
                    pageSetup = new byte[length - 4];
                    Buffer.BlockCopy(data, offset + 4, pageSetup, 0, pageSetup.Length);
                }
                else if (data[offset] == 0xa0 && data[offset + 1] == 0xc0)
                {
                    byte[] packet = new byte[length];
                    Buffer.BlockCopy(data, offset, packet, 0, length);
                    packets.Add(packet);
                }
                offset += length;
            }
            if (pageSetup == null || packets.Count == 0)
            {
                throw new InvalidDataException("The captfilter job has no page setup or raster data.");
            }
            return packets;
        }

        private static void PrintPacketSummary(IList<byte[]> packets)
        {
            long total = 0;
            for (int i = 0; i < packets.Count; i++)
            {
                total += packets[i].Length;
            }
            Console.WriteLine("Encoded {0} CAPT packet(s), {1} bytes.", packets.Count, total);
        }

        private static IList<byte[]> CreateTransportSafePackets(string path)
        {
            PageBitmap page = PageBitmap.Load(path, 1);
            IList<byte[]> packets = CaptEncoder.Encode(page);
            Console.WriteLine(
                "Transfer profile: native 600 dpi, lossless optimized SCoA ({0} bytes).",
                PacketBytes(packets));
            return packets;
        }

        private static long PacketBytes(IList<byte[]> packets)
        {
            long total = 0;
            for (int i = 0; i < packets.Count; i++)
            {
                total += packets[i].Length;
            }
            return total;
        }
    }

    internal sealed class PageBitmap
    {
        public const int WidthPixels = 4736;
        public const int HeightPixels = 6968;
        public const int PrintableHeightPixels = 6778;
        public const int BytesPerLine = 592;
        public const int LeftMarginPixels = 112;
        public const int TopMarginPixels = 120;
        public const int PaperWidthPixels = 4960;
        public const int PaperHeightPixels = 7015;
        private static readonly byte[,] Bayer8 = new byte[,] {
            {  0, 48, 12, 60,  3, 51, 15, 63 },
            { 32, 16, 44, 28, 35, 19, 47, 31 },
            {  8, 56,  4, 52, 11, 59,  7, 55 },
            { 40, 24, 36, 20, 43, 27, 39, 23 },
            {  2, 50, 14, 62,  1, 49, 13, 61 },
            { 34, 18, 46, 30, 33, 17, 45, 29 },
            { 10, 58,  6, 54,  9, 57,  5, 53 },
            { 42, 26, 38, 22, 41, 25, 37, 21 }
        };

        public byte[] Data { get; private set; }

        private PageBitmap(byte[] data)
        {
            Data = data;
        }

        public static PageBitmap Load(string path)
        {
            return Load(path, 1);
        }

        public static PageBitmap Load(string path, int blockSize)
        {
            return Load(path, blockSize, 200);
        }

        public static PageBitmap Load(string path, int blockSize, int textThreshold)
        {
            string extension = Path.GetExtension(path).ToLowerInvariant();
            if (extension == ".pbm")
            {
                return LoadPbm(path);
            }
            if (extension == ".png" || extension == ".jpg" || extension == ".jpeg" || extension == ".bmp")
            {
                return LoadImage(path, blockSize, textThreshold);
            }
            throw new NotSupportedException("Supported input formats: PBM P4, PNG, JPG, BMP.");
        }

        public static PageBitmap FromImage(Image source)
        {
            return FitImage(source, new PrintOptions());
        }

        public static PageBitmap FromImage(Image source, PrintOptions options)
        {
            return FitImage(source, options ?? new PrintOptions());
        }

        public byte[] GetLine(int row)
        {
            byte[] line = new byte[BytesPerLine + 4];
            if (row >= 0 && row < HeightPixels)
            {
                Buffer.BlockCopy(Data, row * BytesPerLine, line, 0, BytesPerLine);
            }
            return line;
        }

        public static PageBitmap CreateTestPage()
        {
            byte[] data = new byte[BytesPerLine * HeightPixels];
            for (int y = 300; y < 900; y++)
            {
                for (int x = 300; x < 1600; x++)
                {
                    SetBlack(data, x, y);
                }
            }
            for (int y = 320; y < 880; y++)
            {
                for (int x = 320; x < 1580; x++)
                {
                    SetWhite(data, x, y);
                }
            }
            return new PageBitmap(data);
        }

        public static PageBitmap CreateCoverageTestPage()
        {
            byte[] data = new byte[BytesPerLine * HeightPixels];
            for (int x = 0; x < WidthPixels; x++)
            {
                SetBlack(data, x, 0);
                SetBlack(data, x, PrintableHeightPixels - 1);
            }
            for (int y = 0; y < PrintableHeightPixels; y++)
            {
                SetBlack(data, 0, y);
                SetBlack(data, WidthPixels - 1, y);
            }
            return new PageBitmap(data);
        }

        public static PageBitmap CreateFitCoverageTestPage()
        {
            using (Bitmap source = new Bitmap(496, 702, PixelFormat.Format24bppRgb))
            {
                using (Graphics graphics = Graphics.FromImage(source))
                using (Pen border = new Pen(Color.Black, 4))
                {
                    graphics.Clear(Color.White);
                    graphics.DrawRectangle(border, 2, 2, source.Width - 5, source.Height - 5);
                }
                PageBitmap page = FitImage(source, new PrintOptions());
                page.ValidateSourceFrameCoverage();
                return page;
            }
        }

        public void ValidatePrintableBounds()
        {
            int firstPaddingByte = PrintableHeightPixels * BytesPerLine;
            for (int index = firstPaddingByte; index < Data.Length; index++)
            {
                if (Data[index] != 0)
                {
                    int row = index / BytesPerLine;
                    throw new InvalidDataException(
                        "Raster contains content below the LBP-1120 printable area at row " + row + ".");
                }
            }
        }

        public void ValidateSourceFrameCoverage()
        {
            const int edgeBand = 200;
            if (!HasBlackInRows(0, edgeBand) ||
                !HasBlackInRows(PrintableHeightPixels - edgeBand, PrintableHeightPixels) ||
                !HasBlackInColumns(0, edgeBand) ||
                !HasBlackInColumns(WidthPixels - edgeBand, WidthPixels))
            {
                throw new InvalidDataException("The fitted page lost one or more source-frame edges.");
            }
        }

        private bool HasBlackInRows(int start, int end)
        {
            start = Math.Max(0, start);
            end = Math.Min(PrintableHeightPixels, end);
            for (int row = start; row < end; row++)
            {
                int offset = row * BytesPerLine;
                for (int column = 0; column < BytesPerLine; column++)
                {
                    if (Data[offset + column] != 0) return true;
                }
            }
            return false;
        }

        private bool HasBlackInColumns(int start, int end)
        {
            start = Math.Max(0, start);
            end = Math.Min(WidthPixels, end);
            for (int row = 0; row < PrintableHeightPixels; row++)
            {
                int offset = row * BytesPerLine;
                for (int column = start; column < end; column++)
                {
                    if ((Data[offset + column / 8] & (0x80 >> (column & 7))) != 0) return true;
                }
            }
            return false;
        }

        private static PageBitmap LoadPbm(string path)
        {
            using (FileStream stream = File.OpenRead(path))
            {
                string magic = ReadToken(stream);
                int width = Int32.Parse(ReadToken(stream));
                int height = Int32.Parse(ReadToken(stream));
                if (magic != "P4")
                {
                    throw new InvalidDataException("Only binary PBM (P4) is supported.");
                }
                if (width <= 0 || height <= 0)
                {
                    throw new InvalidDataException("Invalid PBM dimensions.");
                }

                int sourceStride = (width + 7) / 8;
                byte[] output = new byte[BytesPerLine * HeightPixels];
                byte[] sourceLine = new byte[sourceStride];
                int rows = Math.Min(height, HeightPixels);
                int bytes = Math.Min(sourceStride, BytesPerLine);
                for (int y = 0; y < rows; y++)
                {
                    ReadExact(stream, sourceLine, sourceStride);
                    Buffer.BlockCopy(sourceLine, 0, output, y * BytesPerLine, bytes);
                }
                return new PageBitmap(output);
            }
        }

        private static PageBitmap LoadImage(string path, int blockSize, int textThreshold)
        {
            using (Image source = Image.FromFile(path))
            {
                PrintOptions options = new PrintOptions();
                options.Threshold = textThreshold;
                return FitImage(source, options);
            }
        }

        private static PageBitmap FitImage(Image source, PrintOptions options)
        {
            using (Bitmap canvas = new Bitmap(WidthPixels, HeightPixels, PixelFormat.Format24bppRgb))
            {
                canvas.SetResolution(600, 600);
                using (Graphics graphics = Graphics.FromImage(canvas))
                {
                    graphics.Clear(Color.White);
                    graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    graphics.SmoothingMode = SmoothingMode.HighQuality;

                    double scale = Math.Min(
                        (double)WidthPixels / source.Width,
                        (double)PrintableHeightPixels / source.Height);
                    int width = Math.Max(1, (int)Math.Round(source.Width * scale));
                    int height = Math.Max(1, (int)Math.Round(source.Height * scale));
                    int x = (WidthPixels - width) / 2;
                    int y = (PrintableHeightPixels - height) / 2;
                    graphics.DrawImage(source, new Rectangle(x, y, width, height));
                }

                return FromBitmap(canvas, options);
            }
        }

        private static PageBitmap FromBitmap(Bitmap bitmap, PrintOptions options)
        {
            int blockSize = 1;
            int textThreshold = options.Threshold;
            textThreshold = Math.Max(0, Math.Min(255, textThreshold));
            byte[] output = new byte[BytesPerLine * HeightPixels];
            Rectangle rectangle = new Rectangle(0, 0, bitmap.Width, bitmap.Height);
            BitmapData locked = bitmap.LockBits(rectangle, ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            try
            {
                int stride = Math.Abs(locked.Stride);
                bool textMode = String.Equals(options.Profile, "Text", StringComparison.OrdinalIgnoreCase) ||
                    String.Equals(options.Profile, "Drawing", StringComparison.OrdinalIgnoreCase) ||
                    (!String.Equals(options.Profile, "Photo", StringComparison.OrdinalIgnoreCase) &&
                     IsTextLike(locked, bitmap.Width, bitmap.Height, stride));
                Console.WriteLine(textMode
                    ? "Raster mode: 600 dpi crisp text/line art, threshold {0}, brightness {1}, contrast {2}."
                    : "Raster mode: 600 dpi grayscale halftone, brightness {1}, contrast {2}.",
                    textThreshold, options.Brightness, options.Contrast);
                byte[][] rows = new byte[blockSize][];
                for (int i = 0; i < rows.Length; i++)
                {
                    rows[i] = new byte[stride];
                }
                for (int y = 0; y < HeightPixels; y += blockSize)
                {
                    int actualRows = Math.Min(blockSize, HeightPixels - y);
                    for (int rowIndex = 0; rowIndex < actualRows; rowIndex++)
                    {
                        IntPtr rowPointer = IntPtr.Add(locked.Scan0, (y + rowIndex) * locked.Stride);
                        Marshal.Copy(rowPointer, rows[rowIndex], 0, stride);
                    }
                    for (int x = 0; x < WidthPixels; x += blockSize)
                    {
                        int actualColumns = Math.Min(blockSize, WidthPixels - x);
                        int luminance = 0;
                        for (int rowIndex = 0; rowIndex < actualRows; rowIndex++)
                        {
                            for (int column = 0; column < actualColumns; column++)
                            {
                                luminance += AdjustLuminance(
                                    Luminance(rows[rowIndex], x + column), options.Brightness, options.Contrast);
                            }
                        }
                        luminance /= actualRows * actualColumns;
                        int threshold = Bayer8[(y / blockSize) & 7, (x / blockSize) & 7] * 4 + 2;
                        if (textMode ? luminance < textThreshold : luminance < threshold)
                        {
                            SetBlackBlock(output, x, y, actualColumns, actualRows);
                        }
                    }
                }
            }
            finally
            {
                bitmap.UnlockBits(locked);
            }
            return new PageBitmap(output);
        }

        public void SavePng(string path)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            using (Bitmap bitmap = new Bitmap(PaperWidthPixels, PaperHeightPixels, PixelFormat.Format1bppIndexed))
            {
                ColorPalette palette = bitmap.Palette;
                palette.Entries[0] = Color.White;
                palette.Entries[1] = Color.Black;
                bitmap.Palette = palette;
                Rectangle rectangle = new Rectangle(0, 0, bitmap.Width, bitmap.Height);
                BitmapData locked = bitmap.LockBits(rectangle, ImageLockMode.WriteOnly, PixelFormat.Format1bppIndexed);
                try
                {
                    byte[] row = new byte[locked.Stride];
                    int targetOffset = LeftMarginPixels / 8;
                    for (int y = 0; y < PrintableHeightPixels; y++)
                    {
                        Array.Clear(row, 0, row.Length);
                        Buffer.BlockCopy(Data, y * BytesPerLine, row, targetOffset, BytesPerLine);
                        Marshal.Copy(row, 0, IntPtr.Add(locked.Scan0, (y + TopMarginPixels) * locked.Stride), row.Length);
                    }
                }
                finally
                {
                    bitmap.UnlockBits(locked);
                }
                bitmap.SetResolution(600, 600);
                bitmap.Save(path, ImageFormat.Png);
            }
        }

        private static int AdjustLuminance(int luminance, int brightness, int contrast)
        {
            double value = luminance + brightness * 2.55;
            double contrastValue = contrast * 2.55;
            double factor = (259.0 * (contrastValue + 255.0)) / (255.0 * (259.0 - contrastValue));
            value = factor * (value - 128.0) + 128.0;
            return Math.Max(0, Math.Min(255, (int)Math.Round(value)));
        }

        private static void SetBlackBlock(byte[] data, int x, int y, int width, int height)
        {
            for (int row = 0; row < height; row++)
            {
                for (int column = 0; column < width; column++)
                {
                    SetBlack(data, x + column, y + row);
                }
            }
        }

        private static bool IsTextLike(BitmapData locked, int width, int height, int stride)
        {
            byte[] row = new byte[stride];
            long samples = 0;
            long graySamples = 0;
            for (int y = 0; y < height; y += 4)
            {
                IntPtr rowPointer = IntPtr.Add(locked.Scan0, y * locked.Stride);
                Marshal.Copy(rowPointer, row, 0, stride);
                for (int x = 0; x < width; x += 4)
                {
                    int luminance = Luminance(row, x);
                    if (luminance >= 16 && luminance < 245)
                    {
                        graySamples++;
                    }
                    samples++;
                }
            }
            return samples == 0 || graySamples * 100 < samples * 8;
        }

        private static int Luminance(byte[] row, int x)
        {
            int offset = x * 3;
            return (row[offset + 2] * 299 + row[offset + 1] * 587 + row[offset] * 114) / 1000;
        }

        private static string ReadToken(Stream stream)
        {
            StringBuilder token = new StringBuilder();
            bool inComment = false;
            while (true)
            {
                int value = stream.ReadByte();
                if (value < 0)
                {
                    break;
                }
                char character = (char)value;
                if (inComment)
                {
                    if (character == '\n' || character == '\r')
                    {
                        inComment = false;
                    }
                    continue;
                }
                if (character == '#' && token.Length == 0)
                {
                    inComment = true;
                    continue;
                }
                if (Char.IsWhiteSpace(character))
                {
                    if (token.Length > 0)
                    {
                        break;
                    }
                    continue;
                }
                token.Append(character);
            }
            if (token.Length == 0)
            {
                throw new EndOfStreamException("Unexpected end of PBM header.");
            }
            return token.ToString();
        }

        private static void ReadExact(Stream stream, byte[] buffer, int count)
        {
            int offset = 0;
            while (offset < count)
            {
                int read = stream.Read(buffer, offset, count - offset);
                if (read <= 0)
                {
                    throw new EndOfStreamException("Unexpected end of PBM bitmap.");
                }
                offset += read;
            }
        }

        private static void SetBlack(byte[] data, int x, int y)
        {
            int index = y * BytesPerLine + x / 8;
            data[index] = (byte)(data[index] | (byte)(0x80 >> (x & 7)));
        }

        private static void SetWhite(byte[] data, int x, int y)
        {
            int index = y * BytesPerLine + x / 8;
            data[index] = (byte)(data[index] & (byte)~(0x80 >> (x & 7)));
        }
    }

    internal static class CaptEncoder
    {
        // The XP CAPT driver uses roughly 32 KiB raster records. Matching that
        // profile avoids hundreds of artificial packet boundaries on dense pages.
        private const int MaximumPacketLength = 32760;
        private const int Infinity = 0x3fffffff;
        private const byte Nop = 1;
        private const byte CopyLong = 2;
        private const byte CopyThenRaw = 3;
        private const byte CopyThenRepeat = 4;
        private const byte RepeatLong = 5;
        private const byte RepeatThenRaw = 6;
        private const byte RepeatThenRawLong = 7;
        private const byte RawLong = 8;

        private struct EncodingChoice
        {
            public byte Kind;
            public int First;
            public int Second;

            public EncodingChoice(byte kind, int first, int second)
            {
                Kind = kind;
                First = first;
                Second = second;
            }
        }

        private struct RangeNode
        {
            public int Value;
            public int Position;

            public RangeNode(int value, int position)
            {
                Value = value;
                Position = position;
            }
        }

        public static IList<byte[]> Encode(PageBitmap page)
        {
            page.ValidatePrintableBounds();
            List<byte[]> packets = new List<byte[]>();
            List<byte> packet = NewPacket();
            byte[] previous = new byte[PageBitmap.BytesPerLine];

            for (int line = 0; line < PageBitmap.HeightPixels; line++)
            {
                byte[] currentWithSentinel = page.GetLine(line);
                byte[] current = new byte[PageBitmap.BytesPerLine];
                Buffer.BlockCopy(currentWithSentinel, 0, current, 0, current.Length);
                List<byte> encodedLine = EncodeLine(
                    current, previous, line > 0, line == PageBitmap.HeightPixels - 1);
                if (packet.Count + encodedLine.Count > MaximumPacketLength && packet.Count > 4)
                {
                    packets.Add(FinishPacket(packet));
                    packet = NewPacket();
                }
                packet.AddRange(encodedLine);
                previous = current;
            }

            packets.Add(FinishPacket(packet));
            Verify(page, packets);
            return packets;
        }

        private static List<byte> NewPacket()
        {
            List<byte> packet = new List<byte>(MaximumPacketLength);
            packet.Add(0xa0);
            packet.Add(0xc0);
            packet.Add(0x00);
            packet.Add(0x00);
            return packet;
        }

        private static byte[] FinishPacket(List<byte> packet)
        {
            if (packet.Count > 65535)
            {
                throw new InvalidOperationException("Encoded CAPT packet exceeds 65535 bytes.");
            }
            packet[2] = (byte)(packet.Count & 0xff);
            packet[3] = (byte)((packet.Count >> 8) & 0xff);
            return packet.ToArray();
        }

        private static List<byte> EncodeLine(
            byte[] current, byte[] previous, bool allowCopy, bool last)
        {
            int width = PageBitmap.BytesPerLine;
            int[] cost = new int[width + 1];
            EncodingChoice[] choices = new EncodingChoice[width + 1];
            int[] copyRuns = new int[width];
            int[] repeatRuns = new int[width];
            int treeSize = 1;
            while (treeSize < width + 1)
            {
                treeSize <<= 1;
            }
            RangeNode[] costTree = new RangeNode[treeSize * 2];
            RangeNode[] rawTree = new RangeNode[treeSize * 2];
            for (int i = 0; i < cost.Length; i++)
            {
                cost[i] = Infinity;
            }
            for (int i = 0; i < costTree.Length; i++)
            {
                costTree[i] = new RangeNode(Infinity, -1);
                rawTree[i] = new RangeNode(Infinity, -1);
            }
            for (int position = width - 1; position >= 0; position--)
            {
                if (allowCopy && current[position] == previous[position])
                {
                    copyRuns[position] = 1 +
                        (position + 1 < width ? copyRuns[position + 1] : 0);
                }
                repeatRuns[position] = 1;
                if (position + 1 < width && current[position] == current[position + 1])
                {
                    repeatRuns[position] += repeatRuns[position + 1];
                }
            }

            cost[width] = 0;
            UpdateTrees(costTree, rawTree, treeSize, width, 0);

            for (int position = width - 1; position >= 0; position--)
            {
                int copyRun = copyRuns[position];
                int repeatRun = repeatRuns[position];

                if (copyRun == width - position)
                {
                    SetBetter(cost, choices, position, 1, new EncodingChoice(Nop, 0, 0));
                }

                for (int count = 8; count <= Math.Min(248, copyRun); count += 8)
                {
                    SetBetter(
                        cost, choices, position, 1 + cost[position + count],
                        new EncodingChoice(CopyLong, count, 0));
                }

                for (int copyCount = 0; copyCount <= Math.Min(7, copyRun); copyCount++)
                {
                    int afterCopy = position + copyCount;
                    int maximumRaw = Math.Min(7, width - afterCopy);
                    for (int rawCount = 1; rawCount <= maximumRaw; rawCount++)
                    {
                        SetBetter(
                            cost, choices, position,
                            1 + rawCount + cost[afterCopy + rawCount],
                            new EncodingChoice(CopyThenRaw, copyCount, rawCount));
                    }
                    if (afterCopy < width)
                    {
                        int run = repeatRuns[afterCopy];
                        for (int count = 2; count <= Math.Min(7, run); count++)
                        {
                            SetBetter(
                                cost, choices, position, 2 + cost[afterCopy + count],
                                new EncodingChoice(CopyThenRepeat, copyCount, count));
                        }
                    }
                }

                int repeatLimit = Math.Min(255, repeatRun);
                RangeNode node = QueryTree(
                    costTree, treeSize, position + 8, Math.Min(width, position + repeatLimit));
                if (node.Position >= 0)
                {
                    SetBetter(
                        cost, choices, position, 3 + node.Value,
                        new EncodingChoice(RepeatLong, node.Position - position, 0));
                }
                for (int rawCount = 1; rawCount <= 3; rawCount++)
                {
                    node = QueryTree(
                        costTree, treeSize, position + 8 + rawCount,
                        Math.Min(width, position + repeatLimit + rawCount));
                    if (node.Position >= 0)
                    {
                        SetBetter(
                            cost, choices, position, 3 + rawCount + node.Value,
                            new EncodingChoice(
                                RepeatThenRawLong, node.Position - position - rawCount, rawCount));
                    }
                }

                for (int repeatCount = 2; repeatCount <= Math.Min(7, repeatRun); repeatCount++)
                {
                    int maximumRaw = Math.Min(7, width - position - repeatCount);
                    for (int rawCount = 1; rawCount <= maximumRaw; rawCount++)
                    {
                        SetBetter(
                            cost, choices, position,
                            2 + rawCount + cost[position + repeatCount + rawCount],
                            new EncodingChoice(RepeatThenRaw, repeatCount, rawCount));
                    }
                }

                node = QueryTree(
                    rawTree, treeSize, position + 8, Math.Min(width, position + 255));
                if (node.Position >= 0)
                {
                    int count = node.Position - position;
                    SetBetter(
                        cost, choices, position, 2 - position + node.Value,
                        new EncodingChoice(RawLong, count, 0));
                }
                UpdateTrees(costTree, rawTree, treeSize, position, cost[position]);
            }

            List<byte> output = new List<byte>(cost[0] + (last ? 1 : 0));
            int cursor = 0;
            while (cursor < width)
            {
                EncodingChoice choice = choices[cursor];
                if (choice.Kind == Nop)
                {
                    output.Add(0x41);
                    cursor = width;
                }
                else if (choice.Kind == CopyLong)
                {
                    output.Add((byte)(0x80 | (choice.First >> 3)));
                    cursor += choice.First;
                }
                else if (choice.Kind == CopyThenRaw)
                {
                    output.Add((byte)((choice.Second << 3) | choice.First));
                    cursor += choice.First;
                    AddBytes(output, current, cursor, choice.Second);
                    cursor += choice.Second;
                }
                else if (choice.Kind == CopyThenRepeat)
                {
                    output.Add((byte)(0x40 | (choice.Second << 3) | choice.First));
                    cursor += choice.First;
                    output.Add(current[cursor]);
                    cursor += choice.Second;
                }
                else if (choice.Kind == RepeatLong)
                {
                    output.Add((byte)(0xa0 | (choice.First >> 3)));
                    output.Add((byte)(0x80 | ((choice.First & 7) << 3)));
                    output.Add(current[cursor]);
                    cursor += choice.First;
                }
                else if (choice.Kind == RepeatThenRaw)
                {
                    output.Add((byte)(0xc0 | (choice.First << 3) | choice.Second));
                    output.Add(current[cursor]);
                    cursor += choice.First;
                    AddBytes(output, current, cursor, choice.Second);
                    cursor += choice.Second;
                }
                else if (choice.Kind == RepeatThenRawLong)
                {
                    output.Add((byte)(0xa0 | (choice.First >> 3)));
                    output.Add((byte)(((choice.First & 7) << 3) | choice.Second));
                    output.Add(current[cursor]);
                    cursor += choice.First;
                    AddBytes(output, current, cursor, choice.Second);
                    cursor += choice.Second;
                }
                else if (choice.Kind == RawLong)
                {
                    output.Add((byte)(0xa0 | (choice.First >> 3)));
                    output.Add((byte)(0xc0 | ((choice.First & 7) << 3)));
                    AddBytes(output, current, cursor, choice.First);
                    cursor += choice.First;
                }
                else
                {
                    throw new InvalidOperationException("SCoA optimizer could not encode a raster line.");
                }
            }
            if (last)
            {
                output.Add(0x42);
            }
            return output;
        }

        private static void AddBytes(List<byte> output, byte[] source, int offset, int count)
        {
            for (int i = 0; i < count; i++)
            {
                output.Add(source[offset + i]);
            }
        }

        private static void SetBetter(
            int[] cost, EncodingChoice[] choices, int position, int candidate, EncodingChoice choice)
        {
            if (candidate < cost[position])
            {
                cost[position] = candidate;
                choices[position] = choice;
            }
        }

        private static void UpdateTrees(
            RangeNode[] costTree, RangeNode[] rawTree, int treeSize, int position, int cost)
        {
            int node = treeSize + position;
            costTree[node] = new RangeNode(cost, position);
            rawTree[node] = new RangeNode(cost + position, position);
            node >>= 1;
            while (node > 0)
            {
                costTree[node] = Minimum(costTree[node << 1], costTree[(node << 1) | 1]);
                rawTree[node] = Minimum(rawTree[node << 1], rawTree[(node << 1) | 1]);
                node >>= 1;
            }
        }

        private static RangeNode QueryTree(
            RangeNode[] tree, int treeSize, int left, int right)
        {
            if (left > right)
            {
                return new RangeNode(Infinity, -1);
            }
            left += treeSize;
            right += treeSize + 1;
            RangeNode result = new RangeNode(Infinity, -1);
            while (left < right)
            {
                if ((left & 1) != 0)
                {
                    result = Minimum(result, tree[left]);
                    left++;
                }
                if ((right & 1) != 0)
                {
                    right--;
                    result = Minimum(result, tree[right]);
                }
                left >>= 1;
                right >>= 1;
            }
            return result;
        }

        private static RangeNode Minimum(RangeNode left, RangeNode right)
        {
            if (left.Value < right.Value ||
                (left.Value == right.Value && left.Position <= right.Position))
            {
                return left;
            }
            return right;
        }

        public static void Verify(PageBitmap page, IList<byte[]> packets)
        {
            List<byte> payload = new List<byte>();
            for (int packetIndex = 0; packetIndex < packets.Count; packetIndex++)
            {
                byte[] packet = packets[packetIndex];
                if (packet.Length < 4 || packet[0] != 0xa0 || packet[1] != 0xc0 ||
                    (packet[2] | (packet[3] << 8)) != packet.Length)
                {
                    throw new InvalidDataException("Invalid CAPT raster packet in encoder verification.");
                }
                for (int i = 4; i < packet.Length; i++)
                {
                    payload.Add(packet[i]);
                }
            }

            int width = PageBitmap.BytesPerLine;
            byte[] previous = new byte[width];
            byte[] current = new byte[width];
            int row = 0;
            int position = 0;
            int index = 0;
            bool eop = false;
            while (index < payload.Count)
            {
                int command = payload[index++];
                if (command == 0x40)
                {
                    if (position != 0)
                    {
                        throw new InvalidDataException("SCoA EOL occurred inside a raster line.");
                    }
                    continue;
                }
                if (command == 0x41)
                {
                    CopyPrevious(previous, current, ref position, width - position);
                }
                else if (command == 0x42)
                {
                    if (position != 0)
                    {
                        throw new InvalidDataException("SCoA EOP occurred inside a raster line.");
                    }
                    eop = true;
                    break;
                }
                else if (command >= 0x80 && command <= 0x9f)
                {
                    CopyPrevious(previous, current, ref position, (command & 0x1f) * 8);
                }
                else if (command < 0x40)
                {
                    int rawCount = command >> 3;
                    int copyCount = command & 7;
                    if (rawCount == 0)
                    {
                        throw new InvalidDataException("Unsupported SCoA extend command.");
                    }
                    CopyPrevious(previous, current, ref position, copyCount);
                    CopyRaw(payload, ref index, current, ref position, rawCount);
                }
                else if (command < 0x80)
                {
                    int repeatCount = (command >> 3) & 7;
                    int copyCount = command & 7;
                    CopyPrevious(previous, current, ref position, copyCount);
                    RepeatRaw(payload, ref index, current, ref position, repeatCount);
                }
                else if (command < 0xc0)
                {
                    int second = ReadPayloadByte(payload, ref index);
                    int count = ((command & 0x1f) << 3) | ((second >> 3) & 7);
                    int low = second & 7;
                    int group = second & 0xc0;
                    if (low == 0 && group == 0x80)
                    {
                        RepeatRaw(payload, ref index, current, ref position, count);
                    }
                    else if (low == 0 && group == 0xc0)
                    {
                        CopyRaw(payload, ref index, current, ref position, count);
                    }
                    else if (group == 0 && low >= 1 && low <= 3)
                    {
                        RepeatRaw(payload, ref index, current, ref position, count);
                        CopyRaw(payload, ref index, current, ref position, low);
                    }
                    else
                    {
                        throw new InvalidDataException("Unsupported optimized SCoA long command.");
                    }
                }
                else
                {
                    int repeatCount = (command >> 3) & 7;
                    int rawCount = command & 7;
                    if (repeatCount == 0 || rawCount == 0)
                    {
                        throw new InvalidDataException("Unsupported optimized SCoA combined command.");
                    }
                    RepeatRaw(payload, ref index, current, ref position, repeatCount);
                    CopyRaw(payload, ref index, current, ref position, rawCount);
                }

                if (position == width)
                {
                    if (row >= PageBitmap.HeightPixels)
                    {
                        throw new InvalidDataException("SCoA stream contains too many raster lines.");
                    }
                    for (int column = 0; column < width; column++)
                    {
                        if (current[column] != page.Data[row * width + column])
                        {
                            throw new InvalidDataException(
                                "SCoA round-trip mismatch at row " + row + ", byte " + column + ".");
                        }
                    }
                    Buffer.BlockCopy(current, 0, previous, 0, width);
                    Array.Clear(current, 0, current.Length);
                    position = 0;
                    row++;
                }
                else if (position > width)
                {
                    throw new InvalidDataException("SCoA command crossed a raster line.");
                }
            }
            if (!eop || row != PageBitmap.HeightPixels || position != 0)
            {
                throw new InvalidDataException(
                    "SCoA round-trip ended with an incomplete page (" + row + " rows).");
            }
        }

        private static int ReadPayloadByte(List<byte> payload, ref int index)
        {
            if (index >= payload.Count)
            {
                throw new EndOfStreamException("Unexpected end of SCoA payload.");
            }
            return payload[index++];
        }

        private static void CopyPrevious(
            byte[] previous, byte[] current, ref int position, int count)
        {
            if (count < 0 || position + count > current.Length)
            {
                throw new InvalidDataException("SCoA copy command crossed a raster line.");
            }
            Buffer.BlockCopy(previous, position, current, position, count);
            position += count;
        }

        private static void CopyRaw(
            List<byte> payload, ref int index, byte[] current, ref int position, int count)
        {
            if (count < 0 || position + count > current.Length || index + count > payload.Count)
            {
                throw new InvalidDataException("Invalid SCoA raw command.");
            }
            for (int i = 0; i < count; i++)
            {
                current[position++] = payload[index++];
            }
        }

        private static void RepeatRaw(
            List<byte> payload, ref int index, byte[] current, ref int position, int count)
        {
            int value = ReadPayloadByte(payload, ref index);
            if (count < 0 || position + count > current.Length)
            {
                throw new InvalidDataException("SCoA repeat command crossed a raster line.");
            }
            for (int i = 0; i < count; i++)
            {
                current[position++] = (byte)value;
            }
        }
    }

    internal sealed class CaptProtocol
    {
        private const int CommandDelayMs = 8;
        private readonly UsbPrinterDevice _device;
        private bool _jobStarted;
        private int _pagesSent;

        public CaptProtocol(UsbPrinterDevice device)
        {
            _device = device;
        }

        public void PrintPage(IList<byte[]> packets)
        {
            PrintPage(packets, CreateA4PageSetup());
        }

        public static byte[] CreateA4PageSetup()
        {
            byte[] pageSetup = new byte[] {
                0x00, 0x00, 0xa4, 0x01, 0x02, 0x01, 0x00, 0x00, 0x1f, 0x1f,
                0x1f, 0x1f, 0x00, 0x11, 0x03, 0x01, 0x01, 0x01, 0x02, 0x00,
                0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x00, 0x00, 0x00, 0x00
            };
            WriteUInt16(pageSetup, 22, PageBitmap.LeftMarginPixels);
            WriteUInt16(pageSetup, 24, PageBitmap.TopMarginPixels);
            WriteUInt16(pageSetup, 26, PageBitmap.BytesPerLine);
            WriteUInt16(pageSetup, 28, PageBitmap.PrintableHeightPixels);
            WriteUInt16(pageSetup, 30, PageBitmap.PaperWidthPixels);
            WriteUInt16(pageSetup, 32, PageBitmap.PaperHeightPixels);
            ValidateA4PageSetup(pageSetup);
            return pageSetup;
        }

        public static void ValidateA4PageSetup(byte[] pageSetup)
        {
            ValidatePageSetup(pageSetup);
            if (ReadUInt16(pageSetup, 22) != PageBitmap.LeftMarginPixels ||
                ReadUInt16(pageSetup, 24) != PageBitmap.TopMarginPixels ||
                ReadUInt16(pageSetup, 26) != PageBitmap.BytesPerLine ||
                ReadUInt16(pageSetup, 28) != PageBitmap.PrintableHeightPixels ||
                ReadUInt16(pageSetup, 30) != PageBitmap.PaperWidthPixels ||
                ReadUInt16(pageSetup, 32) != PageBitmap.PaperHeightPixels ||
                PageBitmap.LeftMarginPixels * 2 + PageBitmap.WidthPixels != PageBitmap.PaperWidthPixels ||
                PageBitmap.TopMarginPixels + PageBitmap.PrintableHeightPixels > PageBitmap.PaperHeightPixels)
            {
                throw new InvalidDataException("Invalid Canon LBP-1120 A4 page geometry.");
            }
        }

        public static void ValidatePageSetup(byte[] pageSetup)
        {
            if (pageSetup == null || pageSetup.Length != 34)
            {
                throw new InvalidDataException("Invalid Canon CAPT page setup length.");
            }
            int left = ReadUInt16(pageSetup, 22);
            int top = ReadUInt16(pageSetup, 24);
            int width = ReadUInt16(pageSetup, 26) * 8;
            int height = ReadUInt16(pageSetup, 28);
            int paperWidth = ReadUInt16(pageSetup, 30);
            int paperHeight = ReadUInt16(pageSetup, 32);
            if (width <= 0 || height <= 0 || paperWidth <= 0 || paperHeight <= 0 ||
                left + width > paperWidth || top + height > paperHeight)
            {
                throw new InvalidDataException("Invalid Canon CAPT page setup geometry.");
            }
        }

        private static int ReadUInt16(byte[] data, int offset)
        {
            return data[offset] | (data[offset + 1] << 8);
        }

        private static void WriteUInt16(byte[] data, int offset, int value)
        {
            data[offset] = (byte)(value & 0xff);
            data[offset + 1] = (byte)((value >> 8) & 0xff);
        }

        public void PrintPage(IList<byte[]> packets, byte[] pageSetup)
        {
            ValidatePageSetup(pageSetup);
            BeginJob();
            try
            {
                PrintPageInJob(packets, pageSetup);
                CompleteJob(1);
            }
            catch
            {
                TryAbortJob();
                throw;
            }
        }

        public void PrintStreamingPage(IList<byte[]> packets, byte[] pageSetup)
        {
            PrintPage(packets, pageSetup);
        }

        public void BeginJob()
        {
            if (_jobStarted)
            {
                throw new InvalidOperationException("A CAPT print job is already active.");
            }
            WaitForPaper();
            Command(0xa0, 0xa2, 1, null);
            Command(0xa0, 0xe0, 1, null);
            Command(0xa1, 0xa0, 2, null);
            Command(0xa4, 0xe0, 1, null);
            Command(0xa5, 0xe0, 1, new byte[] { 0xee, 0xdb, 0xea, 0xad, 0, 0, 0, 0 });
            Command(0xa0, 0xe0, 1, null);
            Command(0xa0, 0xa0, 2, null);
            Command(0xa1, 0xa0, 2, null);
            Command(0xa0, 0xe0, 1, null);
            _pagesSent = 0;
            _jobStarted = true;
            Console.WriteLine("CAPT job started using the Windows XP captured command sequence.");
        }

        public void PrintPageInJob(IList<byte[]> packets, byte[] pageSetup)
        {
            if (!_jobStarted)
            {
                throw new InvalidOperationException("BeginJob must be called before sending a page.");
            }
            ValidatePageSetup(pageSetup);
            if (packets == null || packets.Count == 0)
            {
                throw new InvalidDataException("The CAPT page contains no raster packets.");
            }

            if (_pagesSent > 0)
            {
                Command(0xa0, 0xe0, 1, null);
            }
            Command(0xa0, 0xd0, 0, pageSetup);
            Command(0xa0, 0xe0, 1, null);
            Command(0xa1, 0xd0, 0, null);
            Command(0xa0, 0xe0, 1, null);
            Command(0xa0, 0xa0, 2, null);

            Console.WriteLine(
                "Streaming page {0}: {1} CAPT raster packet(s) with USB backpressure.",
                _pagesSent + 1,
                packets.Count);
            for (int packetIndex = 0; packetIndex < packets.Count; packetIndex++)
            {
                WaitForRasterReady();
                if (packetIndex == 0 || (packetIndex + 1) % 25 == 0 || packetIndex + 1 == packets.Count)
                {
                    Console.WriteLine("Streaming CAPT packet {0}/{1}.", packetIndex + 1, packets.Count);
                }
                byte[] packet = packets[packetIndex];
                for (int offset = 0; offset < packet.Length; offset += 4096)
                {
                    int length = Math.Min(4096, packet.Length - offset);
                    WriteStreamingBlock(packet, offset, length);
                }
                Thread.Sleep(CommandDelayMs);
            }

            Command(0xa0, 0xe0, 1, null);
            Command(0xa2, 0xd0, 0, null);
            Command(0xa0, 0xe0, 1, null);
            Command(0xa1, 0xa0, 2, null);
            _pagesSent++;
            Console.WriteLine("PAGE_ACCEPTED {0}", _pagesSent);
        }

        public void CompleteJob(int expectedPages)
        {
            if (!_jobStarted)
            {
                throw new InvalidOperationException("No CAPT print job is active.");
            }
            if (expectedPages <= 0 || expectedPages != _pagesSent)
            {
                throw new InvalidOperationException(
                    "CAPT page count mismatch: sent " + _pagesSent + ", expected " + expectedPages + ".");
            }

            WaitForJobCompletion(expectedPages);
            IList<byte[]> response = Command(0xa9, 0xe0, 1, null);
            if (!HasReply(response, 0xa9, 0xe0))
            {
                throw new IOException("The LBP-1120 did not acknowledge CAPT JOB_END.");
            }
            _jobStarted = false;
            Console.WriteLine("CAPT JOB_END acknowledged after {0} completed page(s).", expectedPages);
        }

        public void TryAbortJob()
        {
            if (!_jobStarted) return;
            try
            {
                Command(0xa9, 0xe0, 1, null);
            }
            catch { }
            _jobStarted = false;
        }

        private void WaitForJobCompletion(int expectedPages)
        {
            Console.WriteLine(
                "Waiting for the printer to physically complete {0} page(s).",
                expectedPages);
            int lastCompleted = -1;
            for (int attempt = 0; attempt < 4500; attempt++)
            {
                IList<byte[]> engine = Command(0xa0, 0xe0, 1, null);
                bool statusChanged = HasStatusChange(engine);
                if (statusChanged || attempt == 0)
                {
                    IList<byte[]> status = Command(0xa0, 0xa0, 2, null);
                    int completed = CompletedPageCount(status);
                    if (completed != lastCompleted && completed >= 0)
                    {
                        Console.WriteLine(
                            "CAPT completed-page counter: {0}/{1}.",
                            completed, expectedPages);
                        lastCompleted = completed;
                    }
                    if (completed >= expectedPages)
                    {
                        return;
                    }
                }
                Command(0xa1, 0xa0, 2, null);
                Thread.Sleep(200);
            }
            throw new TimeoutException("Timed out waiting for the LBP-1120 to complete the CAPT job.");
        }

        private static bool HasStatusChange(IList<byte[]> responses)
        {
            for (int index = 0; index < responses.Count; index++)
            {
                byte[] response = responses[index];
                if (response.Length >= 6 && response[0] == 0xa0 && response[1] == 0xe0 &&
                    (response[5] & 0x01) != 0)
                {
                    return true;
                }
            }
            return false;
        }

        private static int CompletedPageCount(IList<byte[]> responses)
        {
            byte[] combined = CombineResponses(responses);
            if (combined.Length < 20 || combined[0] != 0xa0 || combined[1] != 0xa0)
            {
                return -1;
            }
            return combined[18] | (combined[19] << 8);
        }

        private static byte[] CombineResponses(IList<byte[]> responses)
        {
            int length = 0;
            for (int index = 0; index < responses.Count; index++)
            {
                length += responses[index].Length;
            }
            byte[] combined = new byte[length];
            int offset = 0;
            for (int index = 0; index < responses.Count; index++)
            {
                Buffer.BlockCopy(responses[index], 0, combined, offset, responses[index].Length);
                offset += responses[index].Length;
            }
            return combined;
        }

        private static bool HasReply(IList<byte[]> responses, byte first, byte second)
        {
            for (int index = 0; index < responses.Count; index++)
            {
                byte[] response = responses[index];
                if (response.Length >= 6 && response[0] == first && response[1] == second)
                {
                    return true;
                }
            }
            return false;
        }

        private void WaitForRasterReady()
        {
            bool announced = false;
            for (int attempt = 0; attempt < 1200; attempt++)
            {
                IList<byte[]> responses = Command(0xa0, 0xe0, 1, null);
                for (int i = 0; i < responses.Count; i++)
                {
                    byte[] response = responses[i];
                    if (response.Length >= 6 && response[0] == 0xa0 && response[1] == 0xe0 &&
                        (response[4] & 0x08) == 0)
                    {
                        if (announced)
                        {
                            Console.WriteLine("CAPT raster buffer is ready; resuming transfer.");
                        }
                        return;
                    }
                }

                if (!announced)
                {
                    string state = responses.Count > 0 ? Hex(responses[0]) : "no response";
                    Console.WriteLine("CAPT raster buffer is full or not ready ({0}); waiting.", state);
                    announced = true;
                }
                Thread.Sleep(100);
            }
            throw new TimeoutException("Timed out while waiting for the CAPT raster buffer.");
        }

        public void ProbeStatus()
        {
            Console.WriteLine("CAPT status probe:");
            TraceCommand("init", 0xa1, 0xa1, 2, null);
            TraceCommand("idle-a0", 0xa0, 0xa0, 2, null);
            TraceCommand("paper/status", 0xa1, 0xa0, 2, null);
            TraceCommand("engine", 0xa0, 0xe0, 1, null);
            Console.WriteLine("Probe finished.");
        }

        private void TraceCommand(string name, byte first, byte second, int readCount, byte[] payload)
        {
            Console.WriteLine("-> {0}: {1:X2} {2:X2}", name, first, second);
            IList<byte[]> responses = Command(first, second, readCount, payload);
            if (responses.Count == 0)
            {
                Console.WriteLine("<- {0}: no response requested", name);
                return;
            }
            for (int i = 0; i < responses.Count; i++)
            {
                Console.WriteLine("<- {0}[{1}]: {2}", name, i, Hex(responses[i]));
            }
        }

        private void WaitForPaper()
        {
            for (int attempt = 0; attempt < 120; attempt++)
            {
                IList<byte[]> idleResponse = Command(0xa0, 0xa0, 2, null);
                IList<byte[]> response = Command(0xa1, 0xa0, 2, null);
                if (HasPaperReady(idleResponse) || HasPaperReady(response))
                {
                    return;
                }
                if (attempt == 0)
                {
                    Console.WriteLine("Waiting for paper...");
                    if (response.Count > 1)
                    {
                        Console.WriteLine("Paper/status response: {0}", Hex(response[1]));
                    }
                    Console.WriteLine("Check paper, cover, toner, and that no Canon CAPT utility is using the device.");
                }
                Thread.Sleep(1000);
            }
            throw new TimeoutException("Timed out while waiting for paper.");
        }

        private static bool HasPaperReady(IList<byte[]> responses)
        {
            for (int i = 0; i < responses.Count; i++)
            {
                byte[] response = responses[i];
                if (response.Length > 10 && response[10] == 0xfd)
                {
                    return true;
                }
            }
            return false;
        }

        private void WriteStreamingBlock(byte[] packet, int offset, int length)
        {
            const int maximumAttempts = 120;
            for (int attempt = 0; attempt < maximumAttempts; attempt++)
            {
                try
                {
                    _device.Write(packet, offset, length, 30000);
                    return;
                }
                catch (TimeoutException)
                {
                    if (attempt == 0)
                    {
                        Console.WriteLine("USB raster stream is backpressured; waiting for the printer.");
                    }
                    Thread.Sleep(250);
                }
            }
            throw new TimeoutException("The printer did not accept a CAPT raster block.");
        }

        private IList<byte[]> Command(byte first, byte second, int readCount, byte[] payload)
        {
            int payloadLength = payload == null ? 0 : payload.Length;
            byte[] command = new byte[4 + payloadLength];
            command[0] = first;
            command[1] = second;
            command[2] = (byte)(4 + payloadLength);
            command[3] = 0;
            if (payloadLength > 0)
            {
                Buffer.BlockCopy(payload, 0, command, 4, payloadLength);
            }
            _device.Write(command, 0, command.Length, 3000);
            Thread.Sleep(CommandDelayMs);

            List<byte[]> responses = new List<byte[]>();
            for (int i = 0; i < readCount; i++)
            {
                responses.Add(_device.Read(256, 3000));
                Thread.Sleep(CommandDelayMs);
            }
            return responses;
        }

        private static string Hex(byte[] bytes)
        {
            if (bytes == null || bytes.Length == 0)
            {
                return "(empty)";
            }
            StringBuilder builder = new StringBuilder(bytes.Length * 3);
            for (int i = 0; i < bytes.Length; i++)
            {
                if (i > 0) builder.Append(' ');
                builder.Append(bytes[i].ToString("X2"));
            }
            return builder.ToString();
        }
    }

    internal sealed class UsbPrinterDevice : IDisposable
    {
        private static readonly Guid UsbPrinterInterface =
            new Guid("28d78fad-5a12-11d1-ae5b-0000f803a8c2");

        private IntPtr _handle;
        public UsbPrinterDevice(string path)
        {
            _handle = Native.CreateFile(
                path,
                Native.GENERIC_READ | Native.GENERIC_WRITE,
                0,
                IntPtr.Zero,
                Native.OPEN_EXISTING,
                Native.FILE_FLAG_OVERLAPPED,
                IntPtr.Zero);
            if (_handle == Native.INVALID_HANDLE_VALUE)
            {
                throw new IOException("Cannot open USB printer device. Win32 error: " + Marshal.GetLastWin32Error());
            }
        }

        public static IList<string> Enumerate()
        {
            List<string> paths = new List<string>();
            Guid interfaceGuid = UsbPrinterInterface;
            IntPtr infoSet = Native.SetupDiGetClassDevs(
                ref interfaceGuid, IntPtr.Zero, IntPtr.Zero,
                Native.DIGCF_PRESENT | Native.DIGCF_DEVICEINTERFACE);
            if (infoSet == Native.INVALID_HANDLE_VALUE)
            {
                return paths;
            }

            try
            {
                Native.SP_DEVICE_INTERFACE_DATA interfaceData = new Native.SP_DEVICE_INTERFACE_DATA();
                interfaceData.cbSize = Marshal.SizeOf(interfaceData);
                uint index = 0;
                while (Native.SetupDiEnumDeviceInterfaces(
                    infoSet, IntPtr.Zero, ref interfaceGuid, index, ref interfaceData))
                {
                    uint required = 0;
                    Native.SetupDiGetDeviceInterfaceDetail(
                        infoSet, ref interfaceData, IntPtr.Zero, 0, ref required, IntPtr.Zero);
                    IntPtr detail = Marshal.AllocHGlobal((int)required);
                    try
                    {
                        Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
                        if (Native.SetupDiGetDeviceInterfaceDetail(
                            infoSet, ref interfaceData, detail, required, ref required, IntPtr.Zero))
                        {
                            string path = Marshal.PtrToStringAuto(IntPtr.Add(detail, 4));
                            if (!String.IsNullOrEmpty(path))
                            {
                                paths.Add(path);
                            }
                        }
                    }
                    finally
                    {
                        Marshal.FreeHGlobal(detail);
                    }
                    index++;
                }
            }
            finally
            {
                Native.SetupDiDestroyDeviceInfoList(infoSet);
            }
            return paths;
        }

        public void Write(byte[] buffer, int offset, int count, int timeoutMs)
        {
            byte[] chunk = buffer;
            if (offset != 0 || count != buffer.Length)
            {
                chunk = new byte[count];
                Buffer.BlockCopy(buffer, offset, chunk, 0, count);
            }

            uint transferred = ExecuteIo(false, chunk, count, timeoutMs);
            if (transferred != count)
            {
                throw new IOException("Short USB write: " + transferred + "/" + count);
            }
        }

        public byte[] Read(int maximum, int timeoutMs)
        {
            byte[] buffer = new byte[maximum];
            uint transferred = ExecuteIo(true, buffer, maximum, timeoutMs);
            byte[] result = new byte[transferred];
            Buffer.BlockCopy(buffer, 0, result, 0, (int)transferred);
            return result;
        }

        public void SoftReset(int timeoutMs)
        {
            Native.OVERLAPPED overlapped = new Native.OVERLAPPED();
            overlapped.hEvent = Native.CreateEvent(IntPtr.Zero, true, false, null);
            if (overlapped.hEvent == IntPtr.Zero)
            {
                throw new IOException("CreateEvent failed: " + Marshal.GetLastWin32Error());
            }

            try
            {
                uint transferred;
                bool result = Native.DeviceIoControl(
                    _handle, Native.IOCTL_USBPRINT_SOFT_RESET,
                    IntPtr.Zero, 0, IntPtr.Zero, 0, out transferred, ref overlapped);
                if (!result)
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error != Native.ERROR_IO_PENDING)
                    {
                        throw new IOException("USB printer soft reset failed: " + error +
                            " (" + new Win32Exception(error).Message + ")");
                    }
                    uint wait = Native.WaitForSingleObject(overlapped.hEvent, (uint)timeoutMs);
                    if (wait != Native.WAIT_OBJECT_0)
                    {
                        Native.CancelIoEx(_handle, ref overlapped);
                        throw new TimeoutException("USB printer soft reset timed out.");
                    }
                    if (!Native.GetOverlappedResult(_handle, ref overlapped, out transferred, false))
                    {
                        int resultError = Marshal.GetLastWin32Error();
                        throw new IOException("USB printer soft reset failed: " + resultError +
                            " (" + new Win32Exception(resultError).Message + ")");
                    }
                }
            }
            finally
            {
                Native.CloseHandle(overlapped.hEvent);
            }
        }

        private uint ExecuteIo(bool read, byte[] buffer, int count, int timeoutMs)
        {
            Native.OVERLAPPED overlapped = new Native.OVERLAPPED();
            overlapped.hEvent = Native.CreateEvent(IntPtr.Zero, true, false, null);
            if (overlapped.hEvent == IntPtr.Zero)
            {
                throw new IOException("CreateEvent failed: " + Marshal.GetLastWin32Error());
            }

            try
            {
                uint transferred;
                bool result = read
                    ? Native.ReadFile(_handle, buffer, (uint)count, out transferred, ref overlapped)
                    : Native.WriteFile(_handle, buffer, (uint)count, out transferred, ref overlapped);
                if (!result)
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error != Native.ERROR_IO_PENDING)
                    {
                        throw new IOException((read ? "USB read" : "USB write") +
                            " failed: " + error + " (" + new Win32Exception(error).Message + ")");
                    }

                    uint wait = Native.WaitForSingleObject(overlapped.hEvent, (uint)timeoutMs);
                    if (wait != Native.WAIT_OBJECT_0)
                    {
                        Native.CancelIoEx(_handle, ref overlapped);
                        throw new TimeoutException((read ? "USB read" : "USB write") + " timed out.");
                    }
                    if (!Native.GetOverlappedResult(_handle, ref overlapped, out transferred, false))
                    {
                        int resultError = Marshal.GetLastWin32Error();
                        throw new IOException("GetOverlappedResult failed: " +
                            resultError + " (" + new Win32Exception(resultError).Message + ")");
                    }
                }
                return transferred;
            }
            finally
            {
                Native.CloseHandle(overlapped.hEvent);
            }
        }

        public void Dispose()
        {
            if (_handle != IntPtr.Zero && _handle != Native.INVALID_HANDLE_VALUE)
            {
                Native.CloseHandle(_handle);
                _handle = IntPtr.Zero;
            }
        }
    }

    internal static class Native
    {
        public static readonly IntPtr INVALID_HANDLE_VALUE = new IntPtr(-1);

        public const uint GENERIC_READ = 0x80000000;
        public const uint GENERIC_WRITE = 0x40000000;
        public const uint FILE_SHARE_READ = 0x00000001;
        public const uint FILE_SHARE_WRITE = 0x00000002;
        public const uint OPEN_EXISTING = 3;
        public const uint FILE_FLAG_OVERLAPPED = 0x40000000;
        public const uint DIGCF_PRESENT = 0x00000002;
        public const uint DIGCF_DEVICEINTERFACE = 0x00000010;
        public const int ERROR_IO_PENDING = 997;
        public const uint WAIT_OBJECT_0 = 0;
        public const uint IOCTL_USBPRINT_SOFT_RESET = 0x00220040;

        [StructLayout(LayoutKind.Sequential)]
        public struct SP_DEVICE_INTERFACE_DATA
        {
            public int cbSize;
            public Guid InterfaceClassGuid;
            public int Flags;
            public IntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct OVERLAPPED
        {
            public IntPtr Internal;
            public IntPtr InternalHigh;
            public uint Offset;
            public uint OffsetHigh;
            public IntPtr hEvent;
        }

        [DllImport("setupapi.dll", SetLastError = true)]
        public static extern IntPtr SetupDiGetClassDevs(
            ref Guid classGuid, IntPtr enumerator, IntPtr hwndParent, uint flags);

        [DllImport("setupapi.dll", SetLastError = true)]
        public static extern bool SetupDiEnumDeviceInterfaces(
            IntPtr deviceInfoSet, IntPtr deviceInfoData, ref Guid interfaceClassGuid,
            uint memberIndex, ref SP_DEVICE_INTERFACE_DATA deviceInterfaceData);

        [DllImport("setupapi.dll", CharSet = CharSet.Auto, SetLastError = true)]
        public static extern bool SetupDiGetDeviceInterfaceDetail(
            IntPtr deviceInfoSet, ref SP_DEVICE_INTERFACE_DATA deviceInterfaceData,
            IntPtr deviceInterfaceDetailData, uint deviceInterfaceDetailDataSize,
            ref uint requiredSize, IntPtr deviceInfoData);

        [DllImport("setupapi.dll", SetLastError = true)]
        public static extern bool SetupDiDestroyDeviceInfoList(IntPtr deviceInfoSet);

        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        public static extern IntPtr CreateFile(
            string fileName, uint desiredAccess, uint shareMode, IntPtr securityAttributes,
            uint creationDisposition, uint flagsAndAttributes, IntPtr templateFile);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool ReadFile(
            IntPtr file, byte[] buffer, uint bytesToRead, out uint bytesRead, ref OVERLAPPED overlapped);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool WriteFile(
            IntPtr file, byte[] buffer, uint bytesToWrite, out uint bytesWritten, ref OVERLAPPED overlapped);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool DeviceIoControl(
            IntPtr device, uint controlCode, IntPtr inputBuffer, uint inputBufferSize,
            IntPtr outputBuffer, uint outputBufferSize, out uint bytesReturned, ref OVERLAPPED overlapped);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetOverlappedResult(
            IntPtr file, ref OVERLAPPED overlapped, out uint bytesTransferred, bool wait);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool CancelIoEx(IntPtr file, ref OVERLAPPED overlapped);

        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        public static extern IntPtr CreateEvent(
            IntPtr eventAttributes, bool manualReset, bool initialState, string name);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool CloseHandle(IntPtr handle);
    }
}
