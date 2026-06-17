using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace CanonLbp1120
{
    internal sealed class PrintOptions
    {
        public string Profile = "Auto";
        public int Threshold = 200;
        public int Brightness = 0;
        public int Contrast = 0;
        public string PageRange = "";
        public int Copies = 1;
        public string Duplex = "None";
        public int MaxRetries = 3;

        public static PrintOptions Load(string path)
        {
            PrintOptions options = new PrintOptions();
            if (String.IsNullOrWhiteSpace(path) || !File.Exists(path)) return options;
            Dictionary<string, string> values = ReadValues(path);
            options.Profile = Get(values, "Profile", options.Profile);
            options.Threshold = Clamp(ParseInt(values, "Threshold", options.Threshold), 0, 255);
            options.Brightness = Clamp(ParseInt(values, "Brightness", options.Brightness), -100, 100);
            options.Contrast = Clamp(ParseInt(values, "Contrast", options.Contrast), -100, 100);
            options.PageRange = Get(values, "PageRange", options.PageRange);
            options.Copies = Clamp(ParseInt(values, "Copies", options.Copies), 1, 99);
            options.Duplex = Get(values, "Duplex", options.Duplex);
            options.MaxRetries = Clamp(ParseInt(values, "MaxRetries", options.MaxRetries), 1, 20);
            return options;
        }

        public void Save(string path)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            File.WriteAllText(path, ToText(), new UTF8Encoding(false));
        }

        public string ToText()
        {
            return String.Join(Environment.NewLine, new string[] {
                "Version=1",
                "Profile=" + Profile,
                "Threshold=" + Threshold,
                "Brightness=" + Brightness,
                "Contrast=" + Contrast,
                "PageRange=" + PageRange,
                "Copies=" + Copies,
                "Duplex=" + Duplex,
                "MaxRetries=" + MaxRetries
            }) + Environment.NewLine;
        }

        public IList<int> BuildPageOrder(int pageCount)
        {
            SortedSet<int> selected = new SortedSet<int>();
            if (String.IsNullOrWhiteSpace(PageRange))
            {
                for (int index = 0; index < pageCount; index++) selected.Add(index);
            }
            else
            {
                string[] parts = PageRange.Split(',');
                for (int partIndex = 0; partIndex < parts.Length; partIndex++)
                {
                    string part = parts[partIndex].Trim();
                    if (part.Length == 0) continue;
                    int separator = part.IndexOf('-');
                    if (separator < 0)
                    {
                        int page;
                        if (!Int32.TryParse(part, out page)) throw new InvalidDataException("Invalid page range: " + PageRange);
                        AddPage(selected, page, pageCount);
                    }
                    else
                    {
                        int first;
                        int last;
                        if (!Int32.TryParse(part.Substring(0, separator).Trim(), out first) ||
                            !Int32.TryParse(part.Substring(separator + 1).Trim(), out last) ||
                            first > last)
                            throw new InvalidDataException("Invalid page range: " + PageRange);
                        for (int page = first; page <= last; page++) AddPage(selected, page, pageCount);
                    }
                }
            }

            List<int> filtered = new List<int>();
            foreach (int index in selected)
            {
                int page = index + 1;
                if (String.Equals(Duplex, "Odd", StringComparison.OrdinalIgnoreCase) && page % 2 == 0) continue;
                if (String.Equals(Duplex, "EvenReverse", StringComparison.OrdinalIgnoreCase) && page % 2 != 0) continue;
                filtered.Add(index);
            }
            if (String.Equals(Duplex, "EvenReverse", StringComparison.OrdinalIgnoreCase)) filtered.Reverse();
            if (filtered.Count == 0) throw new InvalidDataException("The selected page range contains no printable pages.");

            List<int> result = new List<int>();
            for (int copy = 0; copy < Copies; copy++) result.AddRange(filtered);
            return result;
        }

        private static void AddPage(SortedSet<int> pages, int oneBasedPage, int pageCount)
        {
            if (oneBasedPage < 1 || oneBasedPage > pageCount)
                throw new InvalidDataException("Selected page " + oneBasedPage + " is outside the document.");
            pages.Add(oneBasedPage - 1);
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

        private static string Get(Dictionary<string, string> values, string key, string fallback)
        {
            string value;
            return values.TryGetValue(key, out value) ? value : fallback;
        }

        private static int ParseInt(Dictionary<string, string> values, string key, int fallback)
        {
            int value;
            return values.ContainsKey(key) && Int32.TryParse(values[key], out value) ? value : fallback;
        }

        private static int Clamp(int value, int minimum, int maximum)
        {
            return Math.Max(minimum, Math.Min(maximum, value));
        }
    }
}
