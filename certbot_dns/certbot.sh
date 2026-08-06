#!/usr/bin/env bash
# ============================================================================
# certbot-issue.sh — 基于腾讯云 DNS 的 Let's Encrypt 证书自动申请 / 续期脚本
#
# 原理: 通过 certbot-dns-tencentcloud 插件调用腾讯云 DNSPod API,
#       自动添加 _acme-challenge 的 TXT 记录, 完成 DNS-01 challenge,
#       全程无需人工干预, 并支持通配符域名 (*.zwiss.fun)。
#
# 用法:
#   sudo ./certbot-issue.sh install                      # 首次初始化(依赖/venv/凭证模板)
#   sudo ./certbot-issue.sh issue zwiss.fun '*.zwiss.fun'      # 签发: 裸域 + 通配符
#   sudo ./certbot-issue.sh issue dl.zwiss.fun frp.zwiss.fun   # 签发: 指定任意子域名
#   sudo ./certbot-issue.sh issue -n mycert -d a.zwiss.fun -d b.zwiss.fun  # 指定证书名
#   sudo ./certbot-issue.sh renew --dry-run              # 续期演练(不实际续期)
#   sudo ./certbot-issue.sh renew                        # 续期全部证书
#   sudo ./certbot-issue.sh status                       # 查看已签发证书
#   sudo ./certbot-issue.sh install-cron                 # 安装每日自动续期任务
# ============================================================================
set -euo pipefail

# ----------------------------- 配置区(按需修改) ---------------------------
VENV_DIR="/opt/certbot"
CERTBOT_BIN="${VENV_DIR}/bin/certbot"
CRED_FILE="${HOME}/.secrets/certbot/tencentcloud.ini"
LOG_FILE="/var/log/certbot-issue.log"
# DNS 传播等待秒数: DNSPod TXT 记录 TTL 最低 60s, 同时签发裸域+通配符时
# Let's Encrypt 可能读到旧缓存记录, 官方建议 > 60, 这里默认 70
PROPAGATION_SECONDS="${PROPAGATION_SECONDS:-70}"
# 证书注册邮箱(用于到期提醒), 建议填写; 留空则使用 --register-unsafely-without-email
EMAIL="${CERTBOT_EMAIL:-}"
# 若服务器直连 Let's Encrypt 失败(如需要走代理), 取消下面两行注释并填写:
# export http_proxy="http://127.0.0.1:3128"
# export https_proxy="http://127.0.0.1:3128"
# --------------------------------------------------------------------------

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG_FILE"; }
die() { log "错误: $*" >&2; exit 1; }

require_root() {
  [ "$(id -u)" -eq 0 ] || die "请使用 root 权限运行: sudo $0 $*"
}

# 校验凭证文件: 存在且已填入真实密钥
check_credentials() {
  [ -f "$CRED_FILE" ] || die "缺少凭证文件 ${CRED_FILE}%n请先运行: sudo $0 install"
  chmod 600 "$CRED_FILE"
  if grep -qE '替换为|YOUR_|REPLACE' "$CRED_FILE"; then
    die "凭证文件仍是模板, 请先编辑 ${CRED_FILE} 填入真实的腾讯云 SecretId / SecretKey"
  fi
}

# ----------------------------- 子命令: install ----------------------------
cmd_install() {
  require_root
  log "==> [1/4] 更新系统并安装依赖"
  apt-get update
  apt-get install -y python3 python3-dev python3-venv libaugeas-dev gcc

  log "==> [2/4] 创建 venv 并安装 certbot + 腾讯云 DNS 插件"
  [ -d "$VENV_DIR" ] || python3 -m venv "$VENV_DIR"
  "$VENV_DIR/bin/pip" install --upgrade pip
  "$VENV_DIR/bin/pip" install certbot certbot-dns-tencentcloud
  ln -sf "$CERTBOT_BIN" /usr/local/bin/certbot
  log "已安装: $("$CERTBOT_BIN" --version 2>&1 || true)"

  log "==> [3/4] 生成腾讯云凭证模板"
  mkdir -p "$(dirname "$CRED_FILE")"
  if [ ! -f "$CRED_FILE" ]; then
    cat > "$CRED_FILE" <<'EOF'
dns_tencentcloud_secret_id = 替换为你的SecretId
dns_tencentcloud_secret_key = 替换为你的SecretKey
EOF
    chmod 600 "$CRED_FILE"
    log "已生成凭证模板: ${CRED_FILE}"
    log "请编辑填入真实密钥后重新运行签发命令, 例如:"
    log "    vim ${CRED_FILE}"
    log "    sudo $0 issue zwiss.fun '*.zwiss.fun'"
  else
    log "凭证文件已存在, 跳过生成"
  fi

  log "==> [4/4] install 完成"
  log "注意: 凭证需要 QcloudDNSPodFullAccess 策略权限(腾讯云控制台 → 访问管理 CAM → 策略)"
}

# ----------------------------- 子命令: issue ------------------------------
# 支持: issue <域名...> | -d <域名>... | -n <证书名> | --staging
cmd_issue() {
  require_root
  check_credentials

  local cert_name=""
  local staging=""
  local domains=()
  while [ $# -gt 0 ]; do
    case "$1" in
      -n|--cert-name) cert_name="$2"; shift 2 ;;
      --staging)      staging="--staging"; shift ;;
      -d|--domains)   domains+=("$2"); shift 2 ;;
      *)              domains+=("$1"); shift ;;
    esac
  done
  [ "${#domains[@]}" -gt 0 ] || die "请指定要签发的域名, 例如: sudo $0 issue dl.zwiss.fun"
  for d in "${domains[@]}"; do
    [[ "$d" == *"*"* ]] && [[ "$d" != \*.* ]] && die "通配符域名应写成 *.zwiss.fun 形式(带引号), 非法: $d"
  done

  local email_args=()
  if [ -n "$EMAIL" ]; then
    email_args=(--email "$EMAIL")
  else
    email_args=(--register-unsafely-without-email)
    log "提示: 未设置 EMAIL, 证书到期前不会收到提醒; 建议在脚本头部配置"
  fi

  local cert_name_args=()
  [ -n "$cert_name" ] && cert_name_args=(--cert-name "$cert_name")

  local dns_args=()
  for d in "${domains[@]}"; do
    dns_args+=(-d "$d")
  done

  log "==> 开始签发证书: ${domains[*]}  ${staging:+[Staging 测试环境]}"
  "$CERTBOT_BIN" certonly \
    -a dns-tencentcloud \
    --dns-tencentcloud-credentials "$CRED_FILE" \
    --dns-tencentcloud-propagation-seconds "$PROPAGATION_SECONDS" \
    "${cert_name_args[@]}" \
    "${email_args[@]}" \
    --non-interactive --agree-tos \
    --keep-until-expiring \
    --post-hook 'systemctl reload nginx 2>/dev/null || true' \
    ${staging} \
    "${dns_args[@]}" \
    2>&1 | tee -a "$LOG_FILE"

  log "==> 签发流程结束。证书位于 /etc/letsencrypt/live/ 下"
  log "    Nginx 配置: ssl_certificate     /etc/letsencrypt/live/<证书名>/fullchain.pem"
  log "                ssl_certificate_key /etc/letsencrypt/live/<证书名>/privkey.pem"
}

# ----------------------------- 子命令: renew ------------------------------
cmd_renew() {
  require_root
  local dry=""
  [[ "${1:-}" == "--dry-run" ]] && dry="--dry-run"
  log "==> 续期全部证书 (${dry:-正常模式})"
  "$CERTBOT_BIN" renew ${dry} \
    --post-hook 'systemctl reload nginx 2>/dev/null || true' \
    2>&1 | tee -a "$LOG_FILE"
  log "==> 续期检查完成 (renew 会自动复用签发时的 DNS 插件配置, 无需人工干预)"
}

# ----------------------------- 子命令: status -----------------------------
cmd_status() {
  require_root
  "$CERTBOT_BIN" certificates 2>&1 | tee -a "$LOG_FILE"
}

# --------------------------- 子命令: install-cron --------------------------
cmd_install_cron() {
  require_root
  local cron_line="0 3 * * * ${CERTBOT_BIN} renew --quiet --post-hook 'systemctl reload nginx 2>/dev/null || true' >> ${LOG_FILE} 2>&1"
  ( crontab -l 2>/dev/null | grep -v 'certbot renew' || true; echo "$cron_line" ) | crontab -
  log "已安装每日 03:00 自动续期任务"
  log "查看: crontab -l | 手动触发: sudo $0 renew"
}

# ------------------------------- 入口 -------------------------------------
usage() {
  cat <<'HELP'
用法: certbot-issue.sh <命令> [参数]

命令:
  install                        首次初始化(装依赖 / 建 venv / 生成凭证模板)
  issue <域名...> [选项]         签发新证书, 支持通配符和多个子域名
                                选项: -d <域名>   显式声明域名
                                      -n <名称>   指定证书名(默认取首个域名)
                                      --staging   使用测试环境演练(不占速率配额)
  renew [--dry-run]              续期全部证书 / 演练
  status                         查看已签发证书
  install-cron                   安装每日自动续期定时任务

示例:
  sudo ./certbot-issue.sh install
  sudo ./certbot-issue.sh issue zwiss.fun '*.zwiss.fun'        # 裸域 + 通配符
  sudo ./certbot-issue.sh issue dl.zwiss.fun frp.zwiss.fun     # 指定子域名
  sudo ./certbot-issue.sh issue --staging -d test.zwiss.fun    # 测试环境签发
  sudo ./certbot-issue.sh renew --dry-run                      # 续期演练
HELP
}

main() {
  mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
  local cmd="${1:-}"
  shift 2>/dev/null || true
  case "$cmd" in
    install)       cmd_install ;;
    issue)         cmd_issue "$@" ;;
    renew)         cmd_renew "$@" ;;
    status)        cmd_status ;;
    install-cron)  cmd_install_cron ;;
    -h|--help|"")  usage ;;
    *)             die "未知命令: $cmd"; usage ;;
  esac
}

main "$@"
