#!/bin/bash
set -euo pipefail

# ================== 配置区 ==================
FILE_VERSION="0.81.2"
BASE_URL="https://github.com/electricitydream/MengFiles/raw/main/NetBird/client"
USE_URL="$BASE_URL/$FILE_VERSION/client-linux-amd64"
USE_SERVICE="$BASE_URL/netbird-client.service"
USE_ENV="$BASE_URL/netbird-client.env"

SERVICE_NAME="netbird-client.service"
FULL_SERVICE_PATH="/etc/systemd/system/$SERVICE_NAME"
CONFIG_DIR="/etc/netbird"
ENV_NAME="client.env"
FULL_ENV_PATH="$CONFIG_DIR/$ENV_NAME"
DOWNLOAD_DIR="/usr/local/bin"
FILE_NAME="netbird-client"
FULL_PATH="$DOWNLOAD_DIR/$FILE_NAME"
VERSION_FILE="/etc/netbird/.installed_client_version"

# ================== 日志 ==================
log()  { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }
die()  { log "[ERROR] $*" >&2; exit 1; }

# ================== 前置检查 ==================
[[ $EUID -eq 0 ]] || die "请以 root 身份运行"
command -v curl      >/dev/null || die "缺少 curl"
command -v systemctl >/dev/null || die "缺少 systemctl（非 systemd 系统）"

# ================== 临时文件兜底清理 ==================
CURRENT_TMP=""
cleanup() { [[ -n "$CURRENT_TMP" && -f "$CURRENT_TMP" ]] && rm -f "$CURRENT_TMP"; }
trap cleanup EXIT INT TERM

# ================== 内容校验 ==================
validate_elf() {
    [[ "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" == "7f454c46" ]]
}
validate_systemd() { grep -q '^[[:space:]]*\[Unit\]' "$1"; }
validate_env()     { [[ -s "$1" ]] && ! grep -qi '<!DOCTYPE html>' "$1"; }

# ================== 下载函数 ==================
download_file() {
    local url="$1" dest="$2" min_size="${3:-1}" validator="${4:-}" size tmp
    tmp="$(mktemp "${dest}.XXXXXX")" || die "无法创建临时文件: $dest"
    CURRENT_TMP="$tmp"

    log "[INFO] 下载: $url"
    curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 300 \
         -o "$tmp" "$url" || { CURRENT_TMP=""; rm -f "$tmp"; die "下载失败: $url"; }

    size=$(stat -c %s "$tmp" 2>/dev/null || echo 0)
    (( size >= min_size )) || { CURRENT_TMP=""; rm -f "$tmp"; die "文件过小(${size}B): $url"; }

    if [[ -n "$validator" ]] && ! "$validator" "$tmp"; then
        CURRENT_TMP=""; rm -f "$tmp"; die "内容校验失败: $url"
    fi

    mv -f "$tmp" "$dest"
    CURRENT_TMP=""
    log "[OK] 已保存到 $dest"
}

# ================== 安装 ==================
install -d -m 0755 "$DOWNLOAD_DIR" "$CONFIG_DIR"

# 同版本直接跳过
if [[ -x "$FULL_PATH" && -f "$VERSION_FILE" ]] && \
   [[ "$(cat "$VERSION_FILE" 2>/dev/null)" == "$FILE_VERSION" ]]; then
    log "[INFO] 已安装 $FILE_VERSION，跳过下载（如需重装请删除 $VERSION_FILE）"
else
    log "[INFO] 开始安装 $FILE_VERSION 组件包..."
    download_file "$USE_URL"     "$FULL_PATH"         1000000 validate_elf
    download_file "$USE_ENV"     "$FULL_ENV_PATH"     1       validate_env
    download_file "$USE_SERVICE" "$FULL_SERVICE_PATH" 1       validate_systemd

    chmod 0755 "$FULL_PATH"
    chmod 0644 "$FULL_ENV_PATH" "$FULL_SERVICE_PATH"

    # 服务文件路径一致性提示
    grep -q "$FULL_PATH"     "$FULL_SERVICE_PATH" || log "[WARN] service 未引用 $FULL_PATH"
    grep -q "$FULL_ENV_PATH" "$FULL_SERVICE_PATH" || log "[WARN] service 未引用 $FULL_ENV_PATH"

    # 运行中先停服，避免替换可执行文件时的边界情况
    if systemctl is-active --quiet "$SERVICE_NAME"; then
        log "[INFO] 停止正在运行的服务..."
        systemctl stop "$SERVICE_NAME" || die "停止服务失败"
    fi

    systemctl daemon-reload      || die "daemon-reload 失败"
    systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || die "enable 失败"
    #systemctl start  "$SERVICE_NAME" || die "启动服务失败，请查看: journalctl -u $SERVICE_NAME"

    echo "$FILE_VERSION" > "$VERSION_FILE"
    log "[SUCCESS] 已安装 $FILE_VERSION 版本的 Netbird-Client"
    log "  主程序:   $FULL_PATH"
    log "  配置文件: $FULL_ENV_PATH"
    log "  服务文件: $FULL_SERVICE_PATH"
fi

#systemctl status "$SERVICE_NAME" --no-pager -l || true