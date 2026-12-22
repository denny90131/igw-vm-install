# iGW-VM 線上安裝

在 Linux 主機貼上一行指令，即可下載並安裝 iGW-VM。

這個 repo 只有安裝指令碼。安裝包放在私有 repo，**需要向管理者索取下載 token**。

## 適用環境

- x86_64 的 Debian/Ubuntu 系列，使用 systemd
- 網卡已設定 IP，且能連上網際網路
- 尚未安裝過 iGW-VM

## 安裝

以 root 執行。剛灌好 OS 時通常還不能用 root 連 SSH，可先用一般帳號（例如 `isupport`）連入，再執行 `su -` 切換成 root（Ubuntu 用 `sudo -i`）：

```bash
bash -c "$(wget -qO- https://raw.githubusercontent.com/denny90131/igw-vm-install/main/install.sh)"
```

過程中需要輸入：

1. `y`，確認安裝
2. 下載 token（輸入時不會顯示）
3. `isupport` 的密碼（帳號不存在時才會詢問）
4. `root` 的密碼（尚未設定時才會詢問）
5. 網卡編號，再按 `y`。請選左邊是**網卡名稱**的選項，例如 `enp3s0 <-> 192.168.10.1`；左邊是 IP 的是閘道，請勿選擇

安裝指令碼會自動：

- 安裝 SSH 伺服器（尚未安裝時）
- 設定 `PermitRootLogin yes`，並備份原本的 `/etc/ssh/sshd_config`

安裝後 `isupport` 只能使用 SFTP，無法以 SSH 登入 shell，請改用 root 登入。root 請使用高強度密碼，且不要讓主機的 SSH 直接暴露在網際網路上。

## 安裝完成後

1. 將這台主機的授權檔（`.bin`）放到 `/data/APPS/BIN`
2. 執行 `reboot`
3. 執行 `systemctl status iAppManager.service`，確認狀態為 `active`
4. 用 iConf 寫入專案，並從 console 確認已讀到 license

## 管理者：建立下載 token

在 GitHub 的 Settings → Developer settings → Fine-grained tokens 建立：

- Repository access：只選 `igw-vm-package`
- Permissions：只開 Contents 的 **Read-only**
- 設定到期日；外流或人員異動時立即撤銷

請勿把 token 寫進指令碼、文件或這個 repo。
