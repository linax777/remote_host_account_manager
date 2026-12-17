#!/bin/bash

# --- 設定區 ---
CONFIG_FILE="groups.conf"
LOG_FILE="account_mgr.log"
SYMBOLS='!@#%^&*+=-_'
DEFAULT_PW_LENGTH=8
# GROUP_DEFAULT_SELECTION=ON or OFF
GROUP_DEFAULT_SELECTION=OFF   

## TUI Color, only works for whiptail version >=0.52.13
export NEWT_COLORS='
root=white,gray
window=white,lightgray
border=black,lightgray
shadow=white,black
button=black,green
actbutton=black,red
compactbutton=black,
title=black,
roottext=black,magenta
textbox=black,lightgray
acttextbox=gray,white
entry=lightgray,gray
disentry=gray,lightgray
checkbox=black,lightgray
actcheckbox=black,green
emptyscale=,black
fullscale=,red
listbox=black,lightgray
actlistbox=lightgray,gray
actsellistbox=black,green
'


# 檢查環境
if [[ ! -f "$CONFIG_FILE" ]]; then
    whiptail --title "錯誤" --msgbox "找不到設定檔 $CONFIG_FILE\n請先建立設定檔。格式如下:\n\
    [群組名稱]\ndesc=群組描述\n # comment\nhostname:連線帳號:驗證模式:ROOT密碼(選填)" 15 70
    exit 1
fi

# 檢查檔案權限 (安全性要求)
get_file_perm() {
    local perm
    perm=$(stat -c "%a" "$1" 2>/dev/null || stat -f "%Op" "$1" 2>/dev/null)
    echo "${perm: -3}"
}

SCRIPT_PERM=$(get_file_perm "$0")
if [[ "$SCRIPT_PERM" != "700" ]]; then
    whiptail --title "權限錯誤" --msgbox "腳本檔案 ($0) 權限不符 (目前為 $SCRIPT_PERM)\n\n基於安全性考量，請在終端機執行以下指令修復:\nchmod 700 $0" 12 70
    exit 1
fi

CONFIG_PERM=$(get_file_perm "$CONFIG_FILE")
if [[ "$CONFIG_PERM" != "600" ]]; then
    whiptail --title "權限錯誤" --msgbox "設定檔 ($CONFIG_FILE) 權限不符 (目前為 $CONFIG_PERM)\n\n為防止密碼外洩，請在終端機執行以下指令修復:\nchmod 600 $CONFIG_FILE" 12 70
    exit 1
fi

if ! command -v expect &> /dev/null; then
    whiptail --title "警告" --msgbox "尚未安裝 expect 程式。\n\n基於 expect 的控制方式 (驗證模式為 EXPECT) 將會失效\n\
    但SUDO模式仍可正常運作。" 10 70
fi

# --- 函式：產生符合 minclass=4 的密碼 ---
gen_password() {
    local len=$1
    local password=""
    while true; do
        password=$(LC_ALL=C tr -dc "A-Za-z0-9${SYMBOLS}" < /dev/urandom | head -c "$len")
        [[ "$password" =~ [A-Z] ]] && [[ "$password" =~ [a-z] ]] && [[ "$password" =~ [0-9] ]] && [[ "$password" =~ ["$SYMBOLS"] ]] && {
            echo -n "$password"; break;
        }
    done
}

# --- 函式：動態密碼 Expect 處理 ---
run_with_expect() {
    local host=$1
    local cmd=$2
    local current_root_pw=$3

    # 使用 expect 處理 su - 互動
    expect <<EOF > /dev/null 2>&1
        set timeout 15
        spawn ssh -o ConnectTimeout=5 -o BatchMode=no $host
        expect {
            timeout { exit 1 }
            eof { exit 1 }
            "$ " { send "su -\r" }
            "# " { send "su -\r" }
        }
        expect "Password:" { send "$current_root_pw\r" }
        expect "# " { 
            send "$cmd\r"
            send "exit\r" 
        }
        expect "$ " { send "exit\r" }
        expect eof
EOF
    return $?
}

# --- 1. 解析群組資訊用於 TUI 選單 ---
menu_options=()
current_group=""
while read -r line || [[ -n "$line" ]]; do
    line=$(echo "$line" | xargs)
    [[ -z "$line" || "$line" =~ ^# ]] && continue

    if [[ "$line" =~ ^\[(.*)\]$ ]]; then
        current_group="${BASH_REMATCH[1]}"
    elif [[ "$line" =~ ^desc\ =\ (.*)$ ]] && [[ -n "$current_group" ]]; then
        menu_options+=("$current_group" "${BASH_REMATCH[1]}" "$GROUP_DEFAULT_SELECTION")
    fi
done < "$CONFIG_FILE"


# --- 2. TUI 互動視窗 ---
RAW_CHOICES=$(whiptail --title "系統帳號管理工具" \
    --checklist "1. 選擇目標群組 (空白鍵選取/取消)：" 20 75 10 \
    "${menu_options[@]}" 3>&1 1>&2 2>&3)
[[ $? -ne 0 ]] && exit 0

MODE=$(whiptail --title "2. 操作模式" --radiolist \
    "請選擇動作 (密碼長度固定為: $DEFAULT_PW_LENGTH)：" 18 65 4 \
    "ONLY_PW" "僅修改密碼" ON \
    "PW_AND_UNLOCK" "修改密碼 + 帳號解鎖" OFF \
    "ONLY_UNLOCK" "僅執行帳號解鎖 (passwd -u)" OFF \
    "ONLY_LOCK" "僅執行帳號鎖定 (passwd -l)" OFF 3>&1 1>&2 2>&3)
[[ $? -ne 0 ]] && exit 0

# 清理引號
SELECTED_GROUPS=$(echo "$RAW_CHOICES" | tr -d '"')
touch "$LOG_FILE"

# --- 3. 執行核心循環 ---
for G_NAME in $SELECTED_GROUPS; do
    echo "------------------------------------------------"
    echo ">>> 群組執行中: [$G_NAME]"
    ## 產生新隨機密碼套用於同一群組
    GEN_PWD=$(gen_password "$DEFAULT_PW_LENGTH")
    
    in_section=false
    while read -u 9 -r line || [[ -n "$line" ]]; do
        line=$(echo "$line" | xargs)
        [[ -z "$line" || "$line" =~ ^# ]] && continue

        if [[ "$line" == "[$G_NAME]" ]]; then in_section=true; continue
        elif [[ "$line" =~ ^\[.*\]$ ]]; then in_section=false; continue; fi

        if $in_section && [[ "$line" != desc\ =\ * ]]; then
            # 解析四個欄位
            TARGET_HOST=$(echo "$line" | cut -d':' -f1)
            TARGET_USER=$(echo "$line" | cut -d':' -f2)
            AUTH_MODE=$(echo "$line" | cut -d':' -f3)
            HOST_ROOT_PASS=$(echo "$line" | cut -d':' -f4)
            
            NEW_PWD=""
            # 模式設定
            case "$MODE" in
                "ONLY_PW")
                    NEW_PWD=$GEN_PWD
                    REMOTE_CMD="echo '${TARGET_USER}:${NEW_PWD}' | chpasswd"
                    STATUS_STR="修改密碼" ;;
                "ONLY_LOCK")
                    REMOTE_CMD="passwd -l ${TARGET_USER}"
                    STATUS_STR="鎖定帳號" ;;
                "ONLY_UNLOCK")
                    REMOTE_CMD="passwd -u ${TARGET_USER}"
                    STATUS_STR="解鎖帳號" ;;
                "PW_AND_UNLOCK")
                    NEW_PWD=$GEN_PWD
                    REMOTE_CMD="echo '${TARGET_USER}:${NEW_PWD}' | chpasswd"
                    STATUS_STR="修改密碼+解鎖帳號" ;;
            esac

            echo -n "執行異動中($STATUS_STR): $TARGET_HOST@$TARGET_USER ... "

            if [[ "$AUTH_MODE" == "EXPECT" ]]; then
                # 檢查是否有提供密碼
                if [[ -z "$HOST_ROOT_PASS" ]]; then
                    echo "失敗 (未提供 ROOT 密碼)"
                    continue
                fi
                run_with_expect "$TARGET_HOST" "$REMOTE_CMD" "$HOST_ROOT_PASS"
                RET=$?
            else
                # 預設使用 sudo
                ssh -n -o ConnectTimeout=5 -o BatchMode=yes -q "$TARGET_HOST" "sudo $REMOTE_CMD" > /dev/null 2>> "$LOG_FILE"
                RET=$?
            fi

            # --- 結果處理 ---
            if [ $RET -eq 0 ]; then
                echo "成功"
                LOG_LINE="[$(date '+%Y-%m-%d %H:%M:%S')] 成功 | 主機: $TARGET_HOST | 帳號: $TARGET_USER | 模式: $AUTH_MODE | 動作: $STATUS_STR"
                [[ -n "$NEW_PWD" ]] && LOG_LINE="$LOG_LINE | 新密碼: $NEW_PWD"
                echo "$LOG_LINE" >> "$LOG_FILE"
            else
                echo "失敗 (請檢查 Log)"
                echo "[$(date '+%Y-%m-%d %H:%M:%S')] 失敗 | 主機: $TARGET_HOST | 帳號: $TARGET_USER" >> "$LOG_FILE"
            fi
        fi
    done 9< "$CONFIG_FILE" ## 9< 是將檔案描述符 9 指向 CONFIG_FILE
done
echo "執行日誌紀錄於 $LOG_FILE"
