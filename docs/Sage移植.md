# Kobo Sage 移植（Koboweread-Sage）

[English](sage-port.md) | **简体中文**

本分支在 [lyoe/Koboweread-Colour](https://github.com/lyoe/Koboweread-Colour)（它又基于 [scokyfei/Koboweread](https://github.com/scokyfei/Koboweread)）的基础上，把微信读书 1.9.7 的 Android 7 运行环境移植到 **Kobo Sage（N778）**。Sage 移植：Ckone-two。

非官方项目，与腾讯、乐天 Kobo、Google、KOReader 均无关联。这是一次性分享：欢迎提 Issue 反馈，但不保证回复或修复。

## 适用范围

| 项目 | Kobo Sage |
|---|---|
| 型号 | N778 |
| 芯片 | 全志 B300（sun8iw15p1），4 核 Cortex-A7，32 位 |
| 内存 | 内核只用 506 MB（`mem=506M`），扣掉墨水屏保留区后 Android 可用约 340 MB |
| 内核 | 4.9.56 |
| 已验证固件 | **4.38.23852**（其他固件没有对应的内核模块，安装时会被拒绝） |
| 微信读书 | 墨水屏版 1.9.7 |
| 屏幕 | 1440×1920，300 DPI |

在一台 Sage 上日常使用了约三周：安装、登录、阅读、书架同步、前光、休眠唤醒、自动开关 Wi-Fi 都验证过。

## 和 Libra 的区别以及处理方式

| 部分 | Sage 的情况 | 处理 |
|---|---|---|
| binder | 内核没开 `CONFIG_ANDROID_BINDER_IPC` | 用 Colour 版的协议 7 `binder32` 源码，按 4.9.56 编译 `binder_linux.ko` |
| ashmem、zram | 内核自带 | 直接用；zram 默认 96 MB |
| 内核模块版本 | `CONFIG_MODVERSIONS=y`，不要求签名 | 用乐天 Kobo 公开的 Sage 源码（[kobolabs/b300-sage](https://github.com/kobolabs/b300-sage)）和设备的 `/proc/config.gz` 编出内核目标文件，提取 CRC；`module_layout` 必须等于原厂 Wi-Fi 模块 `8821cs.ko` 里的 `0xa085e153`。见 `src/kmod-sage/build.sh` |
| 显示 | 全志 sunxi 显示驱动；帧缓冲本身是横向 1920×1440，8 位灰度；每个进程只有私有缓冲区，拿不到别的进程画的画面 | 显示桥锁定 FBInk 旋转、启用 REAGL；退出时不恢复画面，改由 KOReader 整屏重绘 |
| 分辨率 | 原生 1440×1920 | 默认用原生分辨率（`fast-v197/sage-native-enabled`），显示密度 448（`lcd-density` 224 × 2），字号和 Kindle Oasis 3 差不多。去掉开关就回到 720×960 放大 2 倍 |
| 触摸 | Elan，坐标横向，带笔（BTN_TOOL_PEN） | 交换 XY 并镜像；带压力的笔事件当手指处理（手指有时会被识别成笔） |
| 按键 | 电源键 116、磁力盖 35（KEY_H）、翻页键 193/194 都在 `gpio-keys` | touch-forward 按名字找设备；独占 gpio-keys，自己处理电源键和磁力盖 |
| 内存 | 很紧 | 系统进程和辅助程序不让 lowmemorykiller 杀（-800）；启动器用更小的 ART 堆；回到 KOReader 时释放内存 |

## Sage 上新增的功能

- **休眠和唤醒**：短按电源键或合上磁力盖立即休眠；用电池时空闲 3 分钟自动休眠；唤醒后回到书页。长按电源键（1 秒）回 KOReader。
- **深睡后自动关闭 Android**：睡满 8 分钟（`fast-v197/sleep-close-minutes`），在后台关掉 Android 省电；下次唤醒时 KOReader 问要不要重新打开。
- **翻页之间待机**：Wi-Fi 关着时，翻完一页、屏幕刷新完就让 CPU 待机，按键或触摸立即唤醒（约 25 ms）。
- **按界面自动开关 Wi-Fi**：在阅读页停 60 秒无网络活动就关 Wi-Fi（这样才能待机）；回到书架、书城自动打开。读到没下载的章节时，弹出提示问要不要开 Wi-Fi。
- **真实的网络状态**：Wi-Fi 断开、恢复时，Android 会收到正常的网络变化通知，微信读书恢复网络后自己继续下载，不用重启。
- **控制面板**：从屏幕顶部下滑打开，可以调亮度、色温，开关 Wi-Fi，返回书架、返回 KOReader 或关闭 Android。
- **前光**：沿右边缘上下滑调亮度，左边缘调色温；回到 KOReader 时同步。
- **低电量保护**：低于 10% 时询问；3% 时自动关闭 Android，避免没电时损坏镜像。
- **省电模式**：只在启动和开书时全速，阅读时降频。
- **离线打开**：没有 Wi-Fi 也能打开微信读书，看已经下载的书。
- **时区**：Android 用 Kobo 的时区。
- **屏蔽自更新**：启动前清掉微信读书的更新状态，并在进程里改写更新检查，防止弹出“立即更新”（1.9.7 之后的版本没有移植）。

## 默认开关

Sage 安装包默认打开下面这些（都在 `/mnt/onboard/.adds/kobo-weread-home/` 下，删掉文件就是关闭，改数字就是调整，下次打开微信读书时生效；升级时保留你改过的设置）：

| 文件 | 默认 | 作用 |
|---|---|---|
| `fast-v197/sage-native-enabled` | 有 | 原生 1440×1920；删掉回到 720×960 放大 2 倍（更省内存，字没那么清楚） |
| `fast-v197/zram-builtin-mb` | 128 | 内存压缩区大小（MB），原生模式需要 |
| `fast-v197/eco-enabled`、`eco-cpus` | 有、4 | 省电模式：阅读时降频，4 个核都保持在线 |
| `fast-v197/idle-suspend-seconds` | 180 | 用电池时空闲多久自动休眠（60、180、300、600、900、1800） |
| `fast-v197/standby-seconds` | 6 | 翻页之间安静多少秒后待机（Wi-Fi 关着时才待机）；删掉就不待机 |
| `fast-v197/wifi-auto-off` | 60 | 阅读页无网络活动多少秒后关 Wi-Fi；删掉就不自动关 |
| `fast-v197/wifi-by-screen` | 有 | 只在阅读页自动关 Wi-Fi，回到书架、书城自动打开 |
| `resident-v197/standby-reopen-disabled` | 有 | 待机后不重新打开显示设备（重新打开在测试中引起过 118 错误） |
| `resident-v197/page-keys-swapped` | 没有 | 建这个文件就交换两个翻页键 |
| `fast-v197/sleep-close-minutes` | 没有（8） | 深睡多少分钟后关闭 Android（1–120，0 = 不关） |

## 耗电（参考）

在一台 Sage 上测得：阅读时 Wi-Fi 一直开着约每小时 20%；用翻页待机、自动关 Wi-Fi 后约每小时 7–8%。Android 关闭后休眠一晚约掉 2%。都远高于 Kobo 原生阅读（每小时 1–2%）。

## 构建

```sh
KOBO_ACCEPT_ANDROID_SDK_LICENSE=1 sh bootstrap.sh
sh src/kmod-sage/build.sh                       # 可选：重新生成 kernels/4.9.56/（只支持 Linux 宿主，约 5 GB 临时空间）
KOBO_PROFILE=sage sh src/package/build-package.sh 1.9.7
```

生成 `releases/wereadkobo-1.9.7-日期-local.zip`。安装方法和 Libra 一样，见 [构建与安装.md](构建与安装.md)：把 `wereadkobo.koplugin` 放进 KOReader 的 `plugins/`，把官方 1.9.7 APK 改名为 `weread-1.9.7.apk` 放进同一目录，然后在 KOReader 菜单里安装。Sage 的包只能装在 Sage 上，Libra 的包也装不到 Sage 上。

## 使用提示

- 第一次使用前先在 KOReader 里连好 Wi-Fi；首次登录后让书架同步、书下载完。
- 想从 Kobo 首页直接打开：装 NickelMenu，见 README。
- **不要升级 Kobo 固件**：内核一变，模块就要重新编译，安装器会拒绝启动。
- 微信读书里如果出现“立即更新”，不要点。
- 黑屏或点不动：先短按一次电源键；不行就长按电源键回 KOReader，在菜单里“关闭 Android”再重新打开。

## 已知问题

- 书城 Top200 页面偶尔闪退（内存不够时）。
- 开书后头几页偶尔慢 0.4–5 秒。
- 开机后第一次网络状态广播会失败（系统还没启动完），之后每次 Wi-Fi 变化都正常。
- 自动休眠之后再合盖、再开盖能否唤醒，还没有专门测过；合盖休眠后开盖唤醒是正常的。
- 耗电比 Kobo 原生阅读高很多（见上）。

## 测试工具

- `src/sage-tools/sage-fbtest.c`：画灰阶、细线和文字，检查显示方向和各种刷新模式的耗时。
- `src/sage-tools/sage-inputprobe.c`：列出输入设备、坐标范围和按键。
