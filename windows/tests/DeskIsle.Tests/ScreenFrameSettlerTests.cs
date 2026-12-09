using System;
using System.Collections.Generic;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>
    /// 帧稳定确认（<see cref="ScreenFrameSettler"/>）。
    ///
    /// 背景：唤醒 / 缩放切换的过渡期，屏幕几何会先报中间态再落到最终值。
    /// 把中间态当新分辨率立即重映射并落盘，尺寸会被永久改坏（高度只缩不放）
    /// —— 症状就是「开屏后分区大小又变了」。口径：只有「连续两次观察一致且
    /// ≠ 稳定基线」才算确认换档。
    ///
    /// ⚠️ 与 mac <c>DeskIsleCore/ScreenFrameSettler.swift</c> 同一份规则，用例一一对应。
    /// </summary>
    public class ScreenFrameSettlerTests
    {
        /// <summary>用轻量结构代替 Rectangle，确保规则与平台几何类型无关。</summary>
        private readonly struct F : IEquatable<F>
        {
            public readonly double W;
            public readonly double H;

            public F(double w, double h)
            {
                W = w;
                H = h;
            }

            public bool Equals(F other) => Math.Abs(W - other.W) < 1e-9 && Math.Abs(H - other.H) < 1e-9;
            public override bool Equals(object? obj) => obj is F other && Equals(other);
            public override int GetHashCode() => HashCode.Combine(W, H);

            public static bool operator ==(F a, F b) => a.Equals(b);
            public static bool operator !=(F a, F b) => !a.Equals(b);
        }

        private static Dictionary<string, F> Base() => new()
        {
            ["A"] = new F(1920, 1200),
            ["B"] = new F(1920, 1080),
        };

        // MARK: - 无变化

        [Fact]
        public void NoChangeProducesNothing()
        {
            var b = Base();
            var d = ScreenFrameSettler.Decide(b, b, b);
            Assert.Empty(d.Confirmed);
            Assert.Empty(d.ChangedKeys);
            Assert.False(d.Transitioning);
        }

        // MARK: - 过渡态（关键：一个字节都不许写）

        [Fact]
        public void FirstSightingOfChangeIsTransitioningOnly()
        {
            var b = Base();
            var now = new Dictionary<string, F> { ["A"] = new F(1680, 1050), ["B"] = b["B"] };
            var d = ScreenFrameSettler.Decide(b, b, now);

            Assert.True(d.Transitioning, "第一次看到变化只能算过渡，不能确认");
            Assert.Empty(d.Confirmed);
            Assert.Equal(new[] { "A" }, d.ChangedKeys);
        }

        [Fact]
        public void FlipFlopStaysTransitioning()
        {
            var b = Base();
            var f1 = new Dictionary<string, F> { ["A"] = new F(1680, 1050), ["B"] = b["B"] };
            var f2 = new Dictionary<string, F> { ["A"] = new F(1440, 900), ["B"] = b["B"] };
            var d = ScreenFrameSettler.Decide(b, f1, f2);

            Assert.True(d.Transitioning);
            Assert.Empty(d.Confirmed);
            Assert.Equal(new[] { "A" }, d.ChangedKeys);
        }

        // MARK: - 确认换档

        [Fact]
        public void StableChangeIsConfirmedWithTrueOldValue()
        {
            var b = Base();
            var now = new Dictionary<string, F> { ["A"] = new F(1680, 1050), ["B"] = b["B"] };
            var d = ScreenFrameSettler.Decide(b, now, now);

            Assert.False(d.Transitioning);
            Assert.Equal(new[] { "A" }, d.ChangedKeys);
            Assert.True(d.Confirmed.ContainsKey("A"));
            Assert.Equal(new F(1920, 1200), d.Confirmed["A"].Old);   // old 必须是基线，不是上次观察
            Assert.Equal(new F(1680, 1050), d.Confirmed["A"].New);
            Assert.False(d.Confirmed.ContainsKey("B"));
        }

        [Fact]
        public void OnlyChangedScreensAreConfirmed()
        {
            var b = Base();
            var now = new Dictionary<string, F> { ["A"] = b["A"], ["B"] = new F(1440, 900) };
            var d = ScreenFrameSettler.Decide(b, now, now);

            Assert.Equal(new[] { "B" }, d.ChangedKeys);
            Assert.True(d.Confirmed.ContainsKey("B"));
            Assert.False(d.Confirmed.ContainsKey("A"));
        }

        // MARK: - 插拔

        [Fact]
        public void NewScreenIsChangedButHasNoOldValue()
        {
            var b = Base();
            var now = Base();
            now["C"] = new F(2560, 1440);
            var d = ScreenFrameSettler.Decide(b, now, now);

            Assert.Equal(new[] { "C" }, d.ChangedKeys);
            Assert.Empty(d.Confirmed);   // 新屏没有旧几何，不能产出重映射对
            Assert.False(d.Transitioning);
        }

        [Fact]
        public void UnpluggedScreenIsIgnored()
        {
            var b = Base();
            var current = new Dictionary<string, F> { ["A"] = b["A"] };
            var d = ScreenFrameSettler.Decide(b, current, current);

            Assert.Empty(d.Confirmed);
            Assert.Empty(d.ChangedKeys);
            Assert.False(d.Transitioning);
        }

        // MARK: - 过渡中回到原值

        [Fact]
        public void ReturnToBaselineAfterTransientConfirmsNothing()
        {
            // 中间态 1680 → 又回到 1920：changedKeys 为空 → 调用方既不落盘也不安排确认。
            // （Transitioning 仍为 true，因为与上次观察不同；行为闸门是 ChangedKeys 非空。）
            var b = Base();
            var mid = new Dictionary<string, F> { ["A"] = new F(1680, 1050), ["B"] = b["B"] };
            var d = ScreenFrameSettler.Decide(b, mid, b);

            Assert.True(d.Transitioning);
            Assert.Empty(d.ChangedKeys);
            Assert.Empty(d.Confirmed);
        }
    }
}
