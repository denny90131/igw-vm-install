#!/bin/bash
#
# iGW-VM 線上安裝指令碼
#
# 用法（以 root 執行）：
#   bash -c "$(wget -qO- https://raw.githubusercontent.com/denny90131/igw-vm-install/main/install.sh)"
#
# 本檔案是公開的，請勿寫入任何密碼、token 或原廠檔案。
# 安裝包放在私有 repo，下載時需要唯讀 token（執行時輸入，或以環境變數 IGW_TOKEN 提供）。

set -euo pipefail

PACKAGE_REPO="denny90131/igw-vm-package"
PACKAGE_VERSION="v2025.10.07"
PACKAGE_ASSET_ID="920292289"
PACKAGE_SHA256="c0bfffab0deb664940b1fb3dc840881a7fa74a0ef9333078824df3f66a66f6af"

# 原廠安裝程式寫死的路徑，不可更改
SUPPORT_USER="isupport"
PACKAGE_DIR="/home/isupport/iGW-VM"
PLATFORM_CONFIG="/data/PRIVATE/platform.config"

TMP_DIR=""

info() { printf '\n==> %s\n' "$*"; }
warn() { printf '警告：%s\n' "$*" >&2; }
die()  { printf '\n錯誤：%s\n' "$*" >&2; exit 1; }

cleanup() {
    if [ -n "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
}

check_environment() {
    info "檢查主機環境"

    [ "$(id -u)" -eq 0 ] || die "請以 root 執行（例如先執行 su -）。"
    [ -t 0 ] || die "需要鍵盤輸入，請勿使用「wget ... | bash」，改用 bash -c \"\$(wget -qO- ...)\"。"
    [ "$(uname -m)" = "x86_64" ] || die "只支援 x86_64，這台主機是 $(uname -m)。"
    command -v apt-get >/dev/null || die "只支援 Debian/Ubuntu 系列（找不到 apt-get）。"
    [ -d /run/systemd/system ] || die "這台主機不是以 systemd 開機。"
    [ -f /etc/ssh/sshd_config ] && [ -x /etc/init.d/ssh ] ||
        die "找不到 SSH 伺服器，請先執行：apt-get install openssh-server"

    # 重複安裝會覆蓋 /data 內的現場設定，並重複寫入 sshd_config
    local path
    for path in /data/APPS /data/PRIVATE /etc/systemd/system/iAppManager.service "$PACKAGE_DIR"; do
        [ ! -e "$path" ] || die "$path 已存在，這台主機可能已安裝過 iGW-VM。為避免覆蓋現場設定，安裝已停止。"
    done
}

check_network_interfaces() {
    info "已設定 IPv4 的網卡"

    local list
    list="$(ip -o -4 addr show scope global | awk '{print "    " $2 "  " $4}')"
    [ -n "$list" ] || die "沒有任何網卡設定 IP，請先設定 IP 再安裝。"
    printf '%s\n' "$list"
}

confirm_install() {
    cat <<EOF

安裝前請注意：
  * 安裝後 $SUPPORT_USER 只能使用 SFTP，無法再以 SSH 登入 shell。
  * 請先確認您能以其他帳號（例如 root）登入這台主機。
EOF
    local reply
    read -r -p "確定要安裝 iGW-VM $PACKAGE_VERSION 嗎？[y/N] " reply
    [[ "$reply" =~ ^[Yy]$ ]] || die "已取消安裝，系統未變更。"
}

install_dependencies() {
    info "安裝必要套件"
    # 原廠安裝程式執行 apt-get install 時沒有加上 -y，因此先裝好
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl openssl dtach dos2unix
}

# 以標準輸入傳遞 token，避免出現在 ps 的指令列中
github_asset_url() {
    printf 'header = "Authorization: Bearer %s"\n' "$1" |
        curl -sS --config - \
            -H "Accept: application/octet-stream" \
            -o /dev/null -w '%{http_code} %{redirect_url}' \
            "https://api.github.com/repos/$PACKAGE_REPO/releases/assets/$PACKAGE_ASSET_ID"
}

download_package() {
    info "下載安裝包 $PACKAGE_VERSION"

    local token="${IGW_TOKEN:-}"
    if [ -z "$token" ]; then
        read -r -s -p "請輸入安裝包下載 token（輸入時不會顯示）：" token
        printf '\n'
    fi
    [[ "$token" =~ ^[A-Za-z0-9_.-]+$ ]] || die "token 是空的或格式不正確。"

    local response status url
    response="$(github_asset_url "$token")" || die "無法連線到 GitHub，請檢查網路與 DNS。"
    status="${response%% *}"
    url="${response#* }"
    case "$status" in
        302) ;;
        401) die "token 無效或已過期。" ;;
        403|404) die "這個 token 沒有權限讀取安裝包（HTTP $status）。" ;;
        *) die "GitHub 回應異常（HTTP $status）。" ;;
    esac

    # 轉址後的網址已含簽章，不可再附上 token
    curl -fL --retry 3 --progress-bar -o "$TMP_DIR/package.tar.gz" "$url" || die "下載失敗。"

    printf '%s  %s\n' "$PACKAGE_SHA256" "$TMP_DIR/package.tar.gz" | sha256sum -c --quiet - ||
        die "SHA256 不符，檔案可能不完整或遭竄改。"
    echo "SHA256 核對正確。"

    tar -xzf "$TMP_DIR/package.tar.gz" -C "$TMP_DIR"
    [ -f "$TMP_DIR/iGW-VM/install/installer_x86_64.sh" ] || die "安裝包內容不正確。"
}

prepare_support_user() {
    if id "$SUPPORT_USER" >/dev/null 2>&1; then
        mkdir -p "/home/$SUPPORT_USER"
        return
    fi

    info "建立 $SUPPORT_USER 帳號，請設定密碼"
    useradd -m -s /bin/bash "$SUPPORT_USER"
    local attempt
    for attempt in 1 2 3; do
        if passwd "$SUPPORT_USER"; then
            return
        fi
    done
    warn "尚未設定 $SUPPORT_USER 的密碼，稍後請執行：passwd $SUPPORT_USER"
}

run_vendor_installer() {
    info "執行原廠安裝程式"
    cp -r "$TMP_DIR/iGW-VM" "$PACKAGE_DIR"

    cat <<EOF
接下來請選擇網卡。正確的選項左邊是網卡名稱，例如：
    [1] enp3s0 <-> 192.168.10.1
如果左邊是 IP（例如 192.168.1.1），那是閘道，請勿選擇。
EOF
    bash "$PACKAGE_DIR/install/installer_x86_64.sh" ||
        die "原廠安裝程式執行失敗，請查看上方訊息。"
}

configured_interface() {
    sed -n 's/^PAL\.networking\.ports\.eth1=//p' "$PLATFORM_CONFIG"
}

interface_is_valid() {
    [ -n "$1" ] && [ -e "/sys/class/net/$1" ]
}

verify_interface() {
    info "檢查網卡設定"

    local iface attempt
    iface="$(configured_interface)"
    for attempt in 1 2 3; do
        if interface_is_valid "$iface"; then
            break
        fi
        warn "設定的網卡「$iface」不存在，請重新選擇。"
        bash /data/install/eth_setup.sh || true
        # eth_setup.sh 會重建設定檔，需還原原廠 perms.sh 設定的權限
        chown "$SUPPORT_USER:igrid" "$PLATFORM_CONFIG"
        chmod 660 "$PLATFORM_CONFIG"
        iface="$(configured_interface)"
    done

    interface_is_valid "$iface" ||
        die "網卡設定仍不正確，請修改 $PLATFORM_CONFIG 的 PAL.networking.ports.eth1 後重新開機。"
    echo "iGW-VM 的 eth1 使用網卡：$iface"
}

verify_service() {
    info "檢查服務狀態"
    systemctl restart iAppManager.service
    sleep 5
    systemctl is-active --quiet iAppManager.service ||
        die "iAppManager 服務沒有啟動，請執行：systemctl status iAppManager.service"
    echo "iAppManager 服務執行中。"
}

main() {
    check_environment
    check_network_interfaces
    confirm_install

    TMP_DIR="$(mktemp -d)"
    trap cleanup EXIT

    install_dependencies
    download_package
    prepare_support_user
    run_vendor_installer
    verify_interface
    verify_service

    cat <<EOF

iGW-VM $PACKAGE_VERSION 安裝完成。接下來請：
  1. 將這台主機的授權檔（.bin）放到 /data/APPS/BIN
  2. 執行 reboot 重新開機
  3. 執行 systemctl status iAppManager.service，確認狀態為 active
  4. 用 iConf 寫入專案，並從 console 確認已讀到 license
EOF
}

main "$@"
