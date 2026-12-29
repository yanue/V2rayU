#!/bin/sh

#  install.sh
#  V2rayU
#
#  Created by yanue on 2021/01/30.
#  Copyright © 2021 yanue. All rights reserved.

set -x

get_current_user() {
    # install.sh 通过 osascript "with administrator privileges" 以 root 运行
    # 此时 $USER=root, $SUDO_USER=空, 所以必须用其他方式获取真实用户

    # 策略1: stat /dev/console — 返回当前 GUI 登录用户（macOS 最常用方式）
    _candidate=$(stat -f "%Su" /dev/console 2>/dev/null)
    if [ -n "$_candidate" ] && [ "$_candidate" != "root" ]; then
        echo "$_candidate"
        return
    fi

    # 策略2: scutil — macOS 官方 API 获取 console user（注意: <<<是 bash 语法，用 echo | 代替）
    _candidate=$(echo "show State:/Users/ConsoleUser" | scutil 2>/dev/null | awk '/Name :/ { print $3 }')
    if [ -n "$_candidate" ] && [ "$_candidate" != "root" ] && [ "$_candidate" != "loginwindow" ]; then
        echo "$_candidate"
        return
    fi

    # 策略3: logname — 在 osascript 环境下经常失败，但作为备选
    _candidate=$(logname 2>/dev/null)
    if [ -n "$_candidate" ] && [ "$_candidate" != "root" ]; then
        echo "$_candidate"
        return
    fi

    # 策略4: $SUDO_USER — 仅在通过 sudo 调用时有效
    if [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != "root" ]; then
        echo "$SUDO_USER"
        return
    fi

    echo ""
}

USERNAME="${USERNAME:-$(get_current_user)}"

# 安全检查：USERNAME 不能为空，否则会导致路径错误和 sudoers 安全漏洞
if [ -z "$USERNAME" ]; then
    echo "ERROR: Cannot determine current user. Aborting."
    exit 1
fi

# 验证用户存在
if ! id "$USERNAME" >/dev/null 2>&1; then
    echo "ERROR: User '$USERNAME' does not exist. Aborting."
    exit 1
fi

# ====== 目录定义 ======
# 用户数据目录：config, logs, db, pac（用户进程读写）
APP_HOME_DIR="/Users/$USERNAME/.V2rayU"
# 系统二进制目录：核心、工具（root 所有，用户只读+执行）
APP_BIN_ROOT="/usr/local/v2rayu"

# ====== 创建目录 ======
# install.sh 以 root 运行(后续会统一设置 owner 和 权限)
mkdir -p "$APP_HOME_DIR"
mkdir -p "$APP_BIN_ROOT/bin"

# ====== 复制二进制到系统目录 ======
# V2rayUTool
sudo rm -rf "$APP_BIN_ROOT/V2rayUTool"
sudo cp -f ./V2rayUTool "$APP_BIN_ROOT/"

# update-xray.sh (xray-core 更新脚本，以 root 权限运行)
sudo cp -f ./update-xray.sh "$APP_BIN_ROOT/"
sudo chown root:wheel "$APP_BIN_ROOT/update-xray.sh"
sudo chmod 755 "$APP_BIN_ROOT/update-xray.sh"

# update-singbox.sh (sing-box 更新脚本，以 root 权限运行)
sudo cp -f ./update-singbox.sh "$APP_BIN_ROOT/"
sudo chown root:wheel "$APP_BIN_ROOT/update-singbox.sh"
sudo chmod 755 "$APP_BIN_ROOT/update-singbox.sh"

# bin 文件 (xray-core, sing-box)
# 已安装内核比 App 自带的新（用户在应用内更新过）时保留，避免升级/自动重装把内核降回旧版 (#1715)
core_version() {
    # $1: 内核文件, $2: version 子命令输出的第一行中版本号所在字段
    [ -f "$1" ] && [ -x "$1" ] && [ ! -L "$1" ] || return 0
    sudo -u "$USERNAME" -- "$1" version 2>/dev/null | head -n 1 | awk -v f="$2" '{print $f}' | sed 's/^v//'
}
newer_than() {
    # $1 > $2 时返回 0
    awk -v installed="$1" -v bundled="$2" 'BEGIN {
        if (installed !~ /^[0-9]+\.[0-9]+\.[0-9]+([-+].*)?$/ || bundled !~ /^[0-9]+\.[0-9]+\.[0-9]+([-+].*)?$/) exit 1
        split(installed, old, /\./); split(bundled, packageVersion, /\./)
        for (part = 1; part <= 3; part++) {
            difference = old[part] - packageVersion[part]
            if (difference != 0) exit (difference < 0)
        }
        exit 1
    }'
}
stage="$(mktemp -d "$APP_BIN_ROOT/.install.XXXXXX")" || exit 1
cp -R ./bin "$stage/bin" || exit 1
for core in "xray-core/xray-arm64:2" "xray-core/xray-64:2" "sing-box/sing-box-arm64:3" "sing-box/sing-box-64:3"; do
    rel="${core%%:*}"
    field="${core##*:}"
    installed_ver="$(core_version "$APP_BIN_ROOT/bin/$rel" "$field")"
    bundled_ver="$(core_version "./bin/$rel" "$field")"
    if newer_than "$installed_ver" "$bundled_ver"; then
        echo "keep installed $rel $installed_ver (bundled $bundled_ver)"
        cp -f "$APP_BIN_ROOT/bin/$rel" "$stage/bin/$rel" || exit 1
    fi
done
mv "$APP_BIN_ROOT/bin" "$stage/previous" || exit 1
if ! mv "$stage/bin" "$APP_BIN_ROOT/bin"; then
    mv "$stage/previous" "$APP_BIN_ROOT/bin"
    exit 1
fi
rm -rf "$stage"

# ====== 清理旧版残留（从 ~/.V2rayU 迁移到 /usr/local/v2rayu）======
rm -rf "$APP_HOME_DIR/V2rayUTool"
rm -rf "$APP_HOME_DIR/bin/"

ARCH=$(uname -m)
if [ "$ARCH" = "arm64" ]; then
    SINGBOX_BIN="$APP_BIN_ROOT/bin/sing-box/sing-box-arm64"
else
    SINGBOX_BIN="$APP_BIN_ROOT/bin/sing-box/sing-box-64"
fi

# 安装 tun-helper plist (LaunchDaemon - root权限)
sed "s#__SINGBOX_BIN__#$SINGBOX_BIN#g; s#__APP_HOME_DIR__#$APP_HOME_DIR#g" \
    ./plist/yanue.v2rayu.tun-helper.plist | sudo tee /Library/LaunchDaemons/yanue.v2rayu.tun-helper.plist > /dev/null

sudo chown root:wheel /Library/LaunchDaemons/yanue.v2rayu.tun-helper.plist
sudo chmod 644 /Library/LaunchDaemons/yanue.v2rayu.tun-helper.plist

sudo /bin/launchctl unload -wF /Library/LaunchDaemons/yanue.v2rayu.tun-helper.plist
sudo /bin/launchctl load -wF /Library/LaunchDaemons/yanue.v2rayu.tun-helper.plist

# pac 文件（以用户身份复制，保证 owner 正确）
mkdir -p "$APP_HOME_DIR/pac"
for f in abp.js gfwlist.txt user-rule.txt; do
    if [ ! -f "$APP_HOME_DIR/pac/$f" ]; then
        sudo -u "$USERNAME" cp -f "./pac/$f" "$APP_HOME_DIR/pac/"
    fi
done

# ====== 权限设置 ======

# 1. 用户数据目录：归用户所有（app 进程读写 config.json, *.log, .db 等）
sudo chown -R "$USERNAME:staff" "$APP_HOME_DIR"
sudo chmod -R 755 "$APP_HOME_DIR"

# 2. 系统二进制目录：root:wheel（防止非 root 篡改核心二进制）
sudo chown -R root:wheel "$APP_BIN_ROOT"
sudo chmod -R 755 "$APP_BIN_ROOT"

# 3. V2rayUTool：root:admin + setuid（特权工具，设置系统代理等）
sudo chown root:admin "$APP_BIN_ROOT/V2rayUTool"
sudo chmod a+rxs "$APP_BIN_ROOT/V2rayUTool"

# 4. 去除隔离标记
sudo /usr/bin/xattr -rd com.apple.quarantine "$APP_BIN_ROOT/"
sudo /usr/bin/xattr -rd com.apple.quarantine "$APP_HOME_DIR/"

# sudoers 条目 (tun-helper + core 更新权限)
# 使用 quoted heredoc (<<'SUDOERS_EOF') 禁止 shell 解释任何特殊字符
# 再用 sed 替换占位符，彻底避免 \: 和 * 的转义问题
TARGET="/private/etc/sudoers.d/v2rayu-sudoer"
TMPFILE=$(mktemp)

# 清理旧版 sudoers 文件（从 v2rayu-helper 重命名为 v2rayu-sudoer）
if [ -f "/private/etc/sudoers.d/v2rayu-helper" ]; then
    sudo rm -f "/private/etc/sudoers.d/v2rayu-helper"
fi

cat > "$TMPFILE" << 'SUDOERS_EOF'
# generate by V2rayU install.sh
# tun-helper daemon 控制 (LaunchAgent.swift: startTunHelper / stopTunHelper)
__USERNAME__ ALL=(root) NOPASSWD: /bin/launchctl start yanue.v2rayu.tun-helper
__USERNAME__ ALL=(root) NOPASSWD: /bin/launchctl stop yanue.v2rayu.tun-helper
# tun-helper 卡死时的 SIGKILL 兜底
__USERNAME__ ALL=(root) NOPASSWD: /bin/launchctl kill *
# xray-core 更新脚本 (CoreViewModel.swift: onDownloadSuccess)
__USERNAME__ ALL=(root) NOPASSWD: __APP_BIN_ROOT__/update-xray.sh *
# sing-box 更新脚本 (CoreViewModel.swift: onDownloadSuccess)
__USERNAME__ ALL=(root) NOPASSWD: __APP_BIN_ROOT__/update-singbox.sh *
# end by V2rayU
SUDOERS_EOF

# 替换占位符为实际值
sed -i '' \
    -e "s|__USERNAME__|${USERNAME}|g" \
    -e "s|__APP_BIN_ROOT__|${APP_BIN_ROOT}|g" \
    -e "s|__APP_HOME_DIR__|${APP_HOME_DIR}|g" \
    "$TMPFILE"

chmod 440 "$TMPFILE"
chown root:wheel "$TMPFILE"

# 先验证语法，再安装。避免写入有语法错误的 sudoers 导致 sudo 失效
if sudo visudo -c -f "$TMPFILE"; then
    sudo cp -f "$TMPFILE" "$TARGET"
    sudo chmod 440 "$TARGET"
    sudo chown root:wheel "$TARGET"
else
    echo "ERROR: sudoers syntax check failed. Not installing."
    cat "$TMPFILE"  # 输出内容方便调试
    rm -f "$TMPFILE"
    exit 1
fi
rm -f "$TMPFILE"

echo 'done'
