using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using DeskIsle.Models;

namespace DeskIsle.Services
{
    /// <summary>
    /// 发票分区自己的目录：创建、复制导入、内容哈希、安全删除。
    /// 原件只读；报销状态写在分区配置里，不改文件。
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

        public static ImportOutcome ImportFile(string sourcePath, string directory, IEnumerable<InvoiceItem>? existing)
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
                File.Copy(sourcePath, Path.Combine(directory, stored), overwrite: false);
                return new ImportOutcome { Kind = ImportKind.Imported, FileName = stored, Hash = hash };
            }
            catch (Exception ex)
            {
                return new ImportOutcome { Kind = ImportKind.Failed, Error = ex.Message };
            }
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

        public static void DeleteZoneFiles(string path, string appSupport)
        {
            if (!IsInsideInvoicesRoot(path, appSupport))
                throw new InvalidOperationException("发票目录不在应用数据范围内");
            if (Directory.Exists(path)) Directory.Delete(path, recursive: true);
        }

        public static string StoredPath(string directory, string fileName)
            => Path.Combine(directory, fileName);

        /// <summary>只删分区目录里的这一份副本，不碰导入前的原件。</summary>
        public static void DeleteStoredFile(string directory, string fileName, string appSupport)
        {
            string path = StoredPath(directory, fileName);
            if (!IsInsideInvoicesRoot(path, appSupport)) return;
            try { if (File.Exists(path)) File.Delete(path); } catch { }
        }
    }
}
