<div align="center">

<img src="assets/icon.png" width="128" alt="LiveWall 图标">

# LiveWall

**把一段视频做成在 iPhone 锁屏上真正会动的实况壁纸**

[![Release](https://img.shields.io/github/v/release/ohhcarina/livewall-mac?label=%E4%B8%8B%E8%BD%BD&color=e8743b)](https://github.com/ohhcarina/livewall-mac/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-2b3a67)
![Apple 公证](https://img.shields.io/badge/Apple-%E5%B7%B2%E5%85%AC%E8%AF%81-4a90a4)
[![MIT](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

[下载](https://github.com/ohhcarina/livewall-mac/releases/latest) · [用法](#用法) · [常见问题](#常见问题) · [从源码构建](#从源码构建) · [English](#english)

<img src="assets/screenshot.jpg" width="880" alt="LiveWall 主界面：左边是锁屏预览和两行时间轴，右边是机型、动画检查和锁屏会播的 10 帧">

</div>

## 为什么做它

iOS 17 起，锁屏可以用实况照片当壁纸，点亮屏幕时动一下。可自己做的实况常常提示「动态效果不可用」，只能当静态图用；能动的也经常一跳一跳，或者播完那一下颜色发青。

原因是锁屏对视频有一套没写在文档里的规则：只播停在封面上的 10 帧，最后几帧要一步步靠近封面，单帧数据量、分辨率、色彩标签都有上限。LiveWall 是在真机上一轮一轮测出这些规则之后做成的，你只管挑片段，剩下的它来做。

## 特性

- **真正会动**：按真机测出的规则挑帧、编码，导出的壁纸点亮锁屏就动，不会只剩一张静态图。
- **先裁出要用的一段**：在「视频」页拖两端的把手；在「壁纸」页调过动画后，这里会标出壁纸动画取自整段视频的哪里，拖把手靠近它的边缘会吸住。「壁纸」页只在裁出的这段里选。
- **正放或倒放**：同一段画面可以正着播、停在末尾，也可以倒着播、停在开头，两张预览并排挑。
- **一键找最顺的起点**：点一下，起点移到封面起 20 秒内「最远还顺」的地方，颜色条标出每个起点是平滑、略有跳动还是跳动明显；也可以自己拖。
- **所见即所得**：锁屏预览带时间和日期，右栏随时给出这一段顺不顺，还会提示明暗闪烁。
- **不偏色**：封面和视频都按 Display P3 写，动画结束时不会突然发青。
- **适配多种屏幕**：面容 ID iPhone（默认）、iPhone Duo 内屏、iPhone SE、iPad、自定义比例；画面可以选「完整」（压窄，不丢内容）、「铺满」（裁切，不变形）或「模糊补边」（整幅不裁不变形，空处用它自己模糊后补上，画面靠外的部分也会渐渐变糊；方形的画面放到长屏或宽屏上很合适）。
- **裁掉黑边**：在「视频」页里拖黄色裁切框，去掉上下黑边或不要的部分（按住 ⇧ 保持比例，⌥ 两边一起收）。
- **逐帧选封面和起点**：拖封面或起点箭头时按住不动，时间轴放大到逐帧；停住时预览换成原片里那一帧。在「选起点」的画面上点或划只预览那一帧，不改起点。
- **长视频也快**：4K、240 fps、十几分钟的航拍，打开一两秒就能编辑；编辑用的小副本在后台做，拖动不卡，导出仍用原片。
- **细节多的素材也能动**：4K 航拍这类画面会自动压低单帧数据量，避免超出锁屏的上限。
- **纯本地**：不联网、不收集任何数据；只依赖系统框架，不需要 ffmpeg。

## 下载

到 [Releases](https://github.com/ohhcarina/livewall-mac/releases/latest) 下载 `LiveWall-<版本>.dmg`，把 LiveWall 拖进「应用程序」。

- macOS 14 或更新，Apple 芯片和 Intel 都可以。
- 已用 Developer ID 签名并经过 Apple 公证，双击就能打开。

## 用法

1. 把视频拖进窗口，打开后停在「视频」页。
2. 在右边选机型和画面（完整 / 铺满 / 模糊补边）。只想用视频里的一段，拖底部两端的把手；有黑边或不要的部分，拖黄色框裁掉。
3. 切到「壁纸」页（⌘2，回「视频」页是 ⌘1）。在「选封面」那一行选停住的那一帧，右栏选「正放」或「倒放」：两个方向是同一段画面，换方向时封面换到这一段的另一端。
4. 起点默认离封面 0.5 秒。想要更长的动作就把「选起点」那一行的黄色箭头往外拖（按住不动可以逐帧选，拖过远端会显示更多），或点「找最顺的起点」让它停在最远还顺的地方。锁屏点亮时用约 0.75 秒从起点播到封面。
   - 在「选起点」的画面上点一下只预览那一帧：← → 逐帧看，I / O 把起点或封面设到这一帧，按空格、Esc 或点「回到动画」返回。
5. 点「导出壁纸」，做好后在同一个弹窗里「隔空投送」到 iPhone，或「添加到『照片』」等 iCloud 同步；要把文件留在 Mac 上就点「存储到…」。
6. 在 iPhone 的「照片」里打开这张实况，点分享 ›「用作壁纸」，打开左下角的「实况」。

> 预览只是模拟。手机会在帧之间自己补画面，实际效果以手机为准。

## 常见问题

<details>
<summary><b>设成壁纸时还是提示「动态效果不可用」？</b></summary>

先确认导入的是 LiveWall 导出的那一份（隔空投送或「照片」同步），不是经过微信、网盘等压缩过的版本。如果还是不行，请[开一个 issue](https://github.com/ohhcarina/livewall-mac/issues/new)，写上 iPhone 机型、iOS 版本，最好附上导出的 `.pvt`。
</details>

<details>
<summary><b>支持哪些 iPhone？</b></summary>

真机验证过 iPhone Duo（内屏）和 iPhone 16 Pro（竖屏）。其他面容 ID 机型的屏幕比例几乎一样，应该也能用；iPhone SE、iPad 和自定义比例还没在真机上测过。
</details>

<details>
<summary><b>iPhone 拍的 HDR（杜比视界）视频能用吗？</b></summary>

可以。从 1.1.0 起导入时会按系统的方式转成普通画质（SDR）再做壁纸，锁屏实况壁纸本来就是 SDR。转换后的颜色还没在真机上逐一核对过，如果和原片差得明显，欢迎开 issue。
</details>

<details>
<summary><b>为什么锁屏上只动一下就停了？</b></summary>

这是 iOS 的设计：锁屏实况只在点亮屏幕时用约 0.75 秒播 10 帧，然后停在封面上。LiveWall 从你选的那一段里取这 10 帧（正放停在这段末尾，倒放停在开头），把想看的动作放进这一段就行。
</details>

## 在 iPhone 上直接做

iOS 版「LiveWall 实况壁纸」正在准备上架 App Store：在手机上选视频，直接存成会动的实况壁纸，不用经过 Mac。

## 从源码构建

需要 Xcode 27 或更新。

```bash
cd app
swift test                    # 引擎的单元测试
swift run LiveWall            # 直接运行（也可以 swift run LiveWall 视频文件）
scripts/build-app.sh          # 组装 dist/LiveWall.app（通用二进制，ad-hoc 签名）
scripts/make-dmg.sh           # 打成 dist/LiveWall-<版本>.dmg
```

| 目录 | 内容 |
|---|---|
| `app/Sources/LiveWallCore` | 引擎：取帧、挑帧、色彩、HEVC 编码、HEIC 封面、实况元数据。纯 Swift，只用 AVFoundation、VideoToolbox、ImageIO |
| `app/Sources/LiveWall` | Mac App（SwiftUI） |
| `app/Sources/SharedUI` | 界面部件：锁屏预览、视频画面、玻璃样式 |
| `app/Sources/livewall-cli` | 命令行，能批量出包 |

命令行示例：

```bash
swift run livewall-cli build <视频> --range 起,止 --aspect 0.4613 --name 名字 --out 输出目录
```

`--range` 是起止秒数（止 = 封面），`--aspect` 是屏幕宽高比，`--mode crop` 改成裁切，`--mode fit-blur` 改成模糊补边；加 `--reverse` 倒放，这时 `--range` 写「封面,起点」。不带参数运行 `swift run livewall-cli` 会列出全部命令。

## 致谢与许可

[MIT](LICENSE)。实况元数据的写法来自 [pudding0503/live-photo-batch](https://github.com/pudding0503/live-photo-batch)（MIT），许可见 [THIRD_PARTY/](THIRD_PARTY/)。测试样片的来源与许可见 [app/Samples/README.md](app/Samples/README.md)。

---

## English

**LiveWall turns a video clip into a Live Photo wallpaper that actually moves on the iPhone lock screen.**

Most home-made Live Photos end up as "Motion not available", or they stutter and shift colour when the lock screen plays them. The lock screen follows a set of undocumented rules: it plays only 10 frames that end on the key photo, the last steps must ease into it, and there are limits on frame size, resolution and colour tags. LiveWall was built after working those rules out on real iPhones. You pick the moment and whether it plays forward or backward; it picks the frames, encodes them and checks the result. Long 4K high-frame-rate clips open in seconds.

- Download the notarized `.dmg` from [Releases](https://github.com/ohhcarina/livewall-mac/releases/latest). macOS 14 or later, Apple silicon and Intel.
- The interface is in Chinese.
- Fully local, no network access, no data collected.
- Build from source: `cd app && swift run LiveWall` (Xcode 27+).

MIT licensed.
