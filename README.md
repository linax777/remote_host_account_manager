遠端帳號自動化管理工具
這是一個 linux Bash 自動化腳本，支援 Sudo 與 Expect (su -) 混合驗證模式。你可以針對不同 linux 主機設定專屬的 root 密碼，並透過 TUI 介面進行群組化管理。
支援 修改密碼、鎖定帳號、解鎖帳號 等操作

📋 功能特點
混合驗證：支援具備 sudo 權限的帳號，也支援僅能透過 su - 切換 root 的主機。

獨立密碼：支援在設定檔中為每台主機定義專屬的 root 密碼。

安全性檢查：強制產生符合 minclass=4 規範的高強度密碼。

乾淨日誌：自動過濾 SSH Banner，僅紀錄關鍵的操作結果與新密碼。

🛠 1. 環境準備
安裝必要套件
本腳本依賴 expect 來處理互動式密碼輸入：

Bash
# Ubuntu / Debian
```bash
sudo apt install expect
```
# CentOS / RHEL
```bash
sudo yum install expect
```

## SSH Config 設定 (~/.ssh/config)
腳本依賴 SSH Config 來決定連線細節（金鑰、Port、連線使用者）。

```Plaintext
Host hostname
    Hostname [IP_ADDRESS]
    User 連線帳號
    IdentityFile ~/.ssh/id_rsa
    BatchMode yes  # 對於 SUDO 模式建議開啟
```

📂 2. 設定檔說明：groups.conf
設定檔支援四欄位格式：IP:被異動的帳號:驗證模式:ROOT密碼

驗證模式說明：

SUDO：連線後直接執行 sudo 指令。不需要在第四欄提供密碼。

EXPECT：連線後執行 su - 並自動輸入第四欄提供的密碼。

範例內容：

```Plaintext
[Web_Cluster]
desc = 網頁伺服器群組 (具備 sudo 權限)
192.168.1.101:web_admin:SUDO
192.168.1.102:web_admin:SUDO

[Internal_DB]
desc = 資料庫主機 (僅能 su - 切換 root)
# 格式：IP:被異動的帳號:驗證模式:該台專屬root密碼
192.168.2.50:db_user:EXPECT:DB_P@ssw0rd_2026
192.168.2.51:db_user:EXPECT:Secret_Root_999
```

🚀 3. 使用方式與安全性
賦予權限 (極其重要)
由於 groups.conf 包含敏感的 root 密碼，請務必嚴格限制檔案存取權限：

Bash
# 限制只有目前的執行者可以讀取設定與腳本
```bash
chmod 700 remote_host_account_mgr.sh
chmod 600 groups.conf
```

執行工具
```bash
./remote_host_account_mgr.sh
```
📝 日誌排序與查看
所有產出的密碼會記錄在 account_mgr.log 中。

查看最新紀錄：tail -f account_mgr.log

按時間排序：sort account_mgr.log (由於格式為 YYYY-MM-DD，sort 可完美運作)

💡 小提醒：
如果您的 root 密碼包含特殊字元（如 $ 或 "），在 groups.conf 中填寫時請特別留意。若在執行時發現 expect 模式連線成功但 su - 失敗，通常是提示字元（Prompt）不匹配或密碼特殊字元造成的。