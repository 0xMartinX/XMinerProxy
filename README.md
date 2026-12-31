<h1 align="center">
  <img src="./assets/xminer-cover.webp" alt="XMiner · 多币种矿池转发与矿机群控">
</h1>

<p align="center"><strong>用一个 Web 控制台配置转发线路、查看矿机状态、管理多台 XMiner 节点。</strong></p>

<p align="center">
  <a href="https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main/Windows/xminer-2.17.exe"><img src="./assets/download-windows.svg" alt="下载最新版 XMiner Windows x64" width="178" height="40"></a>
  <a href="#安装教程"><img src="./assets/download-linux.svg" alt="查看 XMiner Linux x86_64 安装教程" width="178" height="40"></a>
</p>

<p align="center">
  <a href="#核心功能">功能</a> ·
  <a href="#安装教程">安装</a> ·
  <a href="#界面预览">预览</a> ·
  <a href="#支持算法与币种">币种</a> ·
  <a href="#服务协议">服务协议</a> ·
  <a href="#社区与支持">反馈</a>
</p>

## 核心功能

<!-- 为 GitHub 计算列宽时漏算的图标预留空间。 -->

<table>
  <tbody>
    <tr>
      <td nowrap>
        <img src="./assets/icon-ports.svg" alt="" width="22" height="22" align="absmiddle" hspace="3"> <strong>矿池转发</strong>&emsp;&ensp;
      </td>
      <td width="100%">     按币种开代理端口，可设置主矿池和备用矿池。</td>
    </tr>
    <tr>
      <td nowrap>
        <img src="./assets/icon-fee.svg" alt="" width="22" height="22" align="absmiddle" hspace="3"> <strong>费率设置</strong>&emsp;&ensp;
      </td>
      <td width="100%">     端口费率可调，线路支持时可选标准或同池模式。</td>
    </tr>
    <tr>
      <td nowrap>
        <img src="./assets/icon-xmt.svg" alt="" width="22" height="22" align="absmiddle" hspace="3"> <strong>安全传输</strong>&emsp;&ensp;
      </td>
      <td width="100%">     支持 TLS，搭配 XMT 客户端可加密并压缩传输。</td>
    </tr>
    <tr>
      <td nowrap>
        <img src="./assets/icon-platforms.svg" alt="" width="22" height="22" align="absmiddle" hspace="3"> <strong>跨平台</strong>&emsp;&ensp;
      </td>
      <td width="100%">     Windows x64 免安装，Linux x86_64 脚本安装。</td>
    </tr>
    <tr>
      <td nowrap>
        <img src="./assets/icon-dashboard.svg" alt="" width="22" height="22" align="absmiddle" hspace="3"> <strong>网页后台</strong>&emsp;&ensp;
      </td>
      <td width="100%">     查看算力走势、在线矿机、端口状态和日志。</td>
    </tr>
    <tr>
      <td nowrap>
        <img src="./assets/icon-fleet.svg" alt="" width="22" height="22" align="absmiddle" hspace="3"> <strong>节点群控</strong>&emsp;&ensp;
      </td>
      <td width="100%">     先预览改动，再批量修改已授权节点的端口配置。</td>
    </tr>
  </tbody>
</table>

## 安装教程

> [!IMPORTANT]
> 全新安装的后台账号和密码均为 `root`。首次登录后请按提示修改默认密码。

### Linux x86_64

推荐使用` Ubuntu `系统服务器。用 `root` 账号登录后，复制并运行下面这条命令，就会打开安装菜单。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/0xMartinX/XMinerProxy/main/install.sh)
```

如果你用的是 `ubuntu` 这类账号，先运行下面这条，再复制上面命令运行。

```bash
sudo su
```

首次安装选 `1`，升级选 `2`，安装指定版本选 `3`。菜单还可启动、停止服务和修改 Web 端口。

<p align="center">
  <a href="./assets/install-menu.webp"><img src="./assets/install-menu.webp" alt="XMiner 安装菜单节选，展示安装、更新、启动、停止和 Web 端口选项" width="620"></a>
</p>

新装完成后，程序位于 `/root/xminer`。安装工具会启动服务并启用开机自启。后台就绪后，在浏览器打开终端显示的「后台地址」。

一键安装或更新会调整网络设置，并关闭检测到的防火墙。

### Windows x64

1. 在上方点击 **Windows x64** 下载最新版。也可以在目录里选择指定版本。 [Windows 下载目录](https://github.com/0xMartinX/XMinerProxy/tree/main/Windows)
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

## 支持算法与币种

在 **创建代理** 里选择币种。部分币种还要选择矿机型号，具体选项以当前节点显示的列表为准。

<p align="center">
  <img src="./assets/supported-coins.svg" alt="常用币种示例，BTC、LTC、ZEC、BCH、ETC、PRL、KASPA、XMR" width="620">
</p>

<details>
<summary><strong>查看算法与币种对照表</strong></summary>

同池模式适用于 BTC 和 LTC。使用 XMT 接入矿机时，可选 BTC、LTC、PRL 和 ZEC。

| 算法或类型 | 币种与机型选项 |
| --- | --- |
| SHA-256d | BTC、BCH、SPACE、FB |
| Scrypt | LTC、BEL |
| Equihash | ZEC、ZEN |
| PearlHash | PRL |
| Poseidon2 Goldilocks | QTC |
| Etchash | ETC |
| Ethash | ETHW、ETHF、AVS、BTN、CAU、CLO、DOGETHER、DUBX、EGAZ、ELH、PAC、PWR、REDEV2、RTH、UBQ、XPB、ZIL |
| ETH1HASH | OCTA |
| ETHHASH2D（双挖） | ETC+ZIL、ETHF+ZIL、ETHW+ZIL |
| kHeavyHash | KASPA、KAS(>6.5T)、KAS(ks0,1,2)、KAS(ks3)、SDR(GPU)、SDR(KS0,1,2)、SDR(KS3)、ENX、PYI |
| KAWPOW | RVN、AIPG、CLORE、NEOXA、NEURAI |
| KAWPOW2 | MEWC |
| GhostRider | RTM、MAXE、MECU、NIKI、RTC、SUBI |
| RandomX | XMR、NEVO、ZEPH |
| X11 | DASH、BLOCX |
| BLAKE2b | SC、HNS |
| BLAKE2s | KDA |
| BLAKE3 | ALPH |
| BLAKE3S | IRON |
| Autolykos v2 | ERG |
| Cuckatoo32 | GRIN |
| DynexSolve | DNX |
| Eaglesong | CKB |
| KarlsenHash | KLS |
| LBRY | LBC |
| NexaPow | NEXA |
| Octopus | CFX |
| ProgPoW | SERO |
| SHA512/256d | RXD |
| zkSNARK | ALEO、ALEO(ICERIVER) |

**只需要转发连接？** 选择 `NGINX` 即可。这个选项不统计算力，也不参与抽水。

</details>

## 特别感谢

感谢各矿池公开接入说明，也感谢每一位帮忙测试、分享配置和反馈问题的用户。

<p align="center">
  <img src="./assets/pool-credits.svg" alt="F2Pool、Poolin、ViaBTC、AntPool" width="620">
</p>

## 服务协议

> [!CAUTION]
> XMiner 受香港法律监管。不同国家或地区的法律要求可能会限制此类产品与服务。使用前请确认您所在地区允许相关数字货币、矿机管理和矿池服务活动。

<details>
<summary>展开查看服务协议内容</summary>

<picture>
  <source media="(max-width: 469px)" srcset="./assets/service-agreement-mobile.svg">
  <source media="(max-width: 719px)" srcset="./assets/service-agreement-medium.svg">
  <img src="./assets/service-agreement.svg" alt="XMiner 受香港法律监管。不同国家和地区对数字货币、矿机管理及矿池服务的规定有所不同。&#10;受当地法律法规影响，部分地区或用户可能无法使用 XMiner 的全部或部分功能。&#10;XMiner 不提供 VPN 服务，无法让用户访问所在地区禁止访问的内容。&#10;XMiner 用于管理矿机、矿场和矿池转发线路，不以不正当手段获取矿机数据。矿机连接地址由设备所有者主动设置，确保其知晓矿机接入的服务和数据用途。&#10;您未被列入任何恐怖组织或恐怖活动人员名单，包括联合国安理会公布的相关名单。&#10;您未被任何国家或地区的行政、司法或执法机构限制或禁止使用 XMiner。&#10;本服务不面向古巴、伊朗、朝鲜、叙利亚的居民，也不向受相关制裁措施限制的其他用户提供。&#10;本服务不面向中国大陆及其他限制或禁止开展相关数字货币活动的国家或地区的居民。&#10;您确认，您使用 XMiner 及相关服务的行为符合所在国家或地区的法律、法规和政策。&#10;如您使用 XMiner 的行为违反适用法律、法规或政策，由此产生的法律风险和责任由您自行承担。在适用法律允许的范围内，您同意无条件且不可撤销地放弃就此向 XMiner 追索的权利。&#10;使用 XMiner 即表示您已阅读、理解并接受上述条款及限制。因您使用本软件产生的法律责任，由您依法承担。">
</picture>

</details>

## 社区与支持

遇到问题可以先在 GitHub 上查找解决办法，也欢迎提出改进建议。

<p align="center">
  <a href="https://github.com/0xMartinX/XMinerProxy/issues"><img src="./assets/browse-issues.svg" alt="查看问题" width="140" height="40"></a>
  <a href="https://github.com/0xMartinX/XMinerProxy/issues/new"><img src="./assets/new-issue.svg" alt="提交反馈" width="140" height="40"></a>
</p>

请附上系统版本、XMiner 版本、币种、协议和复现步骤。截图或日志中的密码和密钥请先遮住。
