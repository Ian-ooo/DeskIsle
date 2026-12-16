#!/bin/bash
# DeskIsle macOS 本地部署：打包 → 校验 → 备份旧程序 → 替换 → 重启 → 复核
#
# 用法：
#   cd mac && bash deploy-local.sh
#
# 流程（以后打包一律走本脚本，不再手动拼步骤）：
#   1. touch 源文件（SwiftPM 按 mtime 判重编，不 touch 会「0.3s 假成功」）
#   2. build-app.sh（测试 → release 编译 → 签名）
#   3. 产物校验（存在 + 可选字节级字符串断言）
#   4. 备份当前 /Applications/DeskIsle.app 到 ~/Documents/DeskIsle.app.backup-<时间戳>
#   5. 优雅退出运行中的 DeskIsle（SIGTERM → 等 → 必要时 SIGKILL）
#   6. trash 旧 app → 复制新 app → codesign --verify --strict
#   7. open 新程序
#   8. libproc 复核：进程结构内 pid 一致 + 启动时间 > 产物 mtime（防止「还是旧进程」假成功）
#
# 可选：改功能后用环境变量做字节级断言（中文串 >20 字节才可靠；注释不进二进制，别拿注释串验证）：
#   DESKISLE_EXPECT_PRESENT="所有分区自适应高度" \
#   DESKISLE_EXPECT_ABSENT="所有分区自适应宽高" bash deploy-local.sh
#   多个串用 | 分隔。
#
# 签名：默认 ad-hoc（每次重建授权可能失效）。要保住辅助功能/输入监控授权，先建
#       「DeskIsle Dev」自签代码签名证书，再用 DESKISLE_SIGN_IDENTITY="DeskIsle Dev" bash deploy-local.sh
set -euo pipefail
cd "$(dirname "$0")"

APP="/Applications/DeskIsle.app"
# 打包产物统一放仓库根 dist/（build-app.sh 已改为输出到那里）。
DIST="$(cd .. && pwd)/dist/DeskIsle.app"
BIN="$DIST/Contents/MacOS/DeskIsle"
BACKUP_ROOT="$HOME/Documents"

echo "==> 1/8  touch 源文件（避免 SwiftPM mtime 假编译）"
touch Sources/DeskIsle/*.swift Sources/DeskIsleCore/*.swift Sources/DeskIsleLayout/*.swift

echo "==> 2/8  打包 release（测试 → 编译 → 签名）"
bash build-app.sh

echo "==> 3/8  产物校验"
test -x "$BIN"
BIN_MTIME=$(stat -f %m "$BIN")
echo "    binary mtime = $(date -r "$BIN_MTIME" '+%H:%M:%S')"
python3 - "$BIN" <<'PY'
import os, sys
data = open(sys.argv[1], 'rb').read()
def split(key):
    return [s for s in os.environ.get(key, '').split('|') if s]
present, absent = split('DESKISLE_EXPECT_PRESENT'), split('DESKISLE_EXPECT_ABSENT')
bad = False
for s in present:
    n = data.count(s.encode())
    print(f"    PRESENT {s!r}: {n}")
    if n == 0:
        bad = True
for s in absent:
    n = data.count(s.encode())
    print(f"    ABSENT  {s!r}: {n}")
    if n != 0:
        bad = True
if bad:
    print("    x 字节级校验失败，停止部署", file=sys.stderr)
    sys.exit(1)
if not present and not absent:
    print("    (未设置字节级断言，仅校验产物存在与可执行)")
PY

echo "==> 4/8  备份旧程序"
STAMP=$(date '+%Y%m%d-%H%M%S')
if [ -e "$APP" ]; then
    BACKUP="$BACKUP_ROOT/DeskIsle.app.backup-$STAMP"
    cp -a "$APP" "$BACKUP"
    echo "    已备份到 $BACKUP"
else
    echo "    (本机未安装旧程序，跳过备份)"
fi

echo "==> 5/8  优雅退出旧进程"
python3 - "$APP/" <<'PY'
import ctypes, ctypes.util, os, signal, struct, sys, time
needle = sys.argv[1].encode()
libc = ctypes.CDLL(ctypes.util.find_library('c') or '/usr/lib/libc.dylib')
buf = ctypes.create_string_buffer(8192)
n = libc.proc_listpids(1, 0, buf, 8192)  # PROC_ALL_PIDS = 1
pids = struct.unpack_from('<%di' % (n // 4), buf) if n > 0 else []
targets = []
for pid in pids:
    pb = ctypes.create_string_buffer(4096)
    if libc.proc_pidpath(pid, pb, 4096) > 0 and needle in pb.value:
        targets.append(pid)
for pid in targets:
    print(f"    SIGTERM {pid}")
    os.kill(pid, signal.SIGTERM)
for pid in targets:
    for _ in range(50):
        if libc.proc_pidpath(pid, ctypes.create_string_buffer(4096), 4096) <= 0:
            break
        time.sleep(0.1)
    else:
        print(f"    PID {pid} 未退出，SIGKILL")
        os.kill(pid, signal.SIGKILL)
if not targets:
    print("    (无运行中的 DeskIsle)")
PY

echo "==> 6/8  替换 /Applications/DeskIsle.app"
if [ -e "$APP" ]; then
    /usr/bin/trash "$APP"
fi
cp -a "$DIST" "$APP"
codesign --verify --strict "$APP"
echo "    签名校验通过"

echo "==> 7/8  启动新程序"
open "$APP"

echo "==> 8/8  复核运行进程（结构内 pid 一致 + 启动时间 > 产物 mtime）"
python3 - "$APP/" "$BIN_MTIME" <<'PY'
import ctypes, ctypes.util, struct, sys, time
needle, mtime = sys.argv[1].encode(), int(sys.argv[2])

class ProcBsdInfo(ctypes.Structure):
    # sys/proc_info.h: proc_bsdinfo；pbi_pid @12，pbi_start_tvsec @120，sizeof=136
    _fields_ = [
        ('flags', ctypes.c_uint32), ('status', ctypes.c_uint32), ('xstatus', ctypes.c_uint32),
        ('pid', ctypes.c_uint32), ('ppid', ctypes.c_uint32), ('uid', ctypes.c_uint32),
        ('gid', ctypes.c_uint32), ('ruid', ctypes.c_uint32), ('rgid', ctypes.c_uint32),
        ('svuid', ctypes.c_uint32), ('svgid', ctypes.c_uint32), ('rfu', ctypes.c_uint32),
        ('comm', ctypes.c_char * 16), ('name', ctypes.c_char * 32),
        ('nfiles', ctypes.c_uint32), ('pgid', ctypes.c_uint32), ('pjobc', ctypes.c_uint32),
        ('tdev', ctypes.c_uint32), ('tpgid', ctypes.c_uint32), ('nice', ctypes.c_int32),
        ('start', ctypes.c_uint64), ('start_usec', ctypes.c_uint64),
    ]

libc = ctypes.CDLL(ctypes.util.find_library('c') or '/usr/lib/libc.dylib')
info = ProcBsdInfo()
buf = ctypes.create_string_buffer(8192)
found = False
for _ in range(30):  # open 后进程可能晚一拍才起来，轮询等待
    n = libc.proc_listpids(1, 0, buf, 8192)
    pids = struct.unpack_from('<%di' % (n // 4), buf) if n > 0 else []
    for pid in pids:
        pb = ctypes.create_string_buffer(4096)
        if libc.proc_pidpath(pid, pb, 4096) <= 0 or needle not in pb.value:
            continue
        found = True
        size = ctypes.c_int(ctypes.sizeof(info))
        if libc.proc_pidinfo(pid, 3, 0, ctypes.byref(info), size) <= 0:  # PROC_PIDTBSDINFO = 3
            print(f"    PID {pid}: 读取进程信息被拒（flavor=3）")
            continue
        if info.pid != pid:
            print(f"    PID {pid}: 结构内 pid={info.pid} 不匹配，数据错位，不采信")
            continue
        start = info.start
        ok = start >= mtime
        print(f"    PID {pid} 启动 {time.strftime('%H:%M:%S', time.localtime(start))}"
              f"  产物 {time.strftime('%H:%M:%S', time.localtime(mtime))}"
              f"  -> {'NEW OK 新程序' if ok else 'OLD 仍是旧程序'}")
        if not ok:
            sys.exit(1)
        sys.exit(0)
    time.sleep(0.1)
if not found:
    print("    x 未找到运行中的 DeskIsle 进程", file=sys.stderr)
    sys.exit(1)
print("    x 无法确认进程身份", file=sys.stderr)
sys.exit(1)
PY

echo ""
echo "部署完成：/Applications/DeskIsle.app"
echo "注意：ad-hoc 签名下若辅助功能/输入监控授权失效，请到 系统设置 → 隐私与安全性 重新勾选 DeskIsle。"
