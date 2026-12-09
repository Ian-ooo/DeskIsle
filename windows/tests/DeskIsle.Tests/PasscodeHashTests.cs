using System;
using System.Linq;
using DeskIsle.Services;
using Xunit;

namespace DeskIsle.Tests
{
    public class PasscodeHashTests
    {
        /// <summary>与 mac PasscodeHashTests / crosscheck 共用的固定向量。</summary>
        private const string Vector = "v1$100000$000102030405060708090a0b0c0d0e0f$869e6c8350c5beb0acc399fbaac3b60d220433896b26a647734d0d8f1586e1fa";

        [Fact]
        public void EncodeMatchesVector()
        {
            var salt = Enumerable.Range(0, 16).Select(i => (byte)i).ToArray();
            Assert.Equal(Vector, PasscodeHash.Encode("1234", salt));
        }

        [Fact]
        public void VerifyCorrectAndWrongPin()
        {
            Assert.True(PasscodeHash.Verify("1234", Vector));
            Assert.False(PasscodeHash.Verify("0000", Vector));
            Assert.False(PasscodeHash.Verify("1235", Vector));
        }

        [Fact]
        public void PinValidation()
        {
            Assert.True(PasscodeHash.IsValidPin("0000"));
            Assert.True(PasscodeHash.IsValidPin("9999"));
            Assert.False(PasscodeHash.IsValidPin("123"));
            Assert.False(PasscodeHash.IsValidPin("12345"));
            Assert.False(PasscodeHash.IsValidPin("12a4"));
        }

        [Fact]
        public void ParseRejectsMalformed()
        {
            Assert.False(PasscodeHash.TryParse("", out _, out _, out _));
            Assert.False(PasscodeHash.TryParse("v1$100000$00$00", out _, out _, out _));
            Assert.False(PasscodeHash.TryParse("v2$100000$000102030405060708090a0b0c0d0e0f$" + new string('0', 64), out _, out _, out _));
            Assert.False(PasscodeHash.TryParse("v1$abc$000102030405060708090a0b0c0d0e0f$" + new string('0', 64), out _, out _, out _));
            Assert.True(PasscodeHash.TryParse(Vector, out _, out _, out _));
        }

        [Fact]
        public void LockSecondsEscalatesAndCaps()
        {
            Assert.Equal(0, PasscodeHash.LockSeconds(4));
            Assert.Equal(30, PasscodeHash.LockSeconds(5));
            Assert.Equal(60, PasscodeHash.LockSeconds(6));
            Assert.Equal(120, PasscodeHash.LockSeconds(7));
            Assert.Equal(3600, PasscodeHash.LockSeconds(100));
        }
    }
}
