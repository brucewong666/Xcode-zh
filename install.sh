#!/bin/bash

set -euo pipefail

readonly XCODEZH_VERSION="1.0.5"
readonly XCODEZH_TAG="v1.0.5-experimental"
readonly XCODEZH_ARCHIVE="XcodeZH-1.0.5-Experimental.zip"
readonly XCODEZH_SHA256="f1eb5f25c2c2a8298eeffbfb0bbec8669a00166efc30062d679d2fe10631bfc7"
readonly XCODEZH_URL="https://github.com/brucewong666/Xcode-zh/releases/download/${XCODEZH_TAG}/${XCODEZH_ARCHIVE}"
readonly XCODEZH_INSTALL_DIR="${HOME}/Applications/XcodeZH"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "XcodeZH 只能在 macOS 上运行。" >&2
    exit 1
fi

for command in curl ditto shasum; do
    if ! command -v "${command}" >/dev/null 2>&1; then
        echo "缺少系统命令：${command}" >&2
        exit 1
    fi
done

temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/xcodezh-install.XXXXXX")"
archive_path="${temp_dir}/${XCODEZH_ARCHIVE}"
extract_dir="${temp_dir}/extracted"

cleanup() {
    rm -rf "${temp_dir}"
}
trap cleanup EXIT INT TERM

echo "正在下载 XcodeZH ${XCODEZH_VERSION} Experimental…"
/usr/bin/curl \
    --fail \
    --location \
    --proto '=https' \
    --tlsv1.2 \
    --output "${archive_path}" \
    "${XCODEZH_URL}"

actual_sha256="$(/usr/bin/shasum -a 256 "${archive_path}" | /usr/bin/awk '{print $1}')"
if [[ "${actual_sha256}" != "${XCODEZH_SHA256}" ]]; then
    echo "下载文件校验失败，已停止安装。" >&2
    echo "期望：${XCODEZH_SHA256}" >&2
    echo "实际：${actual_sha256}" >&2
    exit 1
fi
echo "SHA-256 校验通过。"

/bin/mkdir -p "${extract_dir}"
/usr/bin/ditto -x -k "${archive_path}" "${extract_dir}"

source_dir="${extract_dir}/XcodeZH-1.0.5-Experimental"
if [[ ! -x "${source_dir}/XcodeZH.command" ]]; then
    echo "压缩包结构不完整，找不到 XcodeZH.command。" >&2
    exit 1
fi

/bin/mkdir -p "$(/usr/bin/dirname "${XCODEZH_INSTALL_DIR}")"
if [[ -e "${XCODEZH_INSTALL_DIR}" ]]; then
    backup_dir="${XCODEZH_INSTALL_DIR}.backup-$(/bin/date +%Y%m%d-%H%M%S)"
    /bin/mv "${XCODEZH_INSTALL_DIR}" "${backup_dir}"
    echo "旧版本已备份到：${backup_dir}"
fi

/bin/mv "${source_dir}" "${XCODEZH_INSTALL_DIR}"
/bin/chmod +x \
    "${XCODEZH_INSTALL_DIR}/XcodeZH.command" \
    "${XCODEZH_INSTALL_DIR}/verify.sh" \
    "${XCODEZH_INSTALL_DIR}/xcodezh.py"

echo "安装完成：${XCODEZH_INSTALL_DIR}"
echo "正在启动 XcodeZH…"
cd "${XCODEZH_INSTALL_DIR}"
exec "${XCODEZH_INSTALL_DIR}/XcodeZH.command"
