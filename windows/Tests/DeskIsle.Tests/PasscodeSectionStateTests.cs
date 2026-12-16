using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    /// <summary>已设密码后显示三行管理，未设密码只显示设置行。两组不同时出现。</summary>
    public class PasscodeSectionStateTests
    {
        [Theory]
        [InlineData(false, true, false)]
        [InlineData(true, false, true)]
        public void SetRowAndManageRowsAreExclusive(bool has, bool showSet, bool showManage)
        {
            Assert.Equal(showSet, PasscodeSectionState.ShowSetRow(has));
            Assert.Equal(showManage, PasscodeSectionState.ShowManageRows(has));
            Assert.NotEqual(PasscodeSectionState.ShowSetRow(has), PasscodeSectionState.ShowManageRows(has));
        }
    }
}
