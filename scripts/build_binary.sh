#!/bin/bash
# 编译 RemLink 服务端为单文件可执行二进制。
#
# 产物：dist/remlink（Linux，纯静态链接，可直接丢到任意 Linux 发行版运行）
#
# 为什么必须在 Docker 里编译：
#   服务端依赖 Linux 专有系统调用与内核接口（syscall.Statfs、iptables、nftables），
#   在 Windows 上 `go build` 必然失败：
#     base\restart.go:34:18: cannot use fd (variable of type int) as syscall.Handle
#     base\upgrade.go:432:16: undefined: syscall.Statfs_t
#   因此统一用 golang:alpine 容器编译，与官方 docker/Dockerfile 保持一致。
#
# 与官方 docker/init_build.sh 的对齐点：
#   - CGO_ENABLED=0        纯静态，产物不依赖 glibc/musl，可直接丢到任意 Linux
#   - -trimpath            去掉本地路径，产物可复现
#   - ldflags "-s -w"      剥符号表与调试信息
#   - -X main.appVer ...   注入版本号、commit、构建时间（remlink -v 可查看）
#   - upx --best           压缩体积（容器内 apk add upx）
#
# 用法：
#   bash scripts/build_binary.sh              # 默认 linux/amd64 + UPX
#   bash scripts/build_binary.sh amd64 noupx  # 跳过 UPX
#   bash scripts/build_binary.sh arm64        # 交叉编译 arm64
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

ARCH="${1:-amd64}"
NOUPX="${2:-}"

ver="$(tr -d '\r\n' < version)"
case "$ver" in
  *[!0-9.]*|'') echo "version 文件内容非法: $ver" >&2; exit 1 ;;
esac

commitId="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
buildDate="$(date -Iseconds)"

# 前端产物必须存在：main.go 里是 //go:embed ui，缺了会直接编译失败
if [ ! -f server/ui/index.html ]; then
  echo "错误：server/ui 不存在或不完整。" >&2
  echo "请先构建前端并复制：" >&2
  echo "  cd web && NODE_OPTIONS=--openssl-legacy-provider npm run build" >&2
  echo "  cp -r web/ui/. ../server/ui/" >&2
  exit 1
fi

mkdir -p dist

# Docker 在 Windows 上需要 Windows 风格路径。优先用 cygpath 转换，
# 不可用时退回原生路径（Linux/macOS 下 pwd 本身就对）。
if command -v cygpath >/dev/null 2>&1; then
  hostSrc="$(cygpath -w "$root/server")"
else
  hostSrc="$root/server"
fi

echo "=============================="
echo "  版本:   $ver"
echo "  Commit: ${commitId:0:8}"
echo "  日期:   $buildDate"
echo "  架构:   linux/$ARCH"
echo "  UPX:    $([ -z "$NOUPX" ] && echo 启用 || echo 跳过)"
echo "=============================="

# 只挂载 server 目录（编译单元），产物先落在容器内 /src/remlink，
# 即宿主机 server/remlink，随后由本脚本移动到 dist/。
#
# MSYS_NO_PATHCONV=1 是必需的：Git Bash（MSYS2）会把形如 /src 的参数
# 当作 Unix 路径自动转换成 Windows 路径，导致 -w /src 变成
#   -w C:/Program Files/.../PortableGit/src
# 容器随即报 "working directory ... is invalid"。禁用该转换后参数原样传给 Docker。
MSYS_NO_PATHCONV=1 docker run --rm \
  -v "$hostSrc:/src" \
  -w /src \
  -e GOFLAGS=-mod=mod \
  -e CGO_ENABLED=0 \
  -e GOOS=linux \
  -e GOARCH="$ARCH" \
  -e APPVER="$ver" \
  -e COMMITID="$commitId" \
  -e BUILDDATE="$buildDate" \
  -e NOUPX="$NOUPX" \
  golang:1.26-alpine3.22 \
  sh -c '
    set -e
    if [ -z "$NOUPX" ]; then
      apk add --no-cache upx >/dev/null 2>&1 || echo "警告：upx 安装失败，跳过压缩"
    fi
    go build -v -o /src/remlink -trimpath \
      -ldflags "-s -w -X main.appVer=$APPVER -X main.commitId=$COMMITID -X main.buildDate=$BUILDDATE" \
      .
    if [ -z "$NOUPX" ] && command -v upx >/dev/null 2>&1; then
      upx --best /src/remlink || echo "警告：UPX 压缩失败，保留未压缩产物"
    fi
  '

if [ ! -f server/remlink ]; then
  echo "构建失败：容器内未生成可执行文件" >&2
  exit 1
fi

mv -f server/remlink dist/remlink
chmod +x dist/remlink 2>/dev/null || true

# Windows 的 NTFS 不保存 Unix 可执行位，chmod 实际无效（ls 仍显示 -rw-r--r--）。
# 上传/拷贝到 Linux 后必须补一次 chmod，否则执行会报 Permission denied。
if ! [ -x dist/remlink ] 2>/dev/null; then
  echo ""
  echo "注意：当前文件系统不支持 Unix 可执行位（Windows 常见）。"
  echo "      部署到 Linux 后请先执行： chmod +x remlink"
fi

echo ""
echo "=============================="
ls -lh dist/remlink
echo "=============================="
echo "完成: $root/dist/remlink"