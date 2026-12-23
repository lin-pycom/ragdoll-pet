# 任务看板：让桌面上的猫看到服务器任务

你 Mac 上的布偶猫经 SSH **只读**看这台服务器，每 3 秒一次。服务器上没有常驻程序、端口或定时任务。

## 1. 什么都不用做就会被看到
- **Docker 容器**：新建、停止、不健康都会显示；同一个 compose 项目合并成一行；`Exited (0)` 的一次性容器不显示。
- **systemd 服务**：`~/.config/systemd/user/` 和 `/etc/systemd/system/` 里自建的（不含 snap 和模板 `@`）。常驻服务停了会提醒；定时任务失败会提醒，正常时只计数。
- 要让“停着”被当成异常，常驻服务要写 `Restart=`，并且 `enable`。

## 1.1 新项目上线：登记一次
登记后，猫的面板里就有它的名字、简介和图标；点图标弹出小监控（CPU、内存、每个容器的状态），还能一键打开网页。约 5 秒内生效，Mac 上什么都不用改。

```sh
task-report app 编号 --name 显示名 --about "一句话说它是干什么的" --match 容器或服务名的开头 \
  --link "前台=https://..." --link "后台=https://..."        # 第一个网址是主按钮，双击图标直接打开它
task-report app list          # 看登记了哪些；app show 编号 看详细；app hide 编号 撤掉（移到 apps/old/）
```
- `--match` 可以写多个，不写就用编号去对；同一条再跑一次就是修改，没写的项保持原样（`--match`、`--link` 一写就整组换掉）。
- 用 `tailscale serve` 开的网页会自动认出来，不登记也能点；登记是为了有中文名字和公网网址。
- 没有常驻程序、只有网址的项目也能登记，会显示成一个能点的图标。
- 文件是 `~/.task-board/apps/<编号>.json`：`{"id":"photo","name":"相册","about":"手机照片备份","icon":"photo.fill","match":["immich"],"links":[{"name":"后台","url":"https://..."}]}`。网址只认 http 和 https，**不要放带密码、令牌的链接**。

## 2. 需要主动上报的
crontab 脚本、按需运行的任务、长时间跑的脚本、想告诉用户进度或结果的任务。

```sh
task-report 编号 running --name 显示名 --msg "第 3 步" --progress 40 --ttl 900
task-report 编号 done --say "课表更新好了"      # --say：猫会说出来
task-report 编号 fail --msg "登录过期"          # 猫会跑到鼠标旁边提醒
task-report run 编号 --name 显示名 -- 命令...    # 自动报开始、完成、失败，退出码不变
task-report hide 编号                           # 撤掉（移到 old/）
task-report list
```
命令在 `~/bin/task-report`；cron 和 systemd 里写全路径 `~/bin/task-report 的完整路径`。

| 状态 | 猫的反应 |
|---|---|
| `running` | 面板显示，有进度就画进度；超过 `ttl` 秒没更新，算“很久没动静”并提醒 |
| `done` | 说一句完成了；面板留 1 小时 |
| `fail`、`warn` | 持续 15 秒以上就提醒 |
| `paused` | 显示“已暂停”，不提醒 |

## 3. 容器里或别的语言
直接写文件 `~/.task-board/<编号>.json`（容器要挂载这个目录）。先写临时文件再改名，避免读到一半：
```json
{"id":"backup","state":"running","at":1798000000,"name":"备份","msg":"打包中","progress":40,"ttl":900,"say":""}
```
可选 `url`（点开能跳的网址）、`icon`（SF Symbols 图标名，例如 `leaf.fill`；不写会按名字自动配）。必填 `id`、`state`、`at`（Unix 秒）；`id` 只用字母、数字、点、横线，和文件名一致。

## 4. 规则
- **不写密码、令牌、客户信息、个人隐私**，内容会直接显示在用户屏幕上。
- `--say` 只用于值得打扰用户的事，每个任务每次运行最多一次。急事仍用 ntfy（用户可能不在电脑前）。
- 同一个任务一直用同一个编号。上报失败不能影响任务本身，脚本里可写 `task-report ... || true`。
- 这是单向的显示通道：猫不会在服务器上执行任何操作，文件内容只当文字显示。
