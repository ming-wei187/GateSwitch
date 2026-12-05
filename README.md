# 网关切换 GateSwitch

<p align="center">
  <img src="AppIcon.png" width="88" alt="GateSwitch 图标">
</p>

**预设两个网关，点一下开关就切换这台 Mac 的出口。**

一个只做一件事的 macOS 菜单栏工具：想在软路由和主路由之间来回切，不用再开「系统设置 → 网络」手填网关。没有账号、不联网、不上传任何数据，只修改本机的网关与 DNS。

![版本](https://img.shields.io/badge/version-1.1.3-blue)
![系统](https://img.shields.io/badge/macOS-13%2B-lightgrey)
![语言](https://img.shields.io/badge/Swift-5.8-orange)
![许可](https://img.shields.io/badge/license-MIT-green)

## 目录

- [界面](#界面)
- [下载与安装](#下载与安装)
- [功能](#功能)
- [DNS 模式](#dns-模式)
- [家里网络与自动恢复](#家里网络与自动恢复)
- [隐私与权限](#隐私与权限)
- [从源码构建](#从源码构建)
- [版本历史](#版本历史)

## 界面

| 深色 · 展开「设置」 | 浅色 · 展开「关于」 |
| --- | --- |
| <img src="screenshots/popover-1.1.3-dark.png" width="300" alt="深色主题，设置面板内容一次显示完"> | <img src="screenshots/popover-1.1.3-light.png" width="300" alt="浅色主题，右上角主题切换按钮"> |

左：深色主题，设置的所有分组一次显示完、无空白、无需滚动；右：浅色主题，右上角太阳按钮即主题切换。

**可交互界面预览**：[在线打开（渲染后的页面）](https://ming-wei187.github.io/GateSwitch/interface-preview.html) — 可切换深色 / 浅色、展开诊断 / 记录 / 设置 / 关于四个面板。源文件在 [docs/interface-preview.html](docs/interface-preview.html)（GitHub 仓库里只会显示 HTML 源码，需下载后用浏览器打开）。

点菜单栏图标打开一个小面板：

| 区域 | 内容 |
| --- | --- |
| 顶部 | 应用图标与标题、刷新、**主题切换**（深色 ↔ 浅色，选择会记住） |
| 状态卡片 | 当前连的是哪个网关、网关 IP、切换后自动 ping 的可达性，以及开关 |
| 连接信息 | 当前网关、本机 IP、子网掩码、DNS、网络名称、网卡，可一键复制 |
| 底部四个入口 | **诊断 / 记录 / 设置 / 关于**，一次展开一个 |

**面板高度随内容自适应**：内容少就矮、内容多就高，没有空白，设置也能一次看全，不需要往下滚动。右键菜单栏图标还有「快速切换 / 刷新 / 退出」作为备用入口。

## 下载与安装

在 [Releases](https://github.com/ming-wei187/GateSwitch/releases/latest) 下载 `GateSwitch-vX.Y.Z.zip`：

1. 解压，把 `GateSwitch.app` 拖到 `/Applications` 或 `~/Applications`
2. 首次打开若被系统拦住：在访达里右键应用选「打开」，或执行 `xattr -cr /Applications/GateSwitch.app`（本包为 ad-hoc 签名，没有 Apple Developer ID）
3. **第一次**拨开关会要一次管理员密码，用来安装权限组件；之后再切换不会再询问

**升级**：直接覆盖 `GateSwitch.app` 即可。权限组件脚本自 1.0.x 起没有改动，**不需要重新输入管理员密码**；网关、DNS 模式、显示名称、家里网络记忆、开机自启、切换记录、主题偏好全部保留。

需要 **macOS 13 (Ventura)** 或更高版本。

## 功能

| 功能 | 说明 |
| --- | --- |
| 双网关切换 | 打开 / 关闭各对应一个网关，可分别设置显示名称（默认「软路由 / 主路由」） |
| DNS 三模式 | 跟随网关 / 自定义 / 保持不变，见下表 |
| 网络诊断 | 一键检测网关连通性、外网连通性、DNS 解析，显示延迟或失败原因；每次切换成功后也会自动 ping 一次网关 |
| 切换记录 | 自动记下最近 30 次切换、自动恢复 DHCP 和失败事件，可查看、清空 |
| 一键复制 | 把当前网络配置整理成文本放进剪贴板，方便发给别人或贴进工单 |
| 全局快捷键 | `⌥⌘G` 不打开面板也能直接切换（默认关闭；用 Carbon 热键实现，不需要辅助功能权限） |
| 开机自启 | 设置里开启 |
| 主题切换 | 右上角按钮在深色 / 浅色之间切换并记住选择 |
| 右键菜单 | 快速切换、刷新状态、退出 |

菜单栏图标是一条线穿过中间的节点：连着「打开时」的网关时节点是实心的，切回「关闭时」的网关时会淡下去。

## DNS 模式

| 模式 | 切换网关时 | 离开家里网络恢复 DHCP 时 |
| --- | --- | --- |
| 跟随网关（默认） | DNS 设为当前网关 | DNS 恢复为自动获取 |
| 自定义 | DNS 设为填写的地址 | DNS 恢复为自动获取 |
| 保持不变 | 不改动 DNS | 不改动 DNS |

自定义地址必须是合法 IPv4；设置里每个地址框右侧都有实时校验标记。

## 家里网络与自动恢复

`networksetup -setmanual` 设置的手动网关是绑在整张网卡上的，不跟 Wi-Fi 名称走。所以离开家里的网络后，GateSwitch 会自动恢复 DHCP，并按上表的规则处理 DNS；只有判定当前是家里网络时，才允许切换软路由 / 主路由。

家里网络以成功切换时记住的 SSID 为准；读不到 SSID 时，用当前 IP 是否与两个网关在同一子网作后备判断，掩码缺失时按 `255.255.255.0` 计算。短暂的网络抖动（VPN、Tailscale、刚从睡眠醒来）不会被误判成离开家里；解析网卡信息时只认 IPv4 网关，读不到时用系统默认路由兜底。

## 隐私与权限

- 修改网关需要管理员权限：首次切换会安装 `helper/soft-router-toggle`（`/usr/local/libexec/soft-router-toggle`）并写入对应 sudoers 规则。脚本只接受经过校验的参数，源码可审计
- 诊断只在本机跑 `ping` 和 `dscacheutil`，不向任何服务器发送数据；应用本身不联网、不上传数据
- 关于页的「在 GitHub 上查看」只会用浏览器打开项目主页

## 从源码构建

平时用上面的 Releases 即可。要从源码编译：

```bash
./build.sh                               # 生成 ~/Applications/GateSwitch.app
./package.sh build/GateSwitch-v1.1.3.zip # 生成可上传到 Release 的 zip
```

项目是单文件 SwiftUI 应用（`GateSwitch.swift`），用 `swiftc` 直接编译，不需要 Xcode 工程；`package.sh` 会先跑 `build.sh`，再把 `GateSwitch.app` 放进 zip（顶层只有 `GateSwitch.app`）。

## 版本历史

| 版本 | 主要变化 |
| --- | --- |
| **1.1.3** | 面板高度随内容自适应（消除空白、设置无需滚动）；右上角改为深浅色主题切换按钮 |
| 1.1.2 | 修复四个面板入口点开无内容；外观对齐预览页的深色 |
| 1.1.1 | 修复 macOS 13 上点菜单栏图标不弹出面板（改用 `NSStatusItem` + `NSPopover`） |
| 1.1.0 | 全新界面；新增网络诊断、切换记录、DNS 三模式、网关自定义名称、全局快捷键、关于页 |
| 1.0.x | 初版 |

各版本详细说明见 [docs/releases/](docs/releases/)。

## 许可

MIT
