using System.Collections.Generic;
using System.Text.Json;
using DeskIsle.Models;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// Mac 与 Windows 读写同一份 Schema v1。屏归属、创建屏、密码哈希和未知字段往返后还在。
    /// </summary>
    public class SchemaCompatibilityTests
    {
        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            WriteIndented = true,
            PropertyNameCaseInsensitive = true
        };

        [Fact]
        public void ScreenIdentityFields_SurviveWindowsRoundTrip()
        {
            // mac 写入的分区：稳定归属键 + 创建屏键，两者可能不同（用户拖过屏）
            const string json = """
            {
              "id": "p1",
              "type": "portal",
              "screenKey": "uuid:AAAA-1111",
              "createdScreenKey": "uuid:BBBB-2222",
              "screenId": 2,
              "x": 100,
              "y": 200,
              "width": 364,
              "height": 500
            }
            """;

            var model = JsonSerializer.Deserialize<PartitionModel>(json, JsonOptions)!;
            Assert.Equal("uuid:AAAA-1111", model.ScreenKey);
            Assert.Equal("uuid:BBBB-2222", model.CreatedScreenKey);

            var written = JsonSerializer.SerializeToNode(model, JsonOptions)!.ToJsonString(JsonOptions);
            var back = JsonSerializer.Deserialize<PartitionModel>(written, JsonOptions)!;
            Assert.Equal("uuid:AAAA-1111", back.ScreenKey);
            Assert.Equal("uuid:BBBB-2222", back.CreatedScreenKey);
        }

        [Fact]
        public void PasscodeHash_FromMac_StillVerifiesAfterRoundTrip()
        {
            // mac 写入的密码哈希，Windows 读进来后必须还能用同一个 PIN 解锁
            // （这是配置互导后密码仍有效的前提）。
            const string vector = "v1$100000$000102030405060708090a0b0c0d0e0f$869e6c8350c5beb0acc399fbaac3b60d220433896b26a647734d0d8f1586e1fa";
            const string json = $$"""
            { "id": "p9", "type": "notes", "passcodeHash": "{{vector}}" }
            """;

            var model = JsonSerializer.Deserialize<PartitionModel>(json, JsonOptions)!;
            Assert.Equal(vector, model.PasscodeHash);
            Assert.True(PasscodeState.Instance.IsProtected(model));
            Assert.True(PasscodeHash.Verify("1234", model.PasscodeHash!));
            Assert.False(PasscodeHash.Verify("0000", model.PasscodeHash!));

            var written = JsonSerializer.SerializeToNode(model, JsonOptions)!.ToJsonString(JsonOptions);
            var back = JsonSerializer.Deserialize<PartitionModel>(written, JsonOptions)!;
            Assert.True(PasscodeHash.Verify("1234", back.PasscodeHash!));
        }

        [Fact]
        public void FutureUnknownField_SurvivesViaExtensionData()
        {
            // 还没建模的字段也必须原样留着。
            const string json = """
            { "id": "p2", "type": "notes", "screenKey": "uuid:CCCC", "somethingNew": "keep-me" }
            """;

            var model = JsonSerializer.Deserialize<PartitionModel>(json, JsonOptions)!;
            Assert.NotNull(model.ExtraData);
            Assert.True(model.ExtraData.ContainsKey("somethingNew"));

            var written = JsonSerializer.SerializeToNode(model, JsonOptions)!.ToJsonString(JsonOptions);
            using var doc = JsonDocument.Parse(written);
            Assert.Equal("keep-me", doc.RootElement.GetProperty("somethingNew").GetString());
        }

        [Fact]
        public void InvoicePartition_UnknownFieldsSurviveRoundTrip()
        {
            const string json = """
            {
              "id": "inv1",
              "type": "invoice",
              "folderPath": "/tmp/invoices/inv1",
              "invoiceFilter": "unreimbursed",
              "invoices": [
                { "id": "i1", "fileName": "a.pdf", "title": "星河", "amount": 12.5, "futureFlag": "keep" }
              ],
              "somethingNew": "keep-me"
            }
            """;
            var model = JsonSerializer.Deserialize<PartitionModel>(json, JsonOptions)!;
            Assert.Equal("invoice", model.Type);
            Assert.Equal("unreimbursed", model.InvoiceFilter);
            Assert.NotNull(model.Invoices);
            Assert.Equal("星河", model.Invoices![0].Title);
            Assert.True(model.Invoices[0].ExtraData!.ContainsKey("futureFlag"));
            Assert.True(model.ExtraData!.ContainsKey("somethingNew"));

            var written = JsonSerializer.SerializeToNode(model, JsonOptions)!.ToJsonString(JsonOptions);
            using var doc = JsonDocument.Parse(written);
            Assert.Equal("keep-me", doc.RootElement.GetProperty("somethingNew").GetString());
            Assert.Equal("keep", doc.RootElement.GetProperty("invoices")[0].GetProperty("futureFlag").GetString());
        }

        [Fact]
        public void LogicalSizeByScreenTable_SurvivesDictionaryRoundTrip()
        {
            // logicalSizeByScreen 是按屏表。Windows 的 Settings
            // 是 Dictionary<string, object>，读进来是 JsonElement，写回必须原样。
            var table = new Dictionary<string, object>
            {
                ["uuid:AAAA"] = JsonSerializer.SerializeToNode(
                    new Dictionary<string, int> { ["width"] = 1680, ["height"] = 1050 })!,
                ["uuid:BBBB"] = JsonSerializer.SerializeToNode(
                    new Dictionary<string, int> { ["width"] = 1920, ["height"] = 1200 })!,
            };
            var settings = new Dictionary<string, object> { ["logicalSizeByScreen"] = table };

            var written = JsonSerializer.SerializeToNode(settings, JsonOptions)!.ToJsonString(JsonOptions);
            var back = JsonSerializer.Deserialize<Dictionary<string, object>>(written, JsonOptions)!;
            Assert.True(back.ContainsKey("logicalSizeByScreen"));

            var elem = Assert.IsType<JsonElement>(back["logicalSizeByScreen"]);
            Assert.Equal(1050, elem.GetProperty("uuid:AAAA").GetProperty("height").GetInt32());
            Assert.Equal(1920, elem.GetProperty("uuid:BBBB").GetProperty("width").GetInt32());
        }
    }
}
