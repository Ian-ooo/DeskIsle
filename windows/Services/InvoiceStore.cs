using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using DeskIsle.Models;

namespace DeskIsle.Services
{
    /// <summary>
    /// 发票分区自己的目录：创建、移入归档、内容哈希、安全删除。
    /// 导入成功后原文件离开原位置；报销状态写在分区配置里，不改归档文件内容。
    /// </summary>
    public static class InvoiceStore
    {
        public enum ImportKind { Imported, Duplicate, Unsupported, Failed }

        public sealed class ImportOutcome
        {
            public ImportKind Kind { get; set; }
            public string FileName { get; set; } = "";
            public string Hash { get; set; } = "";
            public string ExistingFileName { get; set; } = "";
            public string Error { get; set; } = "";
        }

        public static string AppSupportDirectory()
        {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DeskIsle");
        }

        public static string InvoicesRoot(string appSupport) => Path.Combine(appSupport, "invoices");

        public static string ZoneDirectory(string appSupport, string partitionId)
            => Path.Combine(InvoicesRoot(appSupport), partitionId);

        public static string CreateZoneDirectory(string appSupport, string partitionId)
        {
            string dir = ZoneDirectory(appSupport, partitionId);
            Directory.CreateDirectory(dir);
            return dir;
        }

        public static string EnsureDirectory(string path)
        {
            Directory.CreateDirectory(path);
            return path;
        }

        public static bool IsInsideDirectory(string? path, string? directory)
        {
            if (string.IsNullOrWhiteSpace(path) || string.IsNullOrWhiteSpace(directory)) return false;
            return IsSameOrInside(Path.GetFullPath(path), Path.GetFullPath(directory));
        }

        /// <summary>应用自己建的分区目录：invoices/分区 id。根目录本身不算。</summary>
        public static bool IsDefaultZoneDirectory(string? path, string appSupport)
        {
            if (string.IsNullOrWhiteSpace(path)) return false;
            string root = Path.GetFullPath(InvoicesRoot(appSupport));
            string target = Path.GetFullPath(path);
            if (string.Equals(target, root, StringComparison.OrdinalIgnoreCase)) return false;
            if (!IsSameOrInside(target, root)) return false;
            string? parent = Path.GetDirectoryName(target);
            return !string.IsNullOrEmpty(parent)
                && string.Equals(Path.GetFullPath(parent), root, StringComparison.OrdinalIgnoreCase);
        }

        public static string? Sha256Hex(string path)
        {
            try
            {
                using var stream = File.OpenRead(path);
                using var sha = SHA256.Create();
                byte[] hash = sha.ComputeHash(stream);
                return Convert.ToHexString(hash).ToLowerInvariant();
            }
            catch
            {
                return null;
            }
        }

        public static string UniqueFileName(string preferred, string directory)
        {
            string baseName = Path.GetFileNameWithoutExtension(preferred);
            string ext = Path.GetExtension(preferred);
            string name = preferred;
            int i = 2;
            while (File.Exists(Path.Combine(directory, name)))
            {
                name = string.IsNullOrEmpty(ext) ? baseName + "-" + i : baseName + "-" + i + ext;
                i++;
            }
            return name;
        }

        public static ImportOutcome ImportFile(string sourcePath, string directory, IEnumerable<InvoiceItem>? existing, string? appSupport = null)
        {
            if (!InvoiceCatalog.IsAllowedFile(sourcePath))
                return new ImportOutcome { Kind = ImportKind.Unsupported };
            if (!File.Exists(sourcePath))
                return new ImportOutcome { Kind = ImportKind.Failed, Error = "找不到文件" };

            string? hash = Sha256Hex(sourcePath);
            if (hash == null)
                return new ImportOutcome { Kind = ImportKind.Failed, Error = "读不出文件内容" };

            var dup = InvoiceCatalog.Duplicate(hash, existing);
            if (dup != null)
                return new ImportOutcome { Kind = ImportKind.Duplicate, ExistingFileName = dup.FileName ?? "" };

            try
            {
                Directory.CreateDirectory(directory);
                string stored = UniqueFileName(Path.GetFileName(sourcePath), directory);
                string dest = Path.Combine(directory, stored);
                File.Copy(sourcePath, dest, overwrite: false);
                RemoveImportedSource(sourcePath, directory, appSupport);
                return new ImportOutcome { Kind = ImportKind.Imported, FileName = stored, Hash = hash };
            }
            catch (Exception ex)
            {
                return new ImportOutcome { Kind = ImportKind.Failed, Error = ex.Message };
            }
        }

        /// <summary>导入成功后清掉原位置的文件。归档目录内部的文件不动。</summary>
        static void RemoveImportedSource(string sourcePath, string directory, string? appSupport)
        {
            try
            {
                string source = Path.GetFullPath(sourcePath);
                if (IsInsideDirectory(source, directory)) return;
                if (!string.IsNullOrWhiteSpace(appSupport) && IsInsideInvoicesRoot(source, appSupport!)) return;
                File.Delete(source);
            }
            catch { }
        }

        public static Dictionary<string, string> RelocateFiles(string oldDirectory, string newDirectory, IEnumerable<string> fileNames)
        {
            EnsureDirectory(newDirectory);
            var mapping = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (string name in fileNames)
            {
                if (string.IsNullOrWhiteSpace(name)) continue;
                string source = StoredPath(oldDirectory, name);
                if (!File.Exists(source))
                {
                    mapping[name] = name;
                    continue;
                }
                string stored = UniqueFileName(name, newDirectory);
                string target = StoredPath(newDirectory, stored);
                if (string.Equals(Path.GetFullPath(source), Path.GetFullPath(target), StringComparison.OrdinalIgnoreCase))
                {
                    mapping[name] = name;
                    continue;
                }
                File.Move(source, target);
                mapping[name] = stored;
            }
            return mapping;
        }

        static bool IsSameOrInside(string path, string root)
        {
            if (string.Equals(path, root, StringComparison.OrdinalIgnoreCase)) return true;
            string prefix = root.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                            + Path.DirectorySeparatorChar;
            return path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
        }

        public static bool IsInsideInvoicesRoot(string? path, string appSupport)
        {
            if (string.IsNullOrWhiteSpace(path)) return false;
            string root = Path.GetFullPath(InvoicesRoot(appSupport));
            string target = Path.GetFullPath(path);
            if (string.Equals(target, root, StringComparison.OrdinalIgnoreCase)) return true;
            string prefix = root.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                            + Path.DirectorySeparatorChar;
            return target.StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
        }

        public static void DeleteZoneFiles(string path, string appSupport, IEnumerable<string>? fileNames = null)
        {
            if (IsDefaultZoneDirectory(path, appSupport))
            {
                if (Directory.Exists(path)) Directory.Delete(path, recursive: true);
                return;
            }
            if (fileNames == null) return;
            foreach (string name in fileNames)
            {
                if (string.IsNullOrWhiteSpace(name)) continue;
                string file = StoredPath(path, name);
                if (!IsInsideDirectory(file, path)) continue;
                try { if (File.Exists(file)) File.Delete(file); } catch { }
            }
        }

        public static string StoredPath(string directory, string fileName)
            => Path.Combine(directory, fileName);

        /// <summary>只删分区目录里的这一份归档文件。</summary>
        public static void DeleteStoredFile(string directory, string fileName, string appSupport)
        {
            string path = StoredPath(directory, fileName);
            if (!IsInsideDirectory(path, directory) && !IsInsideInvoicesRoot(path, appSupport)) return;
            try { if (File.Exists(path)) File.Delete(path); } catch { }
        }
    }
}
