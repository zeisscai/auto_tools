#!/bin/bash
#
# ImmortalWrt 25.12.1 自动编译脚本
# 目标设备: MangoPi M28C (V1.5/V1.6) - Rockchip RK3528
# 运行环境: Ubuntu 24.04 LTS
# 功能: 5G RM500Q-GL, WiFi6 MT7921E, OpenClash, SQM, UPnP, TurboAcc, PWM风扇控制, CPU性能优化
#

set -e

# ============================================================
# 颜色输出
# ============================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

# ============================================================
# 配置变量
# ============================================================
WORK_DIR="$HOME/immortalwrt-build"
BRANCH="openwrt-25.12"
JOBS=$(nproc)

# ============================================================
# 第一步: 安装编译依赖
# ============================================================
info "===== 第一步: 安装编译依赖 ====="

sudo apt update
sudo apt install -y \
    build-essential clang flex bison gawk gettext git \
    libncurses-dev libssl-dev rsync unzip \
    zlib1g-dev file wget curl \
    gcc-multilib g++-multilib p7zip-full python3 python3-pip python3-setuptools \
    libelf-dev autoconf automake libtool autopoint \
    device-tree-compiler asciidoc bash binutils bzip2 \
    cpio fastjar libfuse-dev libpcre3-dev \
    libxml-parser-perl llvm msmtp nano ninja-build \
    patch pkgconf python3-ply \
    qemu-utils scons swig texinfo uglifyjs xsltproc

info "编译依赖安装完成"

# ============================================================
# 第二步: 克隆 ImmortalWrt 源码
# ============================================================
info "===== 第二步: 克隆 ImmortalWrt 源码 (分支: $BRANCH) ====="

mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

if [ -d "immortalwrt" ]; then
    info "源码目录已存在，更新中..."
    cd immortalwrt
    git fetch --all
    git checkout "$BRANCH"
    git pull
else
    git clone -b "$BRANCH" https://github.com/immortalwrt/immortalwrt.git
    cd immortalwrt
fi

# ============================================================
# 第三步: 更新 feeds
# ============================================================
info "===== 第三步: 更新并安装 feeds ====="

./scripts/feeds update -a
./scripts/feeds install -a

# ============================================================
# 第四步: 添加额外的 feed 源
# ============================================================
info "===== 第四步: 配置额外 feed 源 ====="

# 添加 OpenClash
if ! find package -name "luci-app-openclash" -type d 2>/dev/null | grep -q .; then
    info "添加 OpenClash..."
    git clone --depth=1 https://github.com/vernesong/OpenClash.git package/luci-app-openclash 2>/dev/null || \
        warn "OpenClash 克隆失败，可能已存在于 feeds 中"
fi

# ============================================================
# 第五步: 配置 .config
# ============================================================
info "===== 第五步: 生成 .config 配置 ====="

# 先生成基础配置
cat > .config << 'BASECONFIG'
# Target System
CONFIG_TARGET_rockchip=y
CONFIG_TARGET_rockchip_rk35xx=y
CONFIG_TARGET_MULTI_PROFILE=y
CONFIG_TARGET_rockchip_rk35xx_DEVICE_mangopi_m28c=y

# Subtarget
CONFIG_TARGET_ROCKCHIP_ARMV8=y

# Build Settings
CONFIG_DEVEL=y
CONFIG_TOOLCHAINOPTS=y
CONFIG_BUSYBOX_CUSTOM=y
CONFIG_BINARY_FOLDER="bin/targets/rockchip/rk35xx"

# 优化选项
CONFIG_TARGET_OPTIMIZATION="-O2 -pipe -mcpu=cortex-a53 -mtune=cortex-a53"

BASECONFIG

# 使用 make defconfig 生成完整配置
make defconfig

# 现在用 sed 修改关键配置项
# --- 核心功能 ---

# CPU性能优化
sed -i 's/# CONFIG_PACKAGE_luci-app-cpufreq is not set/CONFIG_PACKAGE_luci-app-cpufreq=y/' .config 2>/dev/null || \
    echo "CONFIG_PACKAGE_luci-app-cpufreq=y" >> .config

# OpenClash
sed -i 's/# CONFIG_PACKAGE_luci-app-openclash is not set/CONFIG_PACKAGE_luci-app-openclash=y/' .config 2>/dev/null || \
    echo "CONFIG_PACKAGE_luci-app-openclash=y" >> .config

# UPnP
sed -i 's/# CONFIG_PACKAGE_luci-app-upnp is not set/CONFIG_PACKAGE_luci-app-upnp=y/' .config 2>/dev/null || \
    echo "CONFIG_PACKAGE_luci-app-upnp=y" >> .config

# SQM QoS
sed -i 's/# CONFIG_PACKAGE_luci-app-sqm is not set/CONFIG_PACKAGE_luci-app-sqm=y/' .config 2>/dev/null || \
    echo "CONFIG_PACKAGE_luci-app-sqm=y" >> .config

# Turbo ACC 网络加速
sed -i 's/# CONFIG_PACKAGE_luci-app-turboacc is not set/CONFIG_PACKAGE_luci-app-turboacc=y/' .config 2>/dev/null || \
    echo "CONFIG_PACKAGE_luci-app-turboacc=y" >> .config

# --- 5G 模块 RM500Q-GL 支持 (与 QWRT 完全对齐) ---
# USB 核心与控制器
echo "CONFIG_PACKAGE_kmod-usb-core=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb2=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb3=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-xhci-hcd=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-ehci=y" >> .config

# USB 串口 (AT 命令通道)
echo "CONFIG_PACKAGE_kmod-usb-serial=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-serial-option=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-serial-qualcomm=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-serial-wwan=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-acm=y" >> .config

# Quectel 专用 QMI 驱动 (RM500Q-GL 核心驱动)
echo "CONFIG_PACKAGE_kmod-qmi_wwan_q=y" >> .config
echo "CONFIG_PACKAGE_kmod-qmi_wwan_f=y" >> .config
echo "CONFIG_PACKAGE_kmod-qmi_wwan_s=y" >> .config

# 通用 WWAN/网络驱动
echo "CONFIG_PACKAGE_kmod-usb-net=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-net-qmi-wwan=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-net-cdc-ether=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-net-cdc-ncm=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-net-cdc-mbim=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-net-huawei-cdc-ncm=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-net-rndis=y" >> .config
echo "CONFIG_PACKAGE_kmod-usb-wdm=y" >> .config

# USB 工具
echo "CONFIG_PACKAGE_usb-modeswitch=y" >> .config
echo "CONFIG_PACKAGE_usbutils=y" >> .config

# Quectel CM 拨号工具
echo "CONFIG_PACKAGE_quectel-CM-5G=y" >> .config 2>/dev/null || true

# luci-app-qmodem (蜂窝网络管理界面)
echo "CONFIG_PACKAGE_luci-app-qmodem=y" >> .config 2>/dev/null || true
echo "CONFIG_PACKAGE_luci-app-qmodem-sms=y" >> .config 2>/dev/null || true
echo "CONFIG_PACKAGE_luci-app-qmodem-ttl=y" >> .config 2>/dev/null || true

# --- WiFi 6 驱动 (与 QWRT 完全对齐) ---
# MT7921E 内置 WiFi 6 (SDIO 接口)
echo "CONFIG_PACKAGE_kmod-mt7921e=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt7921-common=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt7921-firmware=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt792x-common=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt7922-firmware=y" >> .config

# MT76 通用框架 (MT7921 依赖)
echo "CONFIG_PACKAGE_kmod-mt76-connac=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt76-core=y" >> .config

# QWRT 中额外包含的 MT7615/MT7915/MT7916 驱动 (USB WiFi 适配器支持)
echo "CONFIG_PACKAGE_kmod-mt7615-common=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt7615e=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt7915-firmware=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt7915e=y" >> .config
echo "CONFIG_PACKAGE_kmod-mt7916-firmware=y" >> .config

# 无线框架
echo "CONFIG_PACKAGE_kmod-cfg80211=y" >> .config
echo "CONFIG_PACKAGE_kmod-mac80211=y" >> .config

# AP/STA 守护进程
echo "CONFIG_PACKAGE_wpad-openssl=y" >> .config
echo "CONFIG_PACKAGE_hostapd-common=y" >> .config

# 无线工具
echo "CONFIG_PACKAGE_iwinfo=y" >> .config
echo "CONFIG_PACKAGE_iw=y" >> .config
echo "CONFIG_PACKAGE_wireless-regdb=y" >> .config

# --- PWM 风扇控制 (内核 pwm-fan 驱动 + 温控) ---
echo "CONFIG_PACKAGE_kmod-hwmon-core=y" >> .config
echo "CONFIG_PACKAGE_kmod-hwmon-pwmfan=y" >> .config
echo "CONFIG_PACKAGE_kmod-thermal=y" >> .config

# --- 网络优化 ---
echo "CONFIG_PACKAGE_kmod-tcp-bbr=y" >> .config
echo "CONFIG_PACKAGE_kmod-sched-cake=y" >> .config
echo "CONFIG_PACKAGE_kmod-ifb=y" >> .config
echo "CONFIG_PACKAGE_tc-full=y" >> .config
echo "CONFIG_PACKAGE_kmod-ipt-offload=y" >> .config
echo "CONFIG_PACKAGE_kmod-nf-flow=y" >> .config

# --- 额外实用工具 ---
echo "CONFIG_PACKAGE_htop=y" >> .config
echo "CONFIG_PACKAGE_nano=y" >> .config
echo "CONFIG_PACKAGE_curl=y" >> .config
echo "CONFIG_PACKAGE_wget-ssl=y" >> .config
echo "CONFIG_PACKAGE_iperf3=y" >> .config
echo "CONFIG_PACKAGE_ethtool=y" >> .config
echo "CONFIG_PACKAGE_irqbalance=y" >> .config

# --- 全锥形NAT ---
echo "CONFIG_PACKAGE_iptables-mod-fullconenat=y" >> .config

# --- luci-app-autoreboot ---
echo "CONFIG_PACKAGE_luci-app-autoreboot=y" >> .config 2>/dev/null || true

# --- luci-app-ramfree ---
echo "CONFIG_PACKAGE_luci-app-ramfree=y" >> .config 2>/dev/null || true

# --- WireGuard VPN ---
echo "CONFIG_PACKAGE_luci-app-wireguard=y" >> .config 2>/dev/null || true
echo "CONFIG_PACKAGE_kmod-wireguard=y" >> .config

# --- PPPoE ---
echo "CONFIG_PACKAGE_ppp-mod-pppoe=y" >> .config
echo "CONFIG_PACKAGE_kmod-pppoe=y" >> .config

# --- luci-i18n 中文语言包 ---
echo "CONFIG_PACKAGE_luci-i18n-base-zh-cn=y" >> .config 2>/dev/null || true
echo "CONFIG_PACKAGE_luci-i18n-firewall-zh-cn=y" >> .config 2>/dev/null || true

# 禁用不需要的
sed -i 's/CONFIG_PACKAGE_dnsmasq=y/# CONFIG_PACKAGE_dnsmasq is not set/' .config 2>/dev/null || true
echo "CONFIG_PACKAGE_dnsmasq-full=y" >> .config

# 再次 defconfig 确保依赖完整
make defconfig

info "配置生成完成"

# ============================================================
# 第六步: 预载配置文件 (files 目录)
# ============================================================
info "===== 第六步: 创建预载配置文件 ====="

# 创建 files 目录结构
mkdir -p files/etc/board.d
mkdir -p files/etc/config
mkdir -p files/etc/modules.d
mkdir -p files/etc/init.d

# ---- PWM 风扇控制 ----
# 从 openwrt 固件 DTB 提取的 pwm-fan 配置:
#   compatible = "pwm-fan"
#   pwms = <&pwm3 0 50000 0>           // PWM3, 周期50000ns (20kHz)
#   cooling-levels = <50 100 150 200 255>  // 5档转速
#   rockchip,temp-trips = <40000 1 50000 2 60000 3 70000 4>
#                                          // 40/50/60/70°C 触发对应档位
#
# 内核驱动 kmod-hwmon-pwmfan 会自动通过 DTB 中的 pwm-fan 节点控制风扇。
# 如果 DTB 中没有该节点，则通过以下脚本手动控制。

cat > files/etc/init.d/pwm-fan << 'PWMSH'
#!/bin/sh /etc/rc.common
# PWM 风扇控制服务
# 优先使用内核 pwm-fan 驱动 (DTB pwm-fan 节点)
# 若驱动未加载，则回退到手动 PWM 控制

START=99
STOP=10

# 手动控制参数 (从 DTB 提取)
PWM_PERIOD=50000
LEVELS="50 100 150 200 255"
TRIPS="40000 50000 60000 70000"  # 毫摄氏度

find_hwmon_pwm() {
    for hwmon in /sys/class/hwmon/hwmon*; do
        if [ -f "$hwmon/name" ] && grep -q "pwm-fan" "$hwmon/name" 2>/dev/null; then
            if [ -f "$hwmon/pwm1" ]; then
                echo "$hwmon/pwm1"
                return 0
            fi
        fi
    done
    return 1
}

get_temp() {
    for zone in /sys/class/thermal/thermal_zone*/temp; do
        [ -f "$zone" ] && cat "$zone" && return 0
    done
    echo 0
}

start() {
    # 检查内核 pwm-fan 驱动是否已加载
    local pwm_path
    pwm_path=$(find_hwmon_pwm)
    if [ -n "$pwm_path" ]; then
        echo "pwm-fan kernel driver active at $pwm_path"
        echo "Fan control managed by kernel thermal framework."
        return 0
    fi

    echo "pwm-fan driver not found, attempting manual PWM control..."

    # 查找 Rockchip PWM3 设备
    local pwm_dir=""
    for dir in /sys/class/pwm/pwmchip*/; do
        if [ -d "${dir}pwm0" ] || echo "$dir" | grep -q "ffa90030"; then
            pwm_dir="$dir"
            break
        fi
    done

    if [ -z "$pwm_dir" ]; then
        echo "No PWM device found. Fan control unavailable."
        return 1
    fi

    # 导出并配置 PWM
    if [ ! -d "${pwm_dir}pwm0" ]; then
        echo 0 > "${pwm_dir}export" 2>/dev/null
        sleep 1
    fi

    local pwm="${pwm_dir}pwm0"
    echo $PWM_PERIOD > "${pwm}/period" 2>/dev/null
    echo 1 > "${pwm}/enable" 2>/dev/null
    echo 128 > "${pwm}/duty_cycle" 2>/dev/null

    echo "Manual PWM fan control started on $pwm"

    # 后台风扇控制循环
    while true; do
        local temp=$(get_temp)
        local speed=0

        if [ "$temp" -ge 70000 ]; then
            speed=255
        elif [ "$temp" -ge 60000 ]; then
            speed=200
        elif [ "$temp" -ge 50000 ]; then
            speed=150
        elif [ "$temp" -ge 40000 ]; then
            speed=100
        else
            speed=50
        fi

        echo "$speed" > "${pwm}/duty_cycle" 2>/dev/null
        sleep 5
    done &
}

stop() {
    local pid=$(pgrep -f "pwm-fan.*while")
    [ -n "$pid" ] && kill $pid 2>/dev/null
}
PWMSH

chmod +x files/etc/init.d/pwm-fan

# ---- CPU 性能优化脚本 ----
cat > files/etc/init.d/cpu-performance << 'CPUSH'
#!/bin/sh /etc/rc.common
# CPU 性能优化服务

START=98
STOP=10

start() {
    echo "Applying CPU performance optimizations..."

    # 设置 CPU 调度器为 performance
    for cpu in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        if [ -f "$cpu" ]; then
            echo "performance" > "$cpu" 2>/dev/null
        fi
    done

    # 启用 BBR 拥塞控制
    echo "bbr" > /proc/sys/net/core/default_qdisc 2>/dev/null
    echo "bbr" > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null

    # 网络优化
    echo "1" > /proc/sys/net/ipv4/tcp_fastopen 2>/dev/null
    echo "1" > /proc/sys/net/core/busy_read 2>/dev/null
    echo "1" > /proc/sys/net/core/busy_poll 2>/dev/null

    # IRQ 均衡
    if [ -x /usr/sbin/irqbalance ]; then
        /usr/sbin/irqbalance 2>/dev/null
    fi

    echo "CPU performance optimizations applied."
}
CPUSH

chmod +x files/etc/init.d/cpu-performance

# ---- 网络配置 (单口 LAN + 5G WAN) ----
cat > files/etc/config/network << 'NETCFG'
config interface 'loopback'
    option ifname 'lo'
    option proto 'static'
    option ipaddr '127.0.0.1'
    option netmask '255.0.0.0'

config globals 'globals'
    option ula_prefix 'auto'

config interface 'lan'
    option type 'bridge'
    option ifname 'eth0'
    option proto 'static'
    option netmask '255.255.255.0'
    option ip6assign '64'
    option ipaddr '192.168.5.1'

config device 'lan_eth0_dev'
    option name 'eth0'

# 5G 蜂窝网络 WAN (通过 QMI/MBIM)
config interface 'wwan'
    option proto 'dhcp'
    option metric '10'
NETCFG

# ---- 无线配置 (WiFi 6 MT7921E) ----
cat > files/etc/config/wireless << 'WIFICFG'
config wifi-device 'radio0'
    option type 'mac80211'
    option path 'platform/ffc10000.mmc/mmc_host/mmc2/mmc2:390b/mmc2:390b:1'
    option band '5g'
    option htmode 'HE40'
    option country 'CN'
    option legacy_rates '0'
    option mu_beamformer '1'
    option channel 'auto'

config wifi-iface 'default_radio0'
    option device 'radio0'
    option network 'lan'
    option mode 'ap'
    option ssid 'M28C-WiFi6'
    option encryption 'psk2'
    option key 'change_me_now'
WIFICFG

info "预载配置文件创建完成"

# ============================================================
# 第七步: 下载依赖
# ============================================================
info "===== 第七步: 下载编译依赖 ====="

make download -j"$JOBS"

# ============================================================
# 第八步: 开始编译
# ============================================================
info "===== 第八步: 开始编译 (使用 $JOBS 线程) ====="
info "首次编译可能需要较长时间，请耐心等待..."

make -j"$JOBS" V=s 2>&1 | tee build.log

# ============================================================
# 第九步: 完成
# ============================================================
info "===== 编译完成! ====="
info "固件输出目录: $WORK_DIR/immortalwrt/bin/targets/rockchip/rk35xx/"
info ""
info "烧录方法:"
info "  1. 找到 sysupgrade.img.gz 文件"
info "  2. 通过 SSH 上传到路由器: scp bin/targets/rockchip/rk35xx/*-sysupgrade.img.gz root@192.168.5.1:/tmp/"
info "  3. 在路由器上执行: sysupgrade -n /tmp/*-sysupgrade.img.gz"
info ""
info "注意: 刷机前请备份当前固件配置!"
