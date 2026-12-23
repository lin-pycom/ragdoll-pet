<p align="center"><img src="docs/img/hero.jpg" alt="布偶猫坐在 MacBook 桌面上，旁边是半透明的服务器面板" width="100%"></p>

<h1 align="center">布偶猫桌宠</h1>

<p align="center">
  <b>住在 MacBook 桌面上的 3D 布偶猫，替你看着服务器。</b><br>
  把 CPU、内存、容器和任务变成看得见的样子；出了事，它会跑过来扒拉你的鼠标。
</p>

<p align="center">
  <a href="https://lin-pycom.github.io/ragdoll-pet/"><b>在网页上先摸摸它</b></a> &nbsp;&nbsp; <a href="../../releases/latest"><b>下载</b></a> &nbsp;&nbsp; <a href="#第一次使用">第一次使用</a> &nbsp;&nbsp; <a href="model/README.md">3D 模型</a> &nbsp;&nbsp; <a href="#加功能">加功能</a> &nbsp;&nbsp; <a href="#english">English</a>
</p>

## 它平时干什么

<table>
  <tr>
    <td width="25%"><img src="docs/img/walk-anim.webp" alt="猫在走路"></td>
    <td width="25%"><img src="docs/img/groom-anim.webp" alt="猫在舔爪"></td>
    <td width="25%"><img src="docs/img/lifted-anim.webp" alt="猫被拎起来"></td>
    <td width="25%"><img src="docs/img/sleep-anim.webp" alt="猫在睡觉"></td>
  </tr>
  <tr>
    <td><b>散步</b><br>在屏幕底边走两步</td>
    <td><b>舔爪、伸懒腰</b><br>大多数时候坐着、趴着</td>
    <td><b>随便拎</b><br>能拖、能甩，会反弹</td>
    <td><b>睡觉</b><br>嫌它走动，就让它一直睡</td>
  </tr>
</table>

- 鼠标在它身上来回蹭，它会眯起眼睛冒爱心；左右滑动可以转着看。
- 双指捏合，或按住 Option 滚动，随意调大小。
- 不挡你点别的窗口。右键可以把它收起来，只留菜单栏图标。

## 这只猫的 3D 模型，免费拿去用

<p align="center"><a href="model/README.md"><img src="docs/img/model.jpg" alt="同一只猫：站着、坐着、伸懒腰" width="100%"></a></p>

带绒毛、骨骼、眨眼和 **10 个动作**的 GLB，Blender 和网页实测可用，Unity 装 glTFast 插件后可以导入。做游戏、视频、商业项目都可以，写明出处就行（CC BY 4.0）。

<p align="center"><a href="../../releases/latest/download/ragdoll-cat-full.zip"><b>下载满毛版</b></a>（109 MB） &nbsp;&nbsp; <a href="../../releases/latest/download/ragdoll-cat.glb"><b>标准版</b></a>（74 MB） &nbsp;&nbsp; <a href="../../releases/latest/download/ragdoll-cat-light.glb"><b>不带毛的轻量版</b></a>（11 MB） &nbsp;&nbsp; <a href="https://lin-pycom.github.io/ragdoll-pet/#model">在网页上转着看</a> &nbsp;&nbsp; <a href="model/README.md">怎么用</a></p>

> **满毛版**和 Mac 版里是同一只猫，近 50 万根毛一根不减，解压后 309 MB，适合渲染。标准版 17 万根，网页展示版 8 万根，轻量版没有毛。

## 服务器怎么样，看一眼就知道

<table><tr>
  <td width="55%"><img src="docs/img/alert.jpg" alt="猫抬起爪子，气泡写着：相册停了，已经 2 分钟"></td>
  <td width="45%"><img src="docs/img/light.jpg" alt="浅色模式的面板"></td>
</tr></table>

<p align="center"><img src="docs/img/card.jpg" alt="点一下面板里的小图标，旁边弹出这个服务自己的小监控：CPU、内存、曲线、每个容器的状态，还有打开网页的按钮" width="640"></p>

- **任务自动出现**：Docker 容器、你自己写的 systemd 服务和定时任务，一出现就显示，不用登记。每 3 秒更新。
- **没事不吵**：正常的收成一排小图标；正在跑的、出问题的才展开讲。
- **点一下小图标**：弹出它自己的小监控，有简介、CPU、内存、每个容器的状态，还能一键打开它的网页或后台。双击图标直接打开网页。
- **真出事才提醒**：问题持续 15 秒以上，猫才跑到鼠标旁边，说清楚谁停了、停了多久。
- **脚本也能让它开口**：报进度、报完成、说一句话，见 [任务看板](server/TASK-BOARD.md)。

```sh
task-report photos running --name 整理照片 --progress 42
task-report photos done --say "照片都整理好啦"
```

新项目上线，登记一条，猫就认识它了。应用不用改：

```sh
task-report app photos --name 相册 --about "手机照片备份" --match immich --link "后台=https://admin.example.com"
```

用 `tailscale serve` 开的内网网页会自动认出来，不登记也能点。

## 顺手收拾菜单栏

小猫的脸和 CPU 百分比就在菜单栏上。旁边有个箭头，点一下，其他图标收起来，刘海再也挡不住要看的东西。想让哪个一直露着，按住 Command 把它拖到竖线右边。不用另装软件，也不要额外授权。

## 它只看，不动手

- 用你自己的 SSH 登录，**只运行读取命令**，全在 [`Server.swift`](Sources/Server.swift) 里，可以自己查。服务器上不用装常驻程序。
- 数据只在你的 Mac 和你的服务器之间走。没有账号，没有统计，不联网检查更新。
- 实测（MacBook Air）：内存约 400 到 600 MB；睡觉时约占一个 CPU 核的 5%，走动时更高。它是实时画的，近 50 万根毛，比普通小工具费电一些。

## 第一次使用

需要 Apple 芯片的 Mac，macOS 14 或更新。

1. 到 [Releases](../../releases/latest) 下载 zip，解压后把“布偶猫”拖进“应用程序”。
2. 打开它。应用没有经过苹果公证，第一次会被拦下：到“系统设置 → 隐私与安全性”，往下找到它，点“仍要打开”。
3. 点猫 → 设置，填服务器在 `~/.ssh/config` 里的名字。要能免密码登录，先在终端试一下 `ssh my-server`。

没有服务器也能养，只是面板没有数据。想先看看样子：

```sh
open /Applications/布偶猫.app --args -demo fake
```

**起中文名、换图标**（可选）：照着 [`config.example.json`](docs/config.example.json) 写 `~/.config/ragdoll-pet/config.json`。

| 字段 | 作用 |
|---|---|
| `names` | 容器名或服务名以 `prefix` 开头的合并成一行，显示成 `name` |
| `paused` | 这些停着是正常的，不提醒 |
| `icons` | 显示名对应的图标（SF Symbols 名字），不写会自动配 |
| `about`、`links` | 点开小图标看到的简介和网址，盖过服务器上登记的 |

## 加功能

不写代码，任何脚本和快捷指令都能指挥它：

```sh
open "ragdoll://come"                          # 走到鼠标旁边
open "ragdoll://do?action=stretch"             # 伸懒腰
```

写代码的话，新功能是一个独立的小文件，不用改猫本身，右键菜单里会自动多出开关：

- [怎么加功能](docs/加功能.md)：口令大全和完整例子
- [想改什么，看哪里](docs/改哪里.md)：文件对照表、数据怎么流动、怎么测试

## 自己编译

装好 Xcode 命令行工具，没有第三方依赖。第一次会从安装包里取猫的数据，约 80 MB：

```sh
git clone https://github.com/lin-pycom/ragdoll-pet.git && cd ragdoll-pet && ./build.sh
```

## English

A real-time 3D ragdoll cat that lives on your MacBook desktop and keeps an eye on a Linux server over SSH. Drag it, throw it, pet it. Click it for a translucent panel with CPU, memory, disk, network, containers and running jobs. Click any service icon for its own mini monitor, with links to its web pages. When something stops, it runs to your cursor and tells you.

Read-only: it uses your existing SSH login and only runs read commands, with nothing resident on the server. Requires an Apple silicon Mac with macOS 14 or later. The interface is in Chinese for now. [Try the cat in your browser](https://lin-pycom.github.io/ragdoll-pet/).

**The cat model is free to use** under CC BY 4.0: a GLB with fur, a 31-bone skeleton, a blink morph and 10 animation clips. Download [full fur](../../releases/latest/download/ragdoll-cat-full.zip) (499k hairs) or [standard](../../releases/latest/download/ragdoll-cat.glb) (170k), or read [the notes](model/README.md). Please credit "Ragdoll cat model by lin-pycom, https://github.com/lin-pycom/ragdoll-pet, CC BY 4.0".

## 更新记录

- **1.1.0（2026-12-23）**：小图标能点了，弹出小监控，一键打开网页；定时任务能看到下次几点跑；新项目用 `task-report app` 登记；公开满毛版模型。
- **1.0.0（2026-12-23）**：第一版。

从 1.0.0 升级：退出旧的，把新的拖进“应用程序”替换，设置都还在。服务器上用了 `task-report` 的，要换成新的 [`task-report`](server/task-report) 才有 `app` 命令。

## 许可

代码用 [MIT](LICENSE)。猫的 3D 模型用 [CC BY 4.0](model/LICENSE)，写明出处就能自由使用、修改、商用。来源见 [CREDITS.md](CREDITS.md)。
