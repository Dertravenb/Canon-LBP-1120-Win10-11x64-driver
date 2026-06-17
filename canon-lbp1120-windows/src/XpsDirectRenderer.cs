using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.IO.Packaging;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Xps.Packaging;

namespace CanonLbp1120
{
    internal static class XpsDirectRenderer
    {
        public static void Validate(string xpsPath)
        {
            Process(xpsPath, null, new PrintOptions(), null);
        }

        public static void Validate(string xpsPath, PrintOptions options)
        {
            Process(xpsPath, null, options ?? new PrintOptions(), null);
        }

        public static void Print(string xpsPath, CaptProtocol protocol)
        {
            if (protocol == null) throw new ArgumentNullException("protocol");
            Process(xpsPath, protocol, new PrintOptions(), null);
        }

        public static void Print(string xpsPath, CaptProtocol protocol, PrintOptions options)
        {
            if (protocol == null) throw new ArgumentNullException("protocol");
            Process(xpsPath, protocol, options ?? new PrintOptions(), null);
        }

        public static int Preview(string xpsPath, string outputDirectory, PrintOptions options)
        {
            Directory.CreateDirectory(outputDirectory);
            return Process(xpsPath, null, options ?? new PrintOptions(), outputDirectory);
        }

        private static int Process(string xpsPath, CaptProtocol protocol, PrintOptions options, string previewDirectory)
        {
            string temporaryDirectory = Path.Combine(
                Path.GetTempPath(), "Canon-LBP1120-XPS-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(temporaryDirectory);
            string normalizedPath = Path.Combine(temporaryDirectory, "normalized.xps");
            try
            {
                File.Copy(xpsPath, normalizedPath, true);
                NormalizeOpenXps(normalizedPath);
                using (XpsDocument document = new XpsDocument(normalizedPath, FileAccess.Read))
                {
                    FixedDocumentSequence sequence = document.GetFixedDocumentSequence();
                    if (sequence == null)
                    {
                        throw new InvalidDataException("The XPS job has no readable document sequence.");
                    }

                    DocumentPaginator paginator = sequence.DocumentPaginator;
                    paginator.ComputePageCount();
                    if (paginator.PageCount <= 0)
                    {
                        throw new InvalidDataException("The XPS job contains no pages.");
                    }

                    IList<int> pageOrder = options.BuildPageOrder(paginator.PageCount);
                    Console.WriteLine(
                        "Direct XPS stream: {0} source page(s), {1} selected output page(s), profile {2}, one CAPT/USB job.",
                        paginator.PageCount, pageOrder.Count, options.Profile);
                    if (protocol != null) protocol.BeginJob();
                    try
                    {
                        for (int outputIndex = 0; outputIndex < pageOrder.Count; outputIndex++)
                        {
                            int index = pageOrder[outputIndex];
                            DocumentPage documentPage = paginator.GetPage(index);
                            Console.WriteLine(
                                "Rendering source XPS page {0}/{1} as output page {2}/{3} directly at 600 dpi.",
                                index + 1, paginator.PageCount, outputIndex + 1, pageOrder.Count);
                            PageBitmap page = RenderPage(documentPage, options);
                            IList<byte[]> packets = CaptEncoder.Encode(page);
                            Console.WriteLine(
                                "Output page {0}/{1}: {2} CAPT packet(s), {3} bytes.",
                                outputIndex + 1, pageOrder.Count, packets.Count, PacketBytes(packets));
                            if (previewDirectory != null)
                            {
                                string previewPath = Path.Combine(previewDirectory,
                                    "page-" + (outputIndex + 1).ToString("D4") + "-source-" +
                                    (index + 1).ToString("D4") + ".png");
                                page.SavePng(previewPath);
                                Console.WriteLine("600 dpi preview written: {0}", previewPath);
                            }
                            if (protocol != null)
                            {
                                protocol.PrintPageInJob(packets, CaptProtocol.CreateA4PageSetup());
                            }
                        }

                        if (protocol != null) protocol.CompleteJob(pageOrder.Count);
                        return pageOrder.Count;
                    }
                    catch
                    {
                        if (protocol != null) protocol.TryAbortJob();
                        throw;
                    }
                }
            }
            finally
            {
                try { Directory.Delete(temporaryDirectory, true); } catch { }
            }
        }

        private static PageBitmap RenderPage(DocumentPage page, PrintOptions options)
        {
            const double scale = 600.0 / 96.0;
            int width = Math.Max(1, (int)Math.Ceiling(page.Size.Width * scale));
            int height = Math.Max(1, (int)Math.Ceiling(page.Size.Height * scale));
            RenderTargetBitmap source = new RenderTargetBitmap(
                width, height, 600, 600, PixelFormats.Pbgra32);
            source.Render(page.Visual);

            int sourceStride = checked(width * 4);
            byte[] pixels = new byte[checked(sourceStride * height)];
            source.CopyPixels(pixels, sourceStride, 0);
            using (Bitmap bitmap = new Bitmap(
                width, height, System.Drawing.Imaging.PixelFormat.Format32bppPArgb))
            {
                Rectangle rectangle = new Rectangle(0, 0, width, height);
                BitmapData target = bitmap.LockBits(
                    rectangle, ImageLockMode.WriteOnly,
                    System.Drawing.Imaging.PixelFormat.Format32bppPArgb);
                try
                {
                    for (int y = 0; y < height; y++)
                    {
                        Marshal.Copy(
                            pixels, y * sourceStride,
                            IntPtr.Add(target.Scan0, y * target.Stride),
                            sourceStride);
                    }
                }
                finally
                {
                    bitmap.UnlockBits(target);
                }
                return PageBitmap.FromImage(bitmap, options);
            }
        }

        private static long PacketBytes(IList<byte[]> packets)
        {
            long total = 0;
            for (int index = 0; index < packets.Count; index++)
            {
                total += packets[index].Length;
            }
            return total;
        }

        private static void NormalizeOpenXps(string path)
        {
            const string openXps = "http://schemas.openxps.org/oxps/v1.0";
            const string microsoftXps = "http://schemas.microsoft.com/xps/2005/06";
            using (Package package = Package.Open(path, FileMode.Open, FileAccess.ReadWrite))
            {
                ReplaceRelationships(package, openXps, microsoftXps);
                foreach (PackagePart part in package.GetParts())
                {
                    string contentType = part.ContentType.ToLowerInvariant();
                    if (contentType.IndexOf("relationships") < 0)
                    {
                        ReplaceRelationships(part, openXps, microsoftXps);
                    }
                    if (contentType.IndexOf("xml") < 0 &&
                        contentType.IndexOf("fixedpage") < 0 &&
                        contentType.IndexOf("fixeddocument") < 0)
                    {
                        continue;
                    }

                    string text;
                    using (Stream stream = part.GetStream(FileMode.Open, FileAccess.Read))
                    using (StreamReader reader = new StreamReader(stream, Encoding.UTF8, true))
                    {
                        text = reader.ReadToEnd();
                    }
                    if (text.IndexOf(openXps, StringComparison.Ordinal) >= 0)
                    {
                        text = text.Replace(openXps, microsoftXps);
                        using (Stream stream = part.GetStream(FileMode.Create, FileAccess.Write))
                        using (StreamWriter writer = new StreamWriter(stream, new UTF8Encoding(false)))
                        {
                            writer.Write(text);
                        }
                    }
                }
            }
        }

        private static void ReplaceRelationships(Package package, string oldValue, string newValue)
        {
            List<PackageRelationship> relationships =
                new List<PackageRelationship>(package.GetRelationships());
            for (int index = 0; index < relationships.Count; index++)
            {
                PackageRelationship relationship = relationships[index];
                if (relationship.RelationshipType.IndexOf(oldValue, StringComparison.Ordinal) < 0) continue;
                package.DeleteRelationship(relationship.Id);
                package.CreateRelationship(
                    relationship.TargetUri, relationship.TargetMode,
                    relationship.RelationshipType.Replace(oldValue, newValue), relationship.Id);
            }
        }

        private static void ReplaceRelationships(PackagePart part, string oldValue, string newValue)
        {
            List<PackageRelationship> relationships =
                new List<PackageRelationship>(part.GetRelationships());
            for (int index = 0; index < relationships.Count; index++)
            {
                PackageRelationship relationship = relationships[index];
                if (relationship.RelationshipType.IndexOf(oldValue, StringComparison.Ordinal) < 0) continue;
                part.DeleteRelationship(relationship.Id);
                part.CreateRelationship(
                    relationship.TargetUri, relationship.TargetMode,
                    relationship.RelationshipType.Replace(oldValue, newValue), relationship.Id);
            }
        }
    }
}
