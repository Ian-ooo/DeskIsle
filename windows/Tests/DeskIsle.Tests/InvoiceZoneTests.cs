using System;
using System.Collections.Generic;
using System.IO;
using DeskIsle.Models;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    public class InvoiceZoneTests
    {
        [Fact]
        public void Extract_ReadsVatInvoiceDraft()
        {
            const string text = """
            电子发票
            发票号码 2431200000001280
            购买方
            名称：上海星河科技有限公司
            纳税人识别号 91310000MA1K00000X
            开票日期 2026年12月08日
            货物或应税劳务 技术服务费
            金额 1207.55
            税额 72.45
            价税合计（小写）¥1,280.00
            """;
            var draft = InvoiceFields.Extract(text);
            Assert.Equal("上海星河科技有限公司", draft.Title);
            Assert.Equal(1280.00, draft.Amount);
            Assert.Equal("2026-12-08", draft.Date);
            Assert.Equal("2431200000001280", draft.Number);
        }

        [Fact]
        public void Extract_DoesNotTakeTaxAsTotal()
        {
            var draft = InvoiceFields.Extract("税额 ¥72.45\n价税合计 ¥1,280.00");
            Assert.Equal(1280.00, draft.Amount);
        }

        [Fact]
        public void Extract_EmptyWhenNothingRecognized()
        {
            Assert.True(InvoiceFields.Extract("随手拍的一张纸").IsEmpty);
        }

        [Fact]
        public void Extract_AmountWithoutThousandsSeparator()
        {
            var draft = InvoiceFields.Extract("价税合计（大写）\n（小写） ¥2703.00");
            Assert.Equal(2703.00, draft.Amount);
        }

        [Fact]
        public void Extract_TitleWhenBuyerLabelIsSplitByOCR()
        {
            const string text = """
            购
            买
            名称：泰和泰（北京）律师事务所
            方
            销售方
            名称：唯品会（简阳）电子商务有限公司
            开票日期：
            2026年12月21日
            （小写） ¥2703.00
            """;
            var draft = InvoiceFields.Extract(text);
            Assert.Equal("泰和泰（北京）律师事务所", draft.Title);
            Assert.Equal(2703.00, draft.Amount);
            Assert.Equal("2026-12-21", draft.Date);
        }

        [Fact]
        public void Extract_InvoiceNumberWhenLabelAndValueAreSplitByOCR()
        {
            const string text = """
            发票号码：
            开票日期：
            26517000000946493200
            2026年12月21日
            """;
            Assert.Equal("26517000000946493200", InvoiceFields.Extract(text).Number);
        }

        [Fact]
        public void Extract_PaperInvoiceNumberCombinesCodeAndNumber()
        {
            const string text = """
            发票代码：011002000311
            发票号码：12345678
            """;
            Assert.Equal("011002000311-12345678", InvoiceFields.Extract(text).Number);
        }

        [Fact]
        public void Duplicate_UsesInvoiceNumber()
        {
            var items = new List<InvoiceItem>
            {
                new() { Id = "1", FileName = "photo.jpg", ContentHash = "aaa", InvoiceNumber = "26517000000946493200" },
                new() { Id = "2", FileName = "scan.pdf", ContentHash = "bbb", InvoiceNumber = "26517000000946493200" }
            };
            Assert.Equal("1", InvoiceCatalog.DuplicateNumber("26517000000946493200", items, "2")!.Id);
            Assert.Null(InvoiceCatalog.DuplicateNumber("", items));
            Assert.Null(InvoiceCatalog.Duplicate("ccc", items));
        }

        [Fact]
        public void DisplayTitle_FallsBackToFileName()
        {
            Assert.Equal("ticket.pdf", InvoiceCatalog.DisplayTitle("", "ticket.pdf"));
            Assert.Equal("星河", InvoiceCatalog.DisplayTitle("星河", "ticket.pdf"));
        }

        [Fact]
        public void FilterSortAndMonthlyTotal()
        {
            var items = new List<InvoiceItem>
            {
                new() { Id = "1", FileName = "a.pdf", Amount = 100, Date = "2026-12-08" },
                new() { Id = "2", FileName = "b.pdf", Amount = 50, Date = "2026-12-09", Reimbursed = true },
                new() { Id = "3", FileName = "c.pdf", Amount = 20, Date = "2026-11-01" },
                new() { Id = "4", FileName = "d.pdf" }
            };
            Assert.Equal(3, InvoiceCatalog.Visible(items, "unreimbursed", "", "date", "desc").Count);
            Assert.Single(InvoiceCatalog.Visible(items, "reimbursed", "", "date", "desc"));
            Assert.Equal(100, InvoiceCatalog.MonthlyUnreimbursedTotal(items, new DateTime(2026, 12, 22)));

            var byDate = InvoiceCatalog.Sorted(items, "date", "desc");
            Assert.Equal(new[] { "2", "1", "3", "4" }, byDate.ConvertAll(i => i.Id));
            var byAmount = InvoiceCatalog.Sorted(items, "amount", "desc");
            Assert.Equal("1", byAmount[0].Id);
            Assert.Equal("4", byAmount[3].Id);
        }

        [Fact]
        public void Import_MovesOriginalAndDetectsDuplicate()
        {
            string root = Path.Combine(Path.GetTempPath(), "deskisle-invoice-" + Guid.NewGuid().ToString("N"));
            string support = Path.Combine(root, "support");
            string sourceDir = Path.Combine(root, "src");
            Directory.CreateDirectory(sourceDir);
            try
            {
                string source = Path.Combine(sourceDir, "ticket.pdf");
                File.WriteAllText(source, "invoice-bytes");
                string zone = InvoiceStore.CreateZoneDirectory(support, "zone-1");

                var first = InvoiceStore.ImportFile(source, zone, Array.Empty<InvoiceItem>());
                Assert.Equal(InvoiceStore.ImportKind.Imported, first.Kind);
                Assert.False(File.Exists(source));
                Assert.True(File.Exists(Path.Combine(zone, first.FileName)));

                string again = Path.Combine(sourceDir, "ticket-again.pdf");
                File.WriteAllText(again, "invoice-bytes");
                var existing = new[] { new InvoiceItem { FileName = first.FileName, ContentHash = first.Hash } };
                var second = InvoiceStore.ImportFile(again, zone, existing);
                Assert.Equal(InvoiceStore.ImportKind.Duplicate, second.Kind);
                Assert.True(File.Exists(again));
            }
            finally
            {
                try { Directory.Delete(root, true); } catch { }
            }
        }

        [Fact]
        public void Delete_OnlyTouchesAppInvoiceDirectory()
        {
            string support = Path.Combine(Path.GetTempPath(), "deskisle-support-" + Guid.NewGuid().ToString("N"));
            try
            {
                string zone = InvoiceStore.CreateZoneDirectory(support, "z");
                File.WriteAllText(Path.Combine(zone, "a.pdf"), "x");
                Assert.True(InvoiceStore.IsInsideInvoicesRoot(zone, support));
                Assert.False(InvoiceStore.IsInsideInvoicesRoot(Path.Combine(Path.GetTempPath(), "elsewhere"), support));
                InvoiceStore.DeleteZoneFiles(zone, support);
                Assert.False(Directory.Exists(zone));
            }
            finally
            {
                try { Directory.Delete(support, true); } catch { }
            }
        }

        [Fact]
        public void Delete_CustomFolderKeepsUnrelatedFiles()
        {
            string root = Path.Combine(Path.GetTempPath(), "deskisle-custom-" + Guid.NewGuid().ToString("N"));
            string support = Path.Combine(root, "support");
            string custom = Path.Combine(root, "user-invoices");
            Directory.CreateDirectory(custom);
            try
            {
                File.WriteAllText(Path.Combine(custom, "notes.txt"), "keep");
                File.WriteAllText(Path.Combine(custom, "a.pdf"), "invoice");
                InvoiceStore.DeleteZoneFiles(custom, support, new[] { "a.pdf" });
                Assert.True(File.Exists(Path.Combine(custom, "notes.txt")));
                Assert.False(File.Exists(Path.Combine(custom, "a.pdf")));
                Assert.True(Directory.Exists(custom));
            }
            finally
            {
                try { Directory.Delete(root, true); } catch { }
            }
        }

        [Fact]
        public void Relocate_MovesListedFiles()
        {
            string root = Path.Combine(Path.GetTempPath(), "deskisle-move-" + Guid.NewGuid().ToString("N"));
            string from = Path.Combine(root, "from");
            string to = Path.Combine(root, "to");
            Directory.CreateDirectory(from);
            try
            {
                File.WriteAllText(Path.Combine(from, "a.pdf"), "invoice");
                var mapping = InvoiceStore.RelocateFiles(from, to, new[] { "a.pdf" });
                Assert.Equal("a.pdf", mapping["a.pdf"]);
                Assert.False(File.Exists(Path.Combine(from, "a.pdf")));
                Assert.True(File.Exists(Path.Combine(to, "a.pdf")));
            }
            finally
            {
                try { Directory.Delete(root, true); } catch { }
            }
        }

        [Fact]
        public void InvoiceItem_UnknownFieldSurvivesRoundTrip()
        {
            const string json = """
            { "id": "i1", "fileName": "a.pdf", "title": "星河", "futureFlag": true }
            """;
            var item = System.Text.Json.JsonSerializer.Deserialize<InvoiceItem>(json)!;
            Assert.NotNull(item.ExtraData);
            Assert.True(item.ExtraData!.ContainsKey("futureFlag"));
            string written = System.Text.Json.JsonSerializer.Serialize(item);
            using var doc = System.Text.Json.JsonDocument.Parse(written);
            Assert.True(doc.RootElement.GetProperty("futureFlag").GetBoolean());
        }
    }
}
