using System.Linq;
using DeskIsle.Models;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    public class PasscodeStateTests
    {
        private const string Vector = "v1$100000$000102030405060708090a0b0c0d0e0f$869e6c8350c5beb0acc399fbaac3b60d220433896b26a647734d0d8f1586e1fa";

        private static PartitionModel Protected(string id = "p1")
            => new PartitionModel { Id = id, PasscodeHash = Vector };

        [Fact]
        public void ProtectedPartitionStartsLockedAndUnlocksWithCorrectPin()
        {
            var state = new PasscodeState();
            var m = Protected();
            Assert.True(state.IsLocked(m.Id, m));
            Assert.Equal(PasscodeState.VerifyResult.Ok, state.Verify("1234", m.Id, m, out _));
            Assert.False(state.IsLocked(m.Id, m));
        }

        [Fact]
        public void WrongPinKeepsLocked()
        {
            var state = new PasscodeState();
            var m = Protected();
            Assert.Equal(PasscodeState.VerifyResult.WrongPin, state.Verify("0000", m.Id, m, out _));
            Assert.True(state.IsLocked(m.Id, m));
        }

        [Fact]
        public void FiveFailuresTriggerLockout()
        {
            var state = new PasscodeState();
            var m = Protected();
            for (var i = 0; i < 5; i++)
                state.Verify("0000", m.Id, m, out _);
            Assert.True(state.LockedSeconds(m.Id) > 0);
            // 锁定期间即使输对也不放行
            Assert.Equal(PasscodeState.VerifyResult.Locked, state.Verify("1234", m.Id, m, out var remaining));
            Assert.True(remaining > 0);
            Assert.True(state.IsLocked(m.Id, m));
        }

        [Fact]
        public void LockAfterSetClearsFailureLockoutForReset()
        {
            var state = new PasscodeState();
            var m = Protected();
            for (var i = 0; i < 5; i++)
                state.Verify("0000", m.Id, m, out _);
            Assert.True(state.LockedSeconds(m.Id) > 0);

            // 「忘记密码」重设走同一条 LockAfterSet：必须清掉递增锁定，
            // 否则新 PIN 设完仍要等 30/60 秒才能输。
            state.LockAfterSet(m.Id);
            Assert.Equal(0, state.LockedSeconds(m.Id));
            Assert.True(state.IsLocked(m.Id, m));
            Assert.Equal(PasscodeState.VerifyResult.Ok, state.Verify("1234", m.Id, m, out _));
            Assert.False(state.IsLocked(m.Id, m));
        }

        [Fact]
        public void UnprotectedPartitionIsNeverLocked()
        {
            var state = new PasscodeState();
            var m = new PartitionModel { Id = "p2" };
            Assert.False(state.IsProtected(m));
            Assert.False(state.IsLocked(m.Id, m));
            Assert.Equal(PasscodeState.VerifyResult.NoPassword, state.Verify("1234", m.Id, m, out _));
        }

        [Fact]
        public void ForgetClearsUnlockedState()
        {
            var state = new PasscodeState();
            var m = Protected();
            state.Verify("1234", m.Id, m, out _);
            Assert.False(state.IsLocked(m.Id, m));
            state.Forget(m.Id);
            Assert.True(state.IsLocked(m.Id, m));
        }

        [Fact]
        public void DifferentPartitionsAreIndependent()
        {
            var state = new PasscodeState();
            var a = Protected("a");
            var b = Protected("b");
            state.Verify("1234", "a", a, out _);
            Assert.False(state.IsLocked("a", a));
            Assert.True(state.IsLocked("b", b));
        }
    }
}
