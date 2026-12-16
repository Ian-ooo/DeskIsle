using System;
using System.Collections.Generic;

namespace DeskIsle.Services
{
    /// <summary>
    /// 单分区「关闭」（仅隐藏窗口，不删除数据）的内存态集合。
    ///
    /// 与「按屏幽灵模式」同口径：**不落盘**，重启后全部恢复显示。
    /// 刻意独立成不碰 WPF / 文件系统的纯逻辑，好让 net8.0 测试工程链接覆盖。
    /// 之所以不写进配置：mac 端没有「单分区关闭」这个维度，写进去会变成
    /// 一个对端不认识、也不生效的死字段，破坏跨端配置契约。
    /// </summary>
    public sealed class PartitionHiddenState
    {
        private readonly HashSet<string> _ids = new(StringComparer.Ordinal);

        public int Count => _ids.Count;

        public bool IsHidden(string? id)
            => !string.IsNullOrEmpty(id) && _ids.Contains(id);

        public void SetHidden(string? id, bool hidden)
        {
            if (string.IsNullOrEmpty(id)) return;
            if (hidden) _ids.Add(id);
            else _ids.Remove(id);
        }

        public void Clear() => _ids.Clear();

        /// <summary>分区被删除 / 配置重建后清掉不存在的 id，避免集合无限增长。</summary>
        public void Prune(IEnumerable<string> aliveIds)
            => _ids.IntersectWith(new HashSet<string>(aliveIds, StringComparer.Ordinal));
    }
}
