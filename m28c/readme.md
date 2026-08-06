# MangoPi M28C ImmortalWrt 自动编译项目

## 项目概述

本项目为 MangoPi M28C (V1.5/V1.6) 路由器提供一键编译 ImmortalWrt 25.12.1 固件的自动化脚本。脚本基于对现有 QWRT 固件和 OpenWrt 固件的深度分析（SSH 连接提取硬件信息 + 固件解包提取设备树），生成与硬件完全匹配的编译配置。

## 原始需求

- 编译 ImmortalWrt 25.12.1
- 运行环境：Ubuntu 24.04 LTS；本机环境：Windows 11
- 支持 5G 模块 RM500Q-GL
- 插件：CPU性能优化、OpenClash、UPnP、SQM QoS、Turbo ACC、PWM风扇控制
- 优化 WiFi 6 驱动

## 编译脚本介绍

本脚本基于[官方](https://mangopi.org/m28c)的qwrt-r25.7.1固件和openwrt-0620固件:主要整合RM500Q-GL的5G驱动和wifi6驱动+pwm风扇控制。

`build_immortalwrt.sh` 是一个全自动化的 ImmortalWrt 固件编译脚本，包含以下 9 个步骤：

1. **安装编译依赖** - 自动安装 Ubuntu 24.04 所需的所有编译工具链
2. **克隆源码** - 从 GitHub 拉取 ImmortalWrt 25.12 分支源码
3. **更新 feeds** - 安装软件包索引
4. **配置额外 feed** - 添加 OpenClash 等第三方插件源
5. **生成 .config** - 根据硬件信息自动生成编译配置
6. **预载配置文件** - 创建 files/ 目录，包含网络、无线、PWM 风扇等预配置
7. **下载依赖** - 预下载所有编译所需的源码包
8. **开始编译** - 多线程并行编译，日志输出到 build.log
9. **完成提示** - 输出固件路径和烧录方法

### 硬件适配信息（从路由器提取）

| 项目 | 值 |
|------|-----|
| 设备 | MangoPi M28C (V1.5/V1.6) |
| SoC | Rockchip RK3528 (ARM Cortex-A53 x4) |
| 架构 | aarch64 (ARMv8) |
| Target | rockchip/rk35xx |
| 5G 模块 | Quectel RM500Q-GL (USB Bus 004) |
| WiFi | MT7921E (WiFi 6, HE40, SDIO 接口) |
| 网口 | eth0 单口 LAN (192.168.5.1) |
| RAM | ~1GB |

### 包含的插件与功能

| 类别 | 插件/功能 |
|------|----------|
| 代理工具 | OpenClash, SSR-Plus |
| 网络优化 | SQM QoS, UPnP, Turbo ACC (全锥形NAT/SFE/BBR) |
| CPU 优化 | luci-app-cpufreq (performance 调度器) |
| PWM 风扇 | 内核 pwm-fan 驱动 + kmod-hwmon-pwmfan (5档温控: 40/50/60/70°C) |
| 5G 蜂窝 | Quectel QMI 驱动 (qmi_wwan_q/f/s), luci-app-qmodem, quectel-CM-5G |
| WiFi 6 | MT7921E 完整驱动链, HE40 模式, MU-BF |
| VPN | WireGuard, OpenVPN, IPSec, PPTP |
| 其他 | WireGuard, zerotier, Alist, htop, iperf3 |

### 5G 驱动（与 QWRT 完全对齐）

- kmod-qmi_wwan_q / kmod-qmi_wwan_f / kmod-qmi_wwan_s (Quectel 专用 QMI 驱动)
- kmod-usb-serial-qualcomm / kmod-usb-serial-option / kmod-usb-serial-wwan
- kmod-usb-net-qmi-wwan / kmod-usb-net-cdc-mbim / kmod-usb-net-cdc-ncm
- kmod-usb-net-huawei-cdc-ncm / kmod-usb-net-rndis
- quectel-CM-5G (拨号工具)
- luci-app-qmodem (Web 管理界面)

### WiFi 6 驱动（与 QWRT 完全对齐）

- kmod-mt7921e / kmod-mt7921-common / kmod-mt7921-firmware
- kmod-mt792x-common / kmod-mt7922-firmware
- kmod-mt76-connac / kmod-mt76-core
- kmod-mt7615e / kmod-mt7915e / kmod-mt7916-firmware (通用 MT76 驱动)
- wpad-openssl + hostapd-common
- wireless-regdb

### PWM 风扇控制（从 openwrt 固件 DTB 提取）

```
//pwm-fan {
    compatible = "pwm-fan";
    cooling-levels = <50 100 150 200 255>;   // 5档转速
    pwms = <&pwm3 0 50000 0>;                // PWM3, 20kHz
    rockchip,temp-trips = <40000 1>,         // 40°C -> 档1
                          <50000 2>,         // 50°C -> 档2
                          <60000 3>,         // 60°C -> 桌3
                          <70000 4>;         // 70°C -> 档4
};
```

## 运行环境要求

### 编译服务器

| 项目 | 要求 |
|------|------|
| 操作系统 | Ubuntu 24.04 LTS |
| 架构 | x86_64 (amd64) |
| 内存 | 建议 4GB 以上 |
| 磁盘 | 至少 30GB 可用空间 |
| 网络 | 需要访问 GitHub（可能需要代理） |
| 权限 | 需要 sudo 权限 |

### 本地环境（非必需，仅用于 SSH 提取信息）

| 项目 | 值 |
|------|-----|
| 操作系统 | Windows 11 |
| 路由器 IP | 192.168.5.1 |
| SSH 凭据 | root / qwrtadmin |

## 使用方法

```bash
# 1. 将脚本上传到 Ubuntu 服务器
scp build_immortalwrt.sh user@your-server:~/

# 2. 登录服务器
ssh user@your-server

# 3. 赋予执行权限并运行
chmod +x build_immortalwrt.sh
./build_immortalwrt.sh
```

编译完成后，固件位于 `~/immortalwrt-build/immortalwrt/bin/targets/rockchip/rk35xx/` 目录下。

## 烧录方法

```bash
# 上传固件到路由器
scp bin/targets/rockchip/rk35xx/*-sysupgrade.img.gz root@192.168.5.1:/tmp/

# SSH 登录路由器并刷机
ssh root@192.168.5.1
sysupgrade -n /tmp/*-sysupgrade.img.gz
```

> 注意：刷机前请备份当前固件配置！

## 项目文件说明

| 文件 | 说明 |
|------|------|
| `build_immortalwrt.sh` | 自动编译脚本（主文件） |
| `readme.md` | 本说明文件 |
| `dev.md` | 开发背景信息与提取方法 |
| `ssh.md` | 路由器 SSH 连接信息 |
| `qwrt-*.img.gz` | 路由器当前运行的 QWRT 固件包 |
| `openwrt-*.img.gz` | 含 PWM 风扇控制的 OpenWrt 固件包 |

---

