<p align="center">
  <img src="AppIcon.png" width="80" alt="GateSwitch 图标">
</p>
<h1 align="center">GateSwitch · 网关切换</h1>
<p align="center">在 Mac 菜单栏一键切换软路由和主路由，随时查看两个网关的延迟。</p>
<p align="center">
  <strong><a href="https://github.com/ming-wei187/GateSwitch/releases/download/v1.2.1/GateSwitch-v1.2.1.zip">下载 GateSwitch v1.2.1（ZIP）</a></strong>
  · <a href="https://github.com/ming-wei187/GateSwitch/releases/tag/v1.2.1">更新说明</a>
  · <a href="https://github.com/ming-wei187/GateSwitch/releases">所有版本</a>
</p>
<p align="center">macOS 13 或更高版本 · Apple Silicon 和 Intel 通用 · <a href="LICENSE">MIT 许可</a></p>

| 概览 · 深色 | DNS 与恢复 · 浅色 |
| :---: | :---: |
| <img src="screenshots/overview-1.2.1.png" width="340" alt="概览显示当前使用软路由，以及两个网关的地址和延迟"> | <img src="screenshots/recovery-1.2.1.png" width="340" alt="设置页可选择 DNS 模式、开启故障回退或恢复 DHCP 与自动 DNS"> |

图中使用示例网络。开关打开时走软路由，关闭时走主路由。两个地址和名称都可以自定义，切换只影响这台 Mac 上选中的网卡。

## 安装与升级

**首次安装**　下载上方 ZIP，解压后将 `GateSwitch.app` 拖到「应用程序」文件夹。打开应用，点击菜单栏里的网关图标。首次切换时，macOS 会请求管理员授权，用于安装[权限组件](helper/soft-router-toggle)。

**升级**　先退出 GateSwitch，再用解压后的应用替换旧版。首次从 1.1.x 升级时，原有网关和 DNS 设置会迁移到「家里」方案。

安装包使用本地临时签名（ad hoc），未经 Apple 公证。若 macOS 提示无法验证开发者，请先确认下载来源并核对文件校验值。

<details>
<summary>核对 v1.2.1 安装包的 SHA-256</summary>

在终端执行以下命令。如果文件保存在其他位置，请替换路径。

```bash
shasum -a 256 ~/Downloads/GateSwitch-v1.2.1.zip
```

结果应与下方一致。

```text
8d147461dace43163c42b24144b0388ca77ea2b33f75361adea84f65daf9f3fc
```

</details>

## 第一次切换

| 步骤 | 在哪里操作 | 怎么设置 |
| --- | --- | --- |
| 1 | 设置 → 方案 | 在「网络接口」中选择正在使用的网卡，例如 Wi-Fi 或以太网。 |
| 2 | 设置 → 网关 | 分别填写「打开时」和「关闭时」的网关。两个 IPv4 地址必须不同，且都与本机位于同一子网。 |
| 3 | 设置 → DNS 与恢复 | 默认使用「跟随网关」。如果要沿用现有 DNS，选择「保持不变」。 |
| 4 | 概览 | 拨动开关，查看哪张网关卡片标有「当前」。如果要检查外网和域名解析，打开「诊断」。 |

例如，本机地址为 `192.168.1.55`、子网掩码为 `255.255.255.0`，软路由和主路由分别是 `192.168.1.2` 和 `192.168.1.1`，就把这两个网关依次填入「打开时」和「关闭时」。请以实际网络为准。

## 日常使用

- **快捷切换**　在「设置 → 通用」启用全局快捷键 `⌥⌘G`，也可以右键点击菜单栏图标切换网关。「通用」页还可以设置开机自动启动，并选择在菜单栏显示图标、网关名或延迟。
- **状态与记录**　「概览」约每 15 秒更新一次网关延迟，`—` 表示暂时没有读数。「连接信息」可以一键复制。「记录」保留最近 30 条切换、恢复和错误事件。
- **网络方案**　在「设置 → 方案」为家里、公司等不同网络分别保存网卡、网关、DNS 和回退偏好，最多 32 个。顶栏选择方案只加载设置，不会切换 Wi-Fi 或清除原网卡的手动 IP。更换方案或网卡后，先成功切换一次网关，再使用自动恢复和回退。
- **导入与导出**　在「设置 → 方案」选择「导出全部」或「导入 JSON」。导入只追加方案，重名时自动编号，导入的方案默认关闭自动回退。导出文件包含未加密的网络名称和地址，请妥善保管。

## DNS 与网络恢复

在「设置 → DNS 与恢复」选择 DNS 模式。切换网关时，GateSwitch 会将所选网卡的 IPv4 配置改为手动，并沿用当前 IP 和子网掩码。

| DNS 模式 | 切换网关时 | 离开方案网络并自动恢复 DHCP 时 |
| --- | --- | --- |
| 跟随网关（默认） | 使用目标网关作为 DNS | 自动获取 DNS |
| 自定义 | 使用填写的 IPv4 地址 | 自动获取 DNS |
| 保持不变 | 保留当前 DNS | 保留当前 DNS |

**自动回退**　在「设置 → DNS 与恢复」中可开启「自动回退至主路由」，默认关闭。启用后，如果「打开时」的网关连续三轮无响应，且「关闭时」的网关可达，应用会复查网络配置和两端状态，再尝试切回。恢复后不会自动切回软路由。检测只依据网关对 ping 的响应，无法判断上游是否断网。若设备禁用 ping，请勿启用。

**离开方案网络时**，仅当网卡仍使用手动配置、网关也匹配当前方案时，应用才会尝试恢复 DHCP。应用优先用成功切换后记住的 Wi-Fi 名称识别网络，读不到名称时按子网判断。两个地点使用相同网段时，可能无法区分。

**需要手动恢复时**，在「设置 → DNS 与恢复」点击「恢复 DHCP 与自动 DNS」。确认后会清除所选网卡的手动 IP、网关和 DNS，可能短暂断网。即使选择了「保持不变」，此操作也会重置 DNS。已保存的方案会保留。

## 隐私与权限

- 无需账号，配置和历史记录保存在本机。后台检测会向当前网关和同子网的预设网关发送 ping。手动诊断还会 ping `223.5.5.5` 并通过系统解析 `example.com`。
- 首次授权会将权限组件安装到 `/usr/local/libexec/soft-router-toggle`，并写入对应的 sudoers 规则。可在「关于」查看组件状态。
- 写入前会检查所选网卡的 IPv4、掩码和目标网关，不借用其他网卡或 VPN 的默认路由。网关不能填本机 IP、网络地址或广播地址。

## 从源码构建

在装有 Swift 编译器和 macOS SDK 的 Mac 上，进入仓库目录运行以下命令。无需 Xcode 工程。

```bash
mkdir -p build
swiftc NetworkPolicy.swift Profiles.swift Tests/main.swift -o build/policy-tests
./build/policy-tests
./package.sh build/GateSwitch-v1.2.1.zip
```

`package.sh` 在临时目录构建和校验 Universal 2 应用，不会替换本机已安装的版本。如需直接安装到 `~/Applications/GateSwitch.app`，先退出旧版，再运行 `./build.sh`。

## 版本历史

| 版本 | 主要变化 |
| --- | --- |
| [1.2.1](https://github.com/ming-wei187/GateSwitch/releases/tag/v1.2.1) | 紧凑面板、分页设置、按钮悬停和按压反馈、选中项滑动过渡 |
| 1.2.0 | 双网关延迟卡片、故障回退、手动恢复、网络方案、JSON 导入导出、菜单栏显示模式、Universal 2 |
| 1.1.4 | 网关与掩码校验、DHCP 保护、异步启动、状态纠错、小屏滚动和隔离打包 |
| [1.1.3](docs/releases/release-notes-1.1.3.md) | 自适应面板、深浅色主题切换。[旧版交互预览](https://ming-wei187.github.io/GateSwitch/interface-preview.html) |
| 1.1.2 | 修复面板展开后内容为空的问题 |
| 1.1.1 | 修复 macOS 13 上点击菜单栏图标无法打开面板的问题 |
| 1.1.0 | 新增网络诊断、切换记录、三种 DNS 模式、网关自定义名称和全局快捷键 |
| 1.0.x | 初版 |
