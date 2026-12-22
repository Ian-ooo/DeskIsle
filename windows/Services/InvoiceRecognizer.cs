using System;
using System.IO;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading.Tasks;
using DeskIsle.Services;
using Windows.Data.Pdf;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage;
using Windows.Storage.Streams;

namespace DeskIsle.Services
{
    /// <summary>
    /// Windows 本机尽力识别。PDF 先渲成图再 OCR（.NET 没有稳定的文本层 API）。
    /// 缺中文 OCR 语言包或识别失败时返回空草稿。
    /// </summary>
    public static class InvoiceRecognizer
    {
        public static InvoiceFields.Draft Recognize(string filePath)
        {
            try
            {
                return RecognizeAsync(filePath).GetAwaiter().GetResult();
            }
            catch
            {
                return new InvoiceFields.Draft();
            }
        }

        public static async Task<InvoiceFields.Draft> RecognizeAsync(string filePath)
        {
            string text = await ExtractTextAsync(filePath).ConfigureAwait(false);
            return InvoiceFields.Extract(text);
        }

        public static async Task<string> ExtractTextAsync(string filePath)
        {
            if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath)) return "";
            try
            {
                string ext = Path.GetExtension(filePath).ToLowerInvariant();
                SoftwareBitmap? bitmap = ext == ".pdf"
                    ? await RenderPdfFirstPageAsync(filePath).ConfigureAwait(false)
                    : await DecodeImageAsync(filePath).ConfigureAwait(false);
                if (bitmap == null) return "";
                return await OcrAsync(bitmap).ConfigureAwait(false);
            }
            catch
            {
                return "";
            }
        }

        static async Task<SoftwareBitmap?> DecodeImageAsync(string path)
        {
            var file = await StorageFile.GetFileFromPathAsync(path);
            using IRandomAccessStream stream = await file.OpenAsync(FileAccessMode.Read);
            var decoder = await BitmapDecoder.CreateAsync(stream);
            return await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
        }

        public static async Task<SoftwareBitmap?> RenderPdfFirstPageAsync(string path)
        {
            var file = await StorageFile.GetFileFromPathAsync(path);
            var doc = await PdfDocument.LoadFromFileAsync(file);
            if (doc.PageCount == 0) return null;
            using var page = doc.GetPage(0);
            using var stream = new InMemoryRandomAccessStream();
            var options = new PdfPageRenderOptions { DestinationWidth = 1200 };
            await page.RenderToStreamAsync(stream, options);
            stream.Seek(0);
            var decoder = await BitmapDecoder.CreateAsync(stream);
            return await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
        }

        static async Task<string> OcrAsync(SoftwareBitmap bitmap)
        {
            var engine = OcrEngine.TryCreateFromUserProfileLanguages()
                         ?? OcrEngine.TryCreateFromLanguage(new Windows.Globalization.Language("zh-Hans"))
                         ?? OcrEngine.TryCreateFromLanguage(new Windows.Globalization.Language("en"));
            if (engine == null) return "";
            if (bitmap.BitmapPixelFormat != BitmapPixelFormat.Bgra8 || bitmap.BitmapAlphaMode != BitmapAlphaMode.Premultiplied)
            {
                bitmap = SoftwareBitmap.Convert(bitmap, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
            }
            var result = await engine.RecognizeAsync(bitmap);
            return result?.Text ?? "";
        }
    }
}
