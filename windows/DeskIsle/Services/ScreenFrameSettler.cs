using System.Collections.Generic;

namespace DeskIsle.Services
{
    /// <summary>
    /// **帧稳定确认**：换分辨率 / 唤醒过渡的判定闸门（两端口径，与 mac
    /// <c>DeskIsleCore/ScreenFrameSettler.swift</c> 同一份规则）。
    ///
    /// ## 为什么需要它
    /// 唤醒 / 缩放档位切换时，屏幕几何会先报**中间态**再落到最终值
    /// （mac 上是 EDID 握手 1.0~1.8s，Windows 上 <c>DisplaySettingsChanged</c>
    /// 会在过渡期连发多次）。如果看到一次几何变化就立刻做宽度重映射 / 高度
    /// 夹取并落盘，尺寸会被中间态永久改坏 —— 高度是「只缩不放」，中间态夹掉
    /// 的再也回不来，症状就是「唤醒后分区大小又变了」。
    ///
    /// ## 判据（调用方 App.xaml.cs 与 mac AppDelegate 同口径）
    /// - 本次观察 == 上次观察（连续两次一致）且 ≠ 稳定基线 → **确认**换档，
    ///   返回每屏 <c>(旧, 新)</c> 供重映射；
    /// - 本次观察 != 上次观察 → **仍在过渡**，只登记、推迟确认，配置一个字节都不写；
    /// - 基线里没有的键（新插的屏）→ 计入 <see cref="Decision{TKey,TFrame}.ChangedKeys"/>
    ///   但**不产生 Confirmed**（没有「旧值」可映射），由调用方在稳定后把基线整体
    ///   采纳为当前几何；
    /// - 基线里多出来的键（拔掉的屏）不在本判定里处理 —— 调用方按需清理。
    ///
    /// 纯字典运算、不碰任何 Windows API —— 可进 <c>DeskIsle.Tests</c>。
    /// </summary>
    public static class ScreenFrameSettler
    {
        public sealed class Decision<TKey, TFrame> where TKey : notnull
        {
            /// <summary>确认换档的屏 → (旧几何, 新几何)。只有「连续两次一致且 ≠ 基线」才非空。</summary>
            public Dictionary<TKey, (TFrame Old, TFrame New)> Confirmed { get; } = new();

            /// <summary>几何仍在变（本次观察与上次不一致）→ 调用方必须推迟一切落盘动作。</summary>
            public bool Transitioning { get; set; }

            /// <summary>与稳定基线不同的键（含新插屏、含未确认的过渡态）。</summary>
            public HashSet<TKey> ChangedKeys { get; } = new();
        }

        public static Decision<TKey, TFrame> Decide<TKey, TFrame>(
            IReadOnlyDictionary<TKey, TFrame> stable,
            IReadOnlyDictionary<TKey, TFrame> lastObserved,
            IReadOnlyDictionary<TKey, TFrame> current)
            where TKey : notnull
            where TFrame : notnull
        {
            var d = new Decision<TKey, TFrame>();

            foreach (var pair in current)
            {
                if (!stable.TryGetValue(pair.Key, out var old) || !old.Equals(pair.Value))
                    d.ChangedKeys.Add(pair.Key);
            }

            d.Transitioning = !FramesEqual(lastObserved, current);

            if (!d.Transitioning)
            {
                foreach (var key in d.ChangedKeys)
                {
                    if (stable.TryGetValue(key, out var old))
                        d.Confirmed[key] = (old, current[key]);
                }
            }

            return d;
        }

        private static bool FramesEqual<TKey, TFrame>(
            IReadOnlyDictionary<TKey, TFrame> a,
            IReadOnlyDictionary<TKey, TFrame> b)
            where TKey : notnull
            where TFrame : notnull
        {
            if (a.Count != b.Count) return false;
            foreach (var pair in a)
            {
                if (!b.TryGetValue(pair.Key, out var other)) return false;
                if (!pair.Value.Equals(other)) return false;
            }
            return true;
        }
    }
}
