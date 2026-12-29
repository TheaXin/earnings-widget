# 牛马鼓励器小组件 · Earnings Widget

**时薪 &#36;80，上班多久能赚回一张 &#36;600 的演唱会门票？**

早上 9 点开工，午休一小时不计薪。下午 5 点半，桌面上的数字刚好跳到 &#36;600。再过半小时，下班。

把这张玻璃小卡片放在 Mac 桌面上，看看今天赚了多少、离下班还有多久，喝完水顺手记一杯。

[**下载 Mac 版 v1.2.0**](https://github.com/TheaXin/earnings-widget/releases/download/v1.2.0/EarningsWidget-macOS-universal.zip)　·　[**下载 34 秒演示**](https://github.com/TheaXin/earnings-widget/releases/download/v1.2.0/EarningsWidget-Demo.mp4)　·　[更新说明](https://github.com/TheaXin/earnings-widget/releases/tag/v1.2.0)

macOS 12 及以上 · Apple 芯片与 Intel 通用 · 免费开源 · 无需账号 · 离线运行

[![演示节选。切换尺寸，打开智能取色，桌面卡片跟着壁纸改变配色](./docs/earnings-widget-demo.gif)](https://github.com/TheaXin/earnings-widget/releases/download/v1.2.0/EarningsWidget-Demo.mp4)

*点击动图可下载完整横屏视频，1080p、60 帧，含配乐。视频和控制台截图使用演示数据。*

## v1.2.0 换张壁纸，配色也跟着变

在控制台的「壁纸文字适配」选 **自动适应桌面背景**，再打开「主题色」下方的 **智能取色 · 跟随壁纸**。拖动卡片到桌面另一侧，松手后，它会根据新位置重新取色。控制台和小、中、大三档预览也一起变。

<img src="./docs/wallpaper-theme.png" width="560" alt="智能取色已开启，自动使用浅色玻璃和黑字，轮换壁纸取色保持关闭">

| 想要的效果 | 怎么设置 |
| --- | --- |
| 浅色壁纸用黑字，深色壁纸用白字 | 选择「自动适应桌面背景」。新用户默认开启，升级会保留已选的固定字色 |
| 让配色跟着壁纸走 | 打开「智能取色 · 跟随壁纸」。彩色壁纸会柔化色彩，接近黑白时使用中性灰 |
| 换回喜欢的颜色 | 关闭跟随就能恢复之前的主题色。点任一色块或自定义颜色也能直接固定 |
| 自己调玻璃底色 | 选「黑字」或「白字」，再调底色和透明度。透明度 100% 时底色完全透明。自动模式上限为 88% |
| 调玻璃的质感 | 「通透」「标准」「厚重」三档独立于底色透明度。系统开启「降低透明度」时保留原设置 |

**普通壁纸无需屏幕录制权限。** 默认从本机的壁纸图片取色。读取不到图片时，玻璃和文字跟随系统外观，主题色沿用手动选择。

**使用动态或轮换壁纸时**，如果颜色没有跟上，macOS 14 及以上可另行开启「轮换壁纸取色」。这个选项默认关闭，需要屏幕录制权限。程序只取样能明确识别的系统壁纸窗口，不保存截图。没有权限或无法确认壁纸图层时会跟随系统外观，关闭此选项即可恢复本地图片取色。

## 放在 Mac 桌面上

![牛马鼓励器与其他玻璃风格小组件并排放在桌面上](./docs/desktop-glass-integration.jpg)

按 macOS 桌面小组件的网格做了三种尺寸。透明无边框的卡片透出壁纸，配上圆角、边缘高光和轻磨砂。它作为独立的 Mac 菜单栏应用运行，打开就能用，不占 Dock。

![控制台中的深色壁纸预览。小号 163 × 163，中号 343 × 163，大号 343 × 343](./docs/dashboard-dark.png)

<details>
<summary>看看浅色壁纸上的黑字效果</summary>

![同一组演示数据在浅色壁纸上使用黑字](./docs/dashboard-light.png)

</details>

| 桌面操作 | 效果 |
| --- | --- |
| 拖动卡片空白处 | 调整位置，下次打开会记住 |
| 点右下角的锁 | 固定到桌面层，普通窗口会盖在上面。锁定时不能拖动或加减杯数，锁和齿轮仍然可用 |
| 点齿轮 | 打开控制台。未锁定时也能双击或右键打开 |
| 点菜单栏图标 | 显示或隐藏卡片、打开控制台、切换尺寸、回到右下角或退出 |

锁定只固定卡片在桌面上的位置。卡片不会显示在 macOS 的登录或锁屏界面。

## 安装或更新

1. 下载 [EarningsWidget-macOS-universal.zip](https://github.com/TheaXin/earnings-widget/releases/download/v1.2.0/EarningsWidget-macOS-universal.zip)，解压后将 `牛马鼓励器.app` 拖入「应用程序」。升级时先从菜单栏退出旧版，再替换应用。建议提前在控制台点「导出备份」。
2. 打开应用，点卡片右下角齿轮，或在菜单栏选择「打开控制台…」。第一次使用可以先选尺寸，再拖到喜欢的位置。
3. 在「打工参数」选择每周上班日、薪资单位、上下班时间、午休和发薪日。修改已有配置时，先选「薪资与作息生效日期」。
4. 等控制台提示「已保存」。如遇保存失败，保留当前输入，点「保存并重试同步」。

安装包采用 ad-hoc 本地签名，尚未经过 Apple 公证。首次打开若系统提示无法验证开发者，请先核对来源和 [SHA-256 校验值](https://github.com/TheaXin/earnings-widget/releases/download/v1.2.0/SHA256SUMS.txt)，并参阅 [Apple 的首次打开说明](https://support.apple.com/zh-cn/102445)。

## 按自己的作息来

### 收入、下班和发薪日

工作时每秒刷新预计收入，下班后停在当天的预计总额。卡片会根据时间显示距开工、午休、下班或发薪日的倒计时。中号和大号还能看本月累计收入与工时。

- **时薪**直接乘以已工作时长。**日薪**除以每日净工时得到时薪。**月薪**先除以平均每月工作日数（每周工作日数 × 52 ÷ 12），再除以每日净工时。
- 开启「午休不计薪」后，会扣除工作时段内已经过去的午休时间。比如 09:00 至 18:00、午休 13:00 至 14:00，按时薪 &#36;80 算，17:30 工作了 7 小时 30 分，预计收入 &#36;600，18:00 是 &#36;640。
- 「发薪日」可以设为每月 1 至 28 号。示例里 4 号下班时本月预计收入为 &#36;2,560，距离 15 号发薪还有 11 天。
- 想换个小目标，可以把「想换成什么」填为「演唱会门票」，「计量单位」填「张」，「小奖励单价」填 600。在大号卡片的鼓励语里就能用这个换算结果。

收入是按薪资和排班推算的税前估算。设置生效日期后，此前的日期按当时的配置计算。旧版本未记录的历史只能推算，实际出勤、税费、奖金和到账金额以工资单为准。

### 平时按周排班，节假日单独改

每周上班日只需选一次。比如下周一请假，在「节假日 / 临时调整」选那天并点「休假」。周六补班就选「补班」，只上半天可填「自定义时段」。改回「按每周设置」即可取消例外。

单独指定的日期优先。需要一次改很多天时，再展开「高级排班 · 月历批量调整」。目前需自行填写节假日和调休日期。

<details>
<summary>查看每周排班、请假和补班示例</summary>

<img src="./docs/work-schedule.png" width="590" alt="每周一至五工作，单独设置周一休假和周六补班">

</details>

### 喝水记录

解锁后点卡片上的 ＋ 记一杯，点 − 撤回一杯。跨天后今日杯数归零。默认目标和杯容量用于新记录，已有记录保留当时的目标与容量。

![控制台喝水记录，今日 4 杯，每杯 500 毫升](./docs/water-history.png)

在控制台可以直接输入今天的杯数、目标和每杯容量，再点「保存今日记录」。忘记登记时，展开「补记 / 修改某天喝水」。最多保留最近 180 条日期记录，旧记录缺失的杯容量需要补记后才能精确统计。

### 表情与鼓励语

可以用手绘小脸，也可以输入或粘贴一个自定义表情。在「鼓励语管理」里分别为开工前、上班、午休、下班和休息日选句子，也能每行写一句再点「添加并选中」。大号卡片按 15 秒、30 秒、1 分钟或 2 分钟随机轮播。某个状态全部取消勾选，就隐藏那一组。

## 数据与源码

设置和记录保存在本机 `~/Library/Application Support/NiuMaWidget/state.json`。升级沿用原目录。控制台可以导出 JSON 备份，文件中含薪资和日常记录，请妥善保管。恢复默认后，可以在当前控制台点「撤销恢复默认」。

本项目使用 Objective-C、AppKit、SwiftUI 和 WebKit。两张手写 HTML 随应用打包，无第三方运行依赖。使用包含 Swift 和 Clang 的近期 Xcode Command Line Tools，在仓库根目录运行以下命令。

```sh
./build.sh
open "dist/牛马鼓励器.app"
```

| 文件 | 用途 |
| --- | --- |
| [native/main.m](./native/main.m) | 透明 NSPanel、菜单栏、拖动与锁定、原生桥接和本地存储 |
| [native/Backdrop.swift](./native/Backdrop.swift) | 本机壁纸缩略图、区域取样、亮度和色相计算 |
| [native/AdaptiveGlass.swift](./native/AdaptiveGlass.swift) | 玻璃材质、壁纸变化响应和文字明暗选择 |
| [app/widget.html](./app/widget.html) | 卡片显示、收入估算、倒计时和喝水操作 |
| [app/dashboard.html](./app/dashboard.html) | 控制台、三档预览、排班、喝水和自定义设置 |
| [native/build.sh](./native/build.sh) · [native/compile.sh](./native/compile.sh) | 通用二进制编译、图标与页面打包、本地签名 |

[MIT 许可证](./LICENSE) · [版本记录](./CHANGELOG.md) · [反馈问题](https://github.com/TheaXin/earnings-widget/issues)

### English

Earnings Widget is a free, offline macOS menu bar app. Its transparent desktop card shows estimated earnings, time until clock-out or payday, and daily water intake. Version 1.2.0 can match the accent and text contrast to the wallpaper under the card. Local wallpaper images need no screen recording access. Optional rotating wallpaper sampling requires macOS 14 or later and permission.

[Download the universal Mac app](https://github.com/TheaXin/earnings-widget/releases/download/v1.2.0/EarningsWidget-macOS-universal.zip) · [34-second demo](https://github.com/TheaXin/earnings-widget/releases/download/v1.2.0/EarningsWidget-Demo.mp4) · macOS 12+ · Apple silicon and Intel · MIT
