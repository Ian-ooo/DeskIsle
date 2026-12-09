using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// 与 mac <c>PhysicalGeometryScaleTests</c> 一一对应的跨端口径用例。
    /// 换分辨率时所有宽度（含用户拖出的自定义宽度）都按物理毫米不变等比换算。
    /// </summary>
    public class PhysicalGeometryScaleTests
    {
        [Fact]
        public void BuiltinScale1680to1920PreservesPhysical()
        {
            var old = new PhysicalGeometryScale.Frame(16, 100, 316, 874);
            var scaled = PhysicalGeometryScale.ScaleFrame(old, 1680, 1050, 1920, 1200);
            Assert.NotNull(scaled);
            // 316 * 8/7 ≈ 361.14 → 361；874 * 8/7 ≈ 998.86 → 999
            Assert.Equal(361, scaled.Value.Width);
            Assert.Equal(999, scaled.Value.Height);
            Assert.Equal(18, scaled.Value.X);
            Assert.Equal(114, scaled.Value.Y);
        }

        [Fact]
        public void BuiltinScale1920to1680()
        {
            var old = new PhysicalGeometryScale.Frame(18, 114, 361, 999);
            var scaled = PhysicalGeometryScale.ScaleFrame(old, 1920, 1200, 1680, 1050);
            Assert.NotNull(scaled);
            Assert.Equal(316, scaled.Value.Width);
            Assert.Equal(874, scaled.Value.Height);
            Assert.Equal(16, scaled.Value.X);
            Assert.Equal(100, scaled.Value.Y);
        }

        [Fact]
        public void NoChangeWhenLogicalUnchanged()
        {
            var old = new PhysicalGeometryScale.Frame(16, 100, 316, 874);
            Assert.Null(PhysicalGeometryScale.ScaleFrame(old, 1920, 1200, 1920, 1200));
            Assert.Null(PhysicalGeometryScale.AxisFactor(1920, 1920));
        }

        [Fact]
        public void VirtualScreenFallsBackToLogicalRatio()
        {
            var old = new PhysicalGeometryScale.Frame(0, 0, 200, 100);
            var scaled = PhysicalGeometryScale.ScaleFrame(old, 1000, 800, 2000, 1600,
                oldPhysicalWidthMM: null, oldPhysicalHeightMM: null,
                newPhysicalWidthMM: 0, newPhysicalHeightMM: 0);
            Assert.NotNull(scaled);
            Assert.Equal(400, scaled.Value.Width);
            Assert.Equal(200, scaled.Value.Height);
        }

        [Fact]
        public void PhysicalMMAdjustsFactor()
        {
            Assert.Null(PhysicalGeometryScale.AxisFactor(1000, 2000, 100, 200));
            Assert.Equal(2.0, PhysicalGeometryScale.AxisFactor(1000, 1000, 200, 100)!.Value, 4);
        }

        [Fact]
        public void InvalidLogicalSkipped()
        {
            Assert.Null(PhysicalGeometryScale.AxisFactor(0, 1920));
            Assert.Null(PhysicalGeometryScale.ScaleFrame(
                new PhysicalGeometryScale.Frame(0, 0, 10, 10), 0, 0, 1920, 1200));
            var partial = PhysicalGeometryScale.ScaleFrame(
                new PhysicalGeometryScale.Frame(0, 0, 10, 10), 0, 1000, 1920, 2000);
            Assert.NotNull(partial);
            Assert.Equal(10, partial.Value.Width);
            Assert.Equal(20, partial.Value.Height);
        }

        [Fact]
        public void WidthOnlyScale()
        {
            var old = new PhysicalGeometryScale.Frame(10, 50, 100, 200);
            var scaled = PhysicalGeometryScale.ScaleFrame(old, 1000, 800, 2000, 800);
            Assert.NotNull(scaled);
            Assert.Equal(20, scaled.Value.X);
            Assert.Equal(200, scaled.Value.Width);
            Assert.Equal(50, scaled.Value.Y);
            Assert.Equal(200, scaled.Value.Height);
        }

        /// <summary>用户拖出的自定义宽度（400，非黄金值）照样等比缩放。</summary>
        [Fact]
        public void CustomWidthStillScalesToKeepPhysicalSize()
        {
            var old = new PhysicalGeometryScale.Frame(16, 100, 400, 500);
            var scaled = PhysicalGeometryScale.ScaleFrame(old, 1680, 1050, 1920, 1200);
            Assert.NotNull(scaled);
            Assert.Equal(457, scaled.Value.Width);
            Assert.Equal(571, scaled.Value.Height);
        }

        [Fact]
        public void NoStoredBaselineRecordsCurrentWithoutScalingGeometry()
        {
            var d = PhysicalGeometryScale.DecideBaseline(null, null, 1680, 1050);
            Assert.True(d.RecordBaseline);
            Assert.False(d.ScalePartitions);
        }

        [Fact]
        public void UnchangedBaselineDoesNotRewriteGeometry()
        {
            var d = PhysicalGeometryScale.DecideBaseline(1680, 1050, 1680, 1050);
            Assert.False(d.RecordBaseline);
            Assert.False(d.ScalePartitions);
        }

        [Fact]
        public void ChangedBaselineAllowsPartitionScaleAndRecords()
        {
            var d = PhysicalGeometryScale.DecideBaseline(1680, 1050, 1920, 1200);
            Assert.True(d.RecordBaseline);
            Assert.True(d.ScalePartitions);
        }

        [Fact]
        public void InvalidCurrentLogicalSkipsBaseline()
        {
            var d = PhysicalGeometryScale.DecideBaseline(null, null, 0, 0);
            Assert.False(d.RecordBaseline);
            Assert.False(d.ScalePartitions);
        }
    }
}
