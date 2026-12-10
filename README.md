# CSU-Net-Portal

自动认证中南大学校园网并保持登录态。

配置项：学号、密码、运营商。

- [Shell (macOS / Linux / OpenWrt)](#macos--linux--openwrt)
- [PowerShell (Windows)](#windows)

## macOS / Linux / OpenWrt
### 安装

```sh
curl -fsSL https://ssuu.us/csunet/sh/install.sh | sh
```

### 卸载

```sh
curl -fsSL https://ssuu.us/csunet/sh/uninstall.sh | sh
```

### 其他

- macOS / Linux 下会创建：
  - `~/.local/bin/csu-net-auth`
  - `~/.config/csu-net-auth/config.conf`
  - `~/.local/share/csu-net-auth/csu-net-auth.log`
- Linux 下会额外创建：
  - `~/.config/systemd/user/csu-net-auth.service`
- macOS 下会额外创建：
  - `~/Library/LaunchAgents/com.barkure.csu-net-auth.plist`
- OpenWrt 下会创建：
  - `/usr/bin/csu-net-auth.sh`
  - `/etc/init.d/csu-net-auth`
  - `/etc/config/csu-net-auth`
  - `/var/log/csu-net-auth.log`

## Windows

> **Clash Verge（系统代理 + TUN 虚拟网卡 + 全局模式 + Fake-IP）兼容增强版**：
> - 自动识别活动物理网卡（自动跳过 `Meta`/`Clash`/`Wintun`/`vEthernet` 等虚拟网卡及 `198.18.0.0/15` 网段），通过 `curl.exe --noproxy '*' --interface <物理网卡IP>` 强制直连物理出口。
> - 断网检测改用国内公共 DoH 纯 IP + HTTPS（`223.5.5.5` / `223.6.6.6`，严格校验证书），不经过 DNS 解析，彻底绕过 Clash Fake-IP 与全局模式劫持，且不受代理节点波动影响。
> - 认证请求 `https://10.1.1.1:802/eportal/portal/login` 同样走物理网卡直连，无需关闭或重启 Clash Verge。
> - 可选在 `$HOME\.config\csu-net-auth\config.ps1` 中通过 `$BIND_INTERFACE = '以太网'` 手动固定物理网卡，或通过 `$CHECK_INTERVAL = 10` 调整检测间隔（秒）。
> - （可选双保险）在 Clash Verge 的 TUN 配置中将 `10.1.1.1/32` 加入 `route-exclude-address`，平时浏览器访问认证页也不会被全局模式劫持。

### 安装（管理员 PowerShell）

本地仓库直接安装（推荐）：

```powershell
powershell -ExecutionPolicy Bypass -File .\pwsh\common\install-main.ps1
```

或从 GitHub 一键安装：

```powershell
powershell -ExecutionPolicy ByPass -c "irm https://raw.githubusercontent.com/alongbow/CSU-Net-Portal/main/pwsh/install.ps1 | iex"
```

### 卸载（管理员 PowerShell）

```powershell
powershell -ExecutionPolicy Bypass -File .\pwsh\common\uninstall-main.ps1
```

### 其他

- 安装为 Windows 服务 `csu-net-auth`，开机自启，异常退出自动重启，依赖 Windows 10 1803+ 自带的 `curl.exe`
- 该脚本会自动创建：
  - `$HOME\.local\bin\csu-net-auth.ps1`
  - `$HOME\.config\csu-net-auth\config.ps1`
  - `$HOME\.local\share\csu-net-auth\csu-net-auth.log`
  - `$HOME\.local\bin\csu-net-auth.exe`
  - `$HOME\.local\bin\csu-net-auth.xml`

## 许可证

[MIT](./LICENSE)
