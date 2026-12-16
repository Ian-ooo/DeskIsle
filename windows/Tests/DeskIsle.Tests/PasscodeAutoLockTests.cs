using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    public class PasscodeAutoLockTests
    {
        // 与 mac PasscodeAutoLockTests / crosscheck 共用同一组字面量。
        [Theory]
        [InlineData(0, 0, false)]
        [InlineData(9999, 0, false)]
        [InlineData(119, 2, false)]
        [InlineData(120, 2, true)]
        [InlineData(179, 3, false)]
        [InlineData(180, 3, true)]
        [InlineData(299, 5, false)]
        [InlineData(300, 5, true)]
        [InlineData(-1, 5, false)]
        public void ShouldLockBoundary(double idle, int minutes, bool expected)
            => Assert.Equal(expected, PasscodeAutoLock.ShouldLock(idle, minutes));

        [Fact]
        public void DisabledNeverLocks()
            => Assert.False(PasscodeAutoLock.ShouldLock(86400, 0));

        [Theory]
        [InlineData(-1, 2)]
        [InlineData(0, 0)]
        [InlineData(2, 2)]
        [InlineData(3, 3)]
        [InlineData(5, 5)]
        [InlineData(7, 2)]
        [InlineData(10, 2)]
        [InlineData(11, 2)]
        [InlineData(999, 2)]
        public void NormalizeFallsBackToDefault(int input, int expected)
            => Assert.Equal(expected, PasscodeAutoLock.Normalize(input));

        [Fact]
        public void DefaultIsTwoMinutes() => Assert.Equal(2, PasscodeAutoLock.DefaultMinutes);
    }
}
