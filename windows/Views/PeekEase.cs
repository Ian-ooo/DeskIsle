using System.Windows;
using System.Windows.Media.Animation;
using DeskIsle.Services;

namespace DeskIsle.Views
{
    /// <summary>
    /// 把 <see cref="PartitionSections.PeekProgress"/>（与 mac <c>PeekMotion</c> 同源的
    /// (0.25,0.05 / 0.50,1) 三次贝塞尔）接成 WPF 的 EasingFunctionBase。
    ///
    /// ⚠️ EasingMode 必须用默认的 <c>EaseIn</c>：贝塞尔曲线本身已经含了起步与收尾的缓动，
    /// 再让基类做 EaseInOut 变换等于把曲线叠一遍，又变回「先憋住再猛冲」。
    /// 折叠 / 展开 / hover peek 三者共用它，避免两条曲线叠加把观感放大。
    ///
    /// 单独成文件而不是塞进 PartitionSections.cs：后者要被 net8.0 测试工程链接编译，
    /// 不能碰 System.Windows.*。
    /// </summary>
    public sealed class PeekEase : EasingFunctionBase
    {
        protected override double EaseInCore(double normalizedTime)
            => PartitionSections.PeekProgress(normalizedTime);

        protected override Freezable CreateInstanceCore() => new PeekEase();
    }
}
