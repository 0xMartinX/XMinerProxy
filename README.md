<h1 align="center">
  <img src="./assets/xminer-cover.webp" alt="XMiner · 多币种矿池转发与矿机群控">
</h1>

<p align="center"><strong>用一个 Web 控制台配置转发线路、查看矿机状态、管理多台 XMiner 节点。</strong></p>

<p align="center">当前版本 <strong>v2.16</strong></p>

<p align="center">
  <a href="https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main/Windows/xminer-2.16.exe"><img src="./assets/download-windows.svg" alt="下载 XMiner Windows x64" width="178" height="40"></a>
  <a href="https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main/Linux/xminer-2.16"><img src="./assets/download-linux.svg" alt="下载 XMiner Linux x86_64" width="178" height="40"></a>
</p>

<p align="center">
  <a href="#核心功能">核心功能</a> ·
  <a href="#安装教程">安装教程</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="https://github.com/0xMartinX/XMinerProxy/issues">问题反馈</a>
</p>

## 核心功能

### <img src="./assets/icon-ports.svg" alt="" width="22" height="22" align="absmiddle"> 多币种矿池转发

按币种创建代理端口，配置主矿池和备用矿池。按线路使用 TCP、TLS 或受支持的 XMT、XMG 接入方式，在同一控制台管理各条转发线路。

### <img src="./assets/icon-dashboard.svg" alt="" width="22" height="22" align="absmiddle"> 算力与矿机监控

查看实时和历史算力、今日与昨日同时间段对比、矿机在线状态、提交份额与延迟。通过流量和 CPU、内存图表同时掌握服务器负载。

### <img src="./assets/icon-fleet.svg" alt="" width="22" height="22" align="absmiddle"> 多节点群控

集中查看已授权节点的在线情况、币种和端口。批量编辑端口配置时可先预览变化，再应用到选定的节点。

### <img src="./assets/icon-xmt.svg" alt="" width="22" height="22" align="absmiddle"> XMT / XMG 隧道

查看隧道状态、接入矿机与端口，管理客户端推送地址。可用协议取决于币种、所用客户端及线路配置。

## 安装教程

> [!IMPORTANT]
> 全新安装的后台账号和密码均为 `root`。首次登录后请按提示修改默认密码。

### Linux x86_64

推荐使用` Ubuntu `系统服务器。用 `root` 账号登录后，复制并运行下面这条命令，就会打开安装菜单。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main/install.sh)
```

如果你用的是 `ubuntu` 这类账号，可以运行下面这条。

```bash
sudo bash -c 'bash <(curl -fsSL https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main/install.sh)'
```

首次安装选 `1`，升级选 `2`，安装指定版本选 `3`。菜单还可启动、停止服务和修改 Web 端口。

<p align="center">
  <a href="./assets/install-menu.webp"><img src="./assets/install-menu.webp" alt="XMiner 安装菜单节选，展示安装、更新、启动、停止和 Web 端口选项" width="620"></a>
</p>

新装完成后，程序位于 `/root/xminer`。安装工具会启动服务并启用开机自启。后台就绪后，在浏览器打开终端显示的「后台地址」。

一键安装或更新会调整网络设置，并关闭检测到的防火墙。想保留防火墙，可以下载页面顶部的 Linux 版手动运行。

### Windows x64

1. 在上方点击 **Windows x64** 下载，或在平台目录选择所需版本的 `xminer-*.exe`。 [Windows 下载目录](https://github.com/0xMartinX/XMinerProxy/tree/main/Windows)
2. 双击下载的程序运行，保持终端窗口开启。
3. 按启动日志显示的协议和 Web 端口，用浏览器打开后台。

### 登录后创建第一条代理

在仪表盘点击 **创建代理**，选择币种，填写监听端口与主矿池。保存后，将矿机的矿池地址指向 XMiner 服务器和刚创建的端口。

## 界面预览

以下画面截自 XMiner 前端，使用模拟数据。点击图片查看原尺寸。

### 群控节点

[![群控客户端列表及各节点的在线和算力状态](./assets/fleet.webp)](./assets/fleet.webp)

### XMT 隧道

[![XMT 隧道的在线设备数、网关状态和连接来源分布](./assets/xmt.webp)](./assets/xmt.webp)

### 手机端

使用手机浏览器查看算力，筛选币种和协议，并进入单条线路的端口详情。

<p align="center">
  <a href="./assets/mobile.webp"><img src="./assets/mobile.webp" alt="手机端 BTC 仪表盘，展示算力曲线、端口卡片和底部导航" width="320"></a>
</p>

## 问题反馈

反馈时请附上系统版本、XMiner 版本、涉及的币种和协议，以及复现步骤。截图或日志中的连接凭据可先遮盖。 [提交 GitHub Issue](https://github.com/0xMartinX/XMinerProxy/issues)
