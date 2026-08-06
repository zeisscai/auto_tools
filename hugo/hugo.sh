#!/bin/bash

# 遇到错误立即停止运行
set -e

# ================= 终端颜色定义 =================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color (恢复默认颜色)
# ================================================

# ================= 变量配置 =================
ZIP_PATH="public.zip"                        # 压缩包路径
DEFAULT_DIR="/var/www/vasp/public"           # 默认目标目录
HISTORY_FILE="$HOME/.deploy_targets.conf"  # 存储历史目录的文件路径
BACKUP_DIR_BASE="/var/www/vasp/backups"      # 备份基础存储目录
TEMP_DIR="/tmp/public_deploy_tmp"           # 解压临时目录
WEB_USER="www-data"                         # Web 服务器运行用户
WEB_GROUP="www-data"                        # Web 服务器运行用户组
# ============================================

# 确保历史记录配置文件存在
if [ ! -f "$HISTORY_FILE" ]; then
    echo "$DEFAULT_DIR" > "$HISTORY_FILE"
fi

# ----------------- 函数定义 -----------------

# 选择或输入目标目录
select_target_directory() {
    mapfile -t TARGET_LIST < "$HISTORY_FILE"

    echo "------------------------------------------"
    echo "请选择部署/回滚的目标目录："
    echo ""

    local index=1
    for dir in "${TARGET_LIST[@]}"; do
        echo -e "  [${BLUE}$index${NC}] $dir"
        ((index++))
    done
    echo -e "  [${BLUE}n${NC}] 输入新路径"
    echo ""

    read -p "请输入选项数字或新路径 [默认 1]: " USER_CHOICE
    USER_CHOICE=${USER_CHOICE:-1}

    local SELECTED_DIR=""
    if [[ "$USER_CHOICE" =~ ^[0-9]+$ ]] && [ "$USER_CHOICE" -ge 1 ] && [ "$USER_CHOICE" -le "${#TARGET_LIST[@]}" ]; then
        SELECTED_DIR="${TARGET_LIST[$((USER_CHOICE-1))]}"
    elif [ "$USER_CHOICE" == "n" ] || [ "$USER_CHOICE" == "N" ]; then
        read -p "请输入新的目标路径: " SELECTED_DIR
    else
        SELECTED_DIR="$USER_CHOICE"
    fi

    SELECTED_DIR="${SELECTED_DIR%/}"
    if [ -z "$SELECTED_DIR" ]; then
        echo -e "${RED}错误: 目标路径不能为空！${NC}"
        exit 1
    fi

    # 更新历史记录（置顶 + 去重 + 保留前5）
    TEMP_CONF="/tmp/deploy_conf_tmp.txt"
    {
        echo "$SELECTED_DIR"
        for dir in "${TARGET_LIST[@]}"; do
            if [ "$dir" != "$SELECTED_DIR" ]; then
                echo "$dir"
            fi
        done
    } | head -n 5 > "$TEMP_CONF"
    mv "$TEMP_CONF" "$HISTORY_FILE"

    TARGET_DIR="$SELECTED_DIR"
    echo -e "==> 已选中目标目录: ${GREEN}$TARGET_DIR${NC}"
}

# 设置权限
apply_permissions() {
    local target="$1"
    echo "==> 正在设置权限 (所有者: $WEB_USER:$WEB_GROUP, 目录: 755, 文件: 644)..."
    sudo chown -R $WEB_USER:$WEB_GROUP "$target"
    sudo find "$target" -type d -exec chmod 755 {} +
    sudo find "$target" -type f -exec chmod 644 {} +
}

# 比较旧文件与新解压文件的差异
compare_and_confirm() {
    local source_dir="$1"
    local target_dir="$2"

    # 如果目标目录不存在或为空，直接跳过比对
    if [ ! -d "$target_dir" ] || [ -z "$(ls -A "$target_dir")" ]; then
        echo "==> 目标目录为空，跳过差异比对。"
        return 0
    fi

    echo "==> 正在比对新旧文件差异..."

    # 获取文件数量
    local old_count=$(find "$target_dir" -type f | wc -l)
    local new_count=$(find "$source_dir" -type f | wc -l)

    # 获取总文件大小 (KB)
    local old_size=$(du -sk "$target_dir" | cut -f1)
    local new_size=$(du -sk "$source_dir" | cut -f1)

    # 计算变动比例 (%)
    local count_diff=0
    local size_diff=0
    [ $old_count -gt 0 ] && count_diff=$(( (new_count - old_count) * 100 / old_count ))
    [ $old_size -gt 0 ] && size_diff=$(( (new_size - old_size) * 100 / old_size ))

    # 取绝对值
    local count_diff_abs=${count_diff#-}
    local size_diff_abs=${size_diff#-}

    echo "    旧目录文件数: $old_count | 新解压文件数: $new_count (变化: ${count_diff}%)"
    echo "    旧目录总体积: ${old_size}KB | 新解压总体积: ${new_size}KB (变化: ${size_diff}%)"

    # 阈值判定：文件数变动 > 30% 或 体积变动 > 50% 时弹出警告与预览
    if [ "$count_diff_abs" -gt 30 ] || [ "$size_diff_abs" -gt 50 ]; then
        echo ""
        echo -e "${RED}==================================================${NC}"
        echo -e "${RED}⚠️  警告：检测到新旧文件差异较明显！${NC}"
        echo -e "${RED}==================================================${NC}"
        echo -e "${YELLOW}【移除的文件/目录 preview】:${NC}"
        diff -rq "$target_dir" "$source_dir" | grep "Only in $target_dir" | head -n 10 || true
        echo "--------------------------------------------------"
        echo -e "${GREEN}【新增的文件/目录 preview】:${NC}"
        diff -rq "$target_dir" "$source_dir" | grep "Only in $source_dir" | head -n 10 || true
        echo -e "${RED}==================================================${NC}"
        echo -e "${RED}⚠️  警告：检测到新旧文件差异较明显！${NC}"
        echo -e "${RED}==================================================${NC}"
        read -p "是否确认继续部署覆盖？(y/N): " CONFIRM
        if [[ "$CONFIRM" != "y" && "$CONFIRM" != "Y" ]]; then
            echo -e "${RED}❌ 用户取消部署。${NC}"
            rm -rf "$TEMP_DIR"
            exit 0
        fi
    else
        echo "==> 差异在正常范围内，自动继续。"
    fi
}

# 部署主流程
do_deploy() {
    select_target_directory

    if [ ! -f "$ZIP_PATH" ]; then
        echo -e "${RED}错误: 未找到压缩文件 $ZIP_PATH${NC}"
        exit 1
    fi

    # 1. 解压到临时目录
    echo "==> 准备临时解压目录..."
    rm -rf "$TEMP_DIR"
    mkdir -p "$TEMP_DIR"
    unzip -q "$ZIP_PATH" -d "$TEMP_DIR"

    local DEPLOY_SRC="$TEMP_DIR"
    [ -d "$TEMP_DIR/public" ] && DEPLOY_SRC="$TEMP_DIR/public"

    # 2. 文件差异比对与提示
    compare_and_confirm "$DEPLOY_SRC" "$TARGET_DIR"

    # 3. 备份现有的目标目录文件
    local dir_slug=$(echo "$TARGET_DIR" | tr '/' '_')
    local APP_BACKUP_DIR="$BACKUP_DIR_BASE/$dir_slug"
    sudo mkdir -p "$APP_BACKUP_DIR"

    if [ -d "$TARGET_DIR" ] && [ -n "$(ls -A "$TARGET_DIR")" ]; then
        local TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
        local BACKUP_FILE="$APP_BACKUP_DIR/backup_$TIMESTAMP.tar.gz"
        echo "==> 正在创建备份: $BACKUP_FILE ..."
        sudo tar -czf "$BACKUP_FILE" -C "$TARGET_DIR" .
        
        # 仅保留最近的 5 个备份文件
        sudo ls -t "$APP_BACKUP_DIR"/backup_*.tar.gz 2>/dev/null | tail -n +6 | xargs -r sudo rm -f
    else
        echo "==> 目标目录为空，跳过备份。"
    fi

    # 4. 覆盖部署
    echo "==> 正在更新目标目录: $TARGET_DIR ..."
    sudo mkdir -p "$TARGET_DIR"
    sudo rm -rf "${TARGET_DIR:?}"/*
    sudo cp -rf "$DEPLOY_SRC"/* "$TARGET_DIR/"

    # 5. 设置权限
    apply_permissions "$TARGET_DIR"

    # 6. 清理临时目录
    rm -rf "$TEMP_DIR"
    echo ""
    echo -e "${GREEN}✅ 部署完成！文件已成功更新至 $TARGET_DIR${NC}"
}

# 回滚主流程
do_rollback() {
    select_target_directory

    local dir_slug=$(echo "$TARGET_DIR" | tr '/' '_')
    local APP_BACKUP_DIR="$BACKUP_DIR_BASE/$dir_slug"

    if [ ! -d "$APP_BACKUP_DIR" ]; then
        echo -e "${RED}错误: 未找到目录 $TARGET_DIR 的备份记录！${NC}"
        exit 1
    fi

    mapfile -t BACKUP_FILES < <(ls -t "$APP_BACKUP_DIR"/backup_*.tar.gz 2>/dev/null)

    if [ "${#BACKUP_FILES[@]}" -eq 0 ]; then
        echo -e "${RED}错误: 备份目录下没有可用的备份包 ($APP_BACKUP_DIR)${NC}"
        exit 1
    fi

    echo ""
    echo "------------------------------------------"
    echo "可用的历史备份包："
    local idx=1
    for bk in "${BACKUP_FILES[@]}"; do
        local b_name=$(basename "$bk")
        local b_time=$(stat -c %y "$bk" 2>/dev/null || stat -f "%Sm" "$bk" 2>/dev/null || echo "未知时间")
        echo -e "  [${BLUE}$idx${NC}] $b_name (${YELLOW}生成时间: $b_time${NC})"
        ((idx++))
    done
    echo ""

    read -p "请选择要还原的备份编号 [1]: " ROLLBACK_CHOICE
    ROLLBACK_CHOICE=${ROLLBACK_CHOICE:-1}

    if ! [[ "$ROLLBACK_CHOICE" =~ ^[0-9]+$ ]] || [ "$ROLLBACK_CHOICE" -lt 1 ] || [ "$ROLLBACK_CHOICE" -gt "${#BACKUP_FILES[@]}" ]; then
        echo -e "${RED}错误: 无效的选择！${NC}"
        exit 1
    fi

    local SELECTED_BACKUP="${BACKUP_FILES[$((ROLLBACK_CHOICE-1))]}"
    echo ""
    read -p "⚠️ 确认将 $TARGET_DIR 还原至 $(basename "$SELECTED_BACKUP")？(y/N): " CONFIRM_RB
    if [[ "$CONFIRM_RB" != "y" && "$CONFIRM_RB" != "Y" ]]; then
        echo -e "${YELLOW}❌ 回滚已取消。${NC}"
        exit 0
    fi

    echo "==> 正在清空目标目录..."
    sudo rm -rf "${TARGET_DIR:?}"/*

    echo "==> 正在解压还原备份..."
    sudo tar -xzf "$SELECTED_BACKUP" -C "$TARGET_DIR"

    apply_permissions "$TARGET_DIR"
    echo ""
    echo -e "${GREEN}✅ 回滚成功！已还原至: $(basename "$SELECTED_BACKUP")${NC}"
}

# ----------------- 脚本主入口 -----------------

echo "=========================================="
echo "          公共资源 部署 & 回滚 工具       "
echo "=========================================="
echo "  [1] 部署新文件 (解压 public.zip)"
echo "  [2] 回滚至历史备份"
echo ""
read -p "请选择操作 [默认 1]: " MAIN_CHOICE
MAIN_CHOICE=${MAIN_CHOICE:-1}

case "$MAIN_CHOICE" in
    1)
        do_deploy
        ;;
    2)
        do_rollback
        ;;
    *)
        echo -e "${RED}错误: 无效选项${NC}"
        exit 1
        ;;
esac