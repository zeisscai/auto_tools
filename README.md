# auto_tools

个人使用的shell脚本

## Hugo

功能是将编译的静态文件 public 的压缩包解压到指定的 /var/www 目录下，并且有替换文件前的对比检查，避免复制错误，并且有备份回退功能；

## certbot_dns

针对云服务器的低价共享宽带的轻量服务器没有国际互联网访问的情况，导致无法正常的 certbot 验证：轻量服务器无法访问 certbot,certbot服务器也无法访问轻量服务器，因此只能利用dns challenge完成验证，脚本中整合了tencent cloud的dns api，功能是使用 certbot 配置 DNS 验证，自动获取 SSL 证书;

## m28c

本脚本基于[官方](https://mangopi.org/m28c)的qwrt-r25.7.1固件和openwrt-0620固件:主要整合RM500Q-GL的5G驱动和wifi6驱动+pwm风扇控制。
