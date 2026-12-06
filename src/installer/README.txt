微信读书 1.8.8 安装包（Kobo Libra 2 / Libra Colour / Sage + KOReader）

适用：Kobo Libra 2（固件 4.34.20097 或 4.38.23852），或 Kobo Libra Colour（固件 4.42.23303），或 Kobo Sage（固件 4.38.23852，只能用 Sage 版安装包）；KOReader 装在 .adds/koreader。
需要：约 2.3 GB 可用空间；Wi-Fi；一个微信账号（扫码登录）。

安装
1. 用 USB 连接电脑，把整个 wereadkobo.koplugin 文件夹复制到
   .adds/koreader/plugins/ 下，然后安全弹出。
2. 在 KOReader 里重启（菜单 → 退出 → 重启 KOReader）。
3. 菜单 → 工具（扳手）→ 微信读书 1.8.8（安装）→ 安装微信读书 1.8.8。
   安装约 5–10 分钟，屏幕显示进度条；期间接上电源，不要连接 USB、不要关机。
   点按进度条可隐藏，安装继续；菜单里“查看安装进度”可重新显示。
4. 完成后按提示重启 KOReader，菜单变为“微信读书 1.8.8（安装版）”：
   “Android 启动器”→ 在启动器里打开微信读书 → 同意协议 → 微信扫码登录。

安装位置：.adds/kobo-weread-home（含 2 GB 镜像 graphics-v188.img）。
安装后可在菜单里“删除安装包”释放约 250 MB；“卸载”会删除安装位置的全部内容。

注意
- 实测同一账号在同一台 Kobo 的两个微信读书版本之间只能保持一边登录；登录新安装会让另一边退出。
- Android 所需的内核模块按固件内核分别提供；安装包里没有当前内核的模块时安装会停止。4.34.20097 与 4.38.23852 都在实机上验证过；Libra Colour 4.42.23303 由 Koboweread-Colour 移植。

Kobo Sage（Koboweread-Sage）
- 画面按 720×960 渲染、放大 2 倍显示，默认显示密度 224（fast-v197/lcd-density）。
  微信读书字号 18 时一行约 20 个字。要换成别的密度，把 lcd-density 的内容改成想要的数值（100–480，
  例如 320）；不要删除这个文件，删除后原地升级会重新装上 224。
- 原生分辨率（试验）：在 fast-v197 下建一个空文件 sage-native-enabled，下次启动 Android 时按屏幕原生
  1440×1920 渲染、不再放大，字的边缘更平滑；显示密度自动取 lcd-density 的 2 倍（224→448），字号不用重调。
  内存占用多约 45–70 MB。删掉这个文件就回到 720×960。lcd-density 超过 240 时不能用原生模式。
- 压缩内存（zram）默认 96 MB；在 fast-v197/zram-builtin-mb 写一个数（16–256）可改大小。
- 翻页键：resident-v197/page-keys-swapped 存在时上键下一页、下键上一页（原地升级会保留）。
- “阅读优化”里的“超时自动休眠”在 Sage 上还没有适配，请保持关闭。
- 偶尔点击没有反应：触摸屏偶尔把手指误认成手写笔。现在默认把“压在屏幕上的笔”当手指处理
  （和 KOReader 一样），只忽略悬停的笔。仍点不动时，用手指按住两三秒再点。
  可在 resident-v197/pen-mode 写入一个词来切换（下次启动 Android 生效）：
    contact  默认：有压力的笔当手指，悬停的笔忽略
    all      笔的数据全部当手指（悬停也算；适合没有手写笔的 Sage）
    ignore   笔的数据全部忽略（旧行为）
- 双键按住 2 秒后松手可回到 Android 启动器；启动器里“返回 KOReader”或按电源键回到 KOReader。
- 前光（亮度和色温）：
    在屏幕右边缘（靠翻页键一侧）从边上开始上下滑调亮度，左边缘上下滑调色温（往上更亮、更暖）；
    在边缘点按、横滑或按住不动照常交给微信读书。
    启动器主页也有“亮度”“色温”两个滑块和 −/＋ 键。回到 KOReader 时前光值会同步过去。
    关闭边缘滑动：建 resident-v197/edgelight-disabled（只关色温：edgewarmth-disabled）。

从 Kobo 主页直接打开（推荐的日常入口）
需要先装好 NickelMenu（https://github.com/pgaskin/NickelMenu），并且已经按上面的步骤装好微信读书。
1. 把本文件夹里的 nickelmenu-weread 复制到 .adds/nm/ 下，改名为 weread（即 .adds/nm/weread）。
2. Kobo 主页的 NickelMenu 菜单里会出现“微信讀書”（没出现就重启一次 Kobo）。
3. 点它会启动 KOReader，联网后自动打开 Android 启动器和微信读书；按电源键回到 KOReader，
   菜单里“关闭 Android”退出。
菜单名用繁体，是因为 Kobo 的界面字体（英文界面和繁体中文界面）可能缺简体的“读”“书”，会显示成方块。
