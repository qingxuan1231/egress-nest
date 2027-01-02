<p align="center">
  <img src="assets/app_mark.png" width="96" alt="EgressNest">
</p>

<h1 align="center">EgressNest</h1>

<p align="center">
  简体中文 · <a href="README.en.md">English</a>
</p>

<p align="center">
  为多账号 / 多实例软件而生的多端口代理工作台：一个订阅，多个本地端口，每个端口一个固定出口。<br>
  Flutter · Windows 优先（Android / macOS / Linux 工程骨架已生成，未逐一验证）
</p>

## 多端口使用示例

![多端口使用示例：MuseIsle 多账号各绑一个本地端口，右侧 EgressNest 多实例固定出口](docs/images/museisle-multi-port.png)

> EgressNest 是为 **[MuseIsle](https://github.com/Yu-jq/museisle) 这类有多端口代理需求的软件**而开发的：
> 这类软件同时跑多个账号 / 多个实例，每个账号需要自己独立、稳定的出口 IP，
> 不能共用一个代理口、更不能串出口。
>
> 用法（上图）：左侧 MuseIsle 的代理池里，每个账号绑定一个本地端口
> （`socks5h://127.0.0.1:17890`、`17891`、`17892`……）；
> 右侧 EgressNest 多实例模式为每个端口各自选地区节点、各自实测出口 IP 与出口类型，
> 账号之间出口隔离，出口 IP 互斥开关保证多口不撞同一出口；
> 某个端口失效时拒绝连接，不会静默直连暴露真实 IP。
> 图中账号、订阅名与出口 IP 已打码。

![多实例总览：端口速览、站点连通性与逐口档案](docs/images/multi-port.png)

## 为什么做这个

普通代理客户端只有一个本地端口、一个当前节点。像 MuseIsle 这样
多账号 / 多实例并行、每个账号要固定独立出口的软件，
靠单个代理口只能让所有账号挤同一个出口，隔离无从谈起；
开多个客户端又互相打架、抢系统代理。

EgressNest 把这件事做成一等公民：

- **多实例模式**：每个实例 = 一个独立 [mihomo](https://github.com/MetaCubeX/mihomo) 内核进程 + 一个本地端口 + 一套节点选择。
  香港口、日本口、新加坡口……同时运行，互不干扰，出口逐口实测显示。
- **单端口模式**：一个内核、一个端口（默认 `27890`），订阅整包切换
  （节点 + 策略组 + 规则 + rule-providers + DNS 一起换），日常上网配置最少。
- 两种模式在总览页一键切换，互斥运行，不抢系统代理。

## 功能

### 多实例（固定出口）

- 每端口档案：地区池 / 单节点 / 原规则 / 自定义规则集四种来源，
  固定出口口不跑订阅原规则，进本口的流量全部走本口节点，出口可预期
- 出口 IP 互斥开关：多口撞同一出口 IP 时，未锁定的口自动换下一个节点并重测
- 批量重测端口：一键逐口经本端口实测出口 IP / 连通性 / 延迟，限并发、进度逐口可见
- 出口类型标注：机房 / 住宅 / 移动网络（IP 数据库标注，仅供参考，可能误判）
- 手动锁定节点不被自动切换顶走；死节点连续失败自动解锁并换同地区可用节点
- PAC 分流：按域名把不同网站指到不同端口，指定域名优先走固定口；
  目标端口未运行时命中域名被拒绝，不会直连泄漏
- 端口速览、全局流量坡峰图、逐口实时速率与累计流量

### 单端口（整包订阅）

![单端口模式：整包订阅与 AUTO 自动选优](docs/images/single-port.png)

- 订阅整包导入与切换：策略组、规则、rule-providers、DNS 随订阅一起生效，
  自定义规则覆盖层与各组选择按订阅记忆，切回来自动恢复
- 节点列表绑定当前订阅，启动即全量敲门测延迟
- AUTO 持久自动选优：勾上后周期复核、失效自动切换，切页 / 重启保留，
  只有手动点具体节点才退出 AUTO 并明示
- 规则 / 全局两种分流模式，出口 IP、国家标识与出口类型自动显示

### 探针与测速（口径分开，不混数）

- **节点延迟**：TCP 敲门到节点服务器，与路由器后台测速同量级
- **站点耗时**：经本端口 DNS + TLS + HTTPS 首字节全程，热连接取中位数
- **混合探针**：平时敲门排序选快慢，切换前完整 `generate_204` 确认真出网才切；
  完整探针低频 + 抖动 + 失败退避，不高频打站点
- 站点连通性可自定义站点（默认九站），自动刷新间隔可调；
  检测周期与上次结果跨页面保留，切回总览不重置计时、不立即重测
- 下载测速走指定端口真下载，地址可自定义并保存预设

### 其他

- 订阅库：链接 / 本地 YAML 统一管理，本地副本、更新、健康与流量信息
- 连接监控：目标、规则、链路、进程、上下行，关键字过滤，单条 / 全部断开
- 托盘图标按状态变色（停止灰 / 单端口蓝 / 多端口绿 / 接管紫 / 启动黄闪 / 异常红），
  关窗进托盘，单实例唤回
- 系统代理接管默认关；开启时开关、文案、PAC、注册表实际值四处一致，
  关闭恢复原值，不抢其他代理软件
- 简体中文 / 繁體中文 / English，深色 / 浅色 / 跟随系统
- 最小窗口 690×690，响应式布局

## 快速开始

### 安装包（Windows）

从 Releases 下载 `EgressNest-<版本>-x64-setup.exe`（仅支持 Windows x64，非 ARM64 原生包），双击安装
（免管理员，装到 `%LOCALAPPDATA%\Programs\EgressNest`，
卸载保留 `%APPDATA%\egress-nest` 下的订阅与实例配置）。
安装包未签名，SmartScreen 提示时选「仍要运行」。

### 从旧版本升级（改名前的安装）

- 旧版本装在 `%LOCALAPPDATA%\Programs` 下以旧项目名命名的目录（或曾装进 Program Files），
  安装包会认出来、装到新目录 `%LOCALAPPDATA%\Programs\EgressNest`，
  **装完自动删掉旧目录、旧快捷方式、旧注册表与旧开机自启值**，不会出现两套程序；
- 订阅、设置、端口档案在 `%APPDATA%`：新版首次启动会把旧数据目录（旧项目名）复制到
  `%APPDATA%\egress-nest\data`，**旧目录原样保留不删、不覆盖**，确认新版正常后可自行删除；
- 旧开机自启会被搬到新值名（指向新 exe），不需要重新设置。

### 使用

1. 侧栏「订阅」页添加订阅（链接或本地 YAML）
2. 多实例：为每个账号 / 实例新建一个端口，选地区池或节点，启动；
   在 MuseIsle 这类软件的代理池里，每账号绑定一个本地端口，
   填 `socks5h://127.0.0.1:<端口>`（或 `http://127.0.0.1:<端口>`），出口互不串扰
3. 单端口：选订阅，启动，代理填 `http://127.0.0.1:27890`
4. 按网址分流用规则页的 PAC 地址；看出口与连通性在总览页

## 从源码构建

环境：Flutter（Dart SDK ^3.14.4）、Windows 桌面工具链（Visual Studio C++）。

```powershell
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

产物在 `build\windows\x64\runner\Release\`。内核二进制不进仓库：
从 [MetaCubeX/mihomo releases](https://github.com/MetaCubeX/mihomo/releases)
下载 Windows amd64 版，改名为 `mihomo.exe` 放到产物目录的 `bin\` 下再分发。

> 路径含中文时 MSBuild 可能读不了中间产物，建议把仓库放在 ASCII 路径下构建，
> 或用目录联结（`mklink /J`）指向 ASCII 目录。

端到端测试需要真实内核与一份本地订阅，用环境变量传入（不要把个人路径写进代码）：

```powershell
$env:MPH_KERNEL = "build\windows\x64\runner\Release\bin\mihomo.exe"
$env:MPH_TEST_SUB = "C:\path\to\your-subscription.yaml"
flutter test test\e2e_kernel_test.dart
```

打包安装程序：把 Release 目录复制到 ASCII 暂存目录后，
用 NSIS 编译 `installer\setup.nsi`。

## 目录结构

```
lib/
  main.dart            入口：配置加载、主题、窗口
  app_state.dart       状态中枢：实例启停、探针、测速、单端口
  store.dart           本地持久化（%APPDATA%\egress-nest\data）
  config_gen.dart      按实例生成 mihomo 配置
  sub_package.dart     订阅整包解析（组 / 规则 / DNS）
  pool.dart            地区池识别与节点归类
  pac.dart             PAC 生成
  kernel.dart          内核进程托管与 REST 调用
  net_knock.dart       TCP 敲门延迟
  models.dart          数据模型
  l10n*.dart           三语言文案
  design/              设计令牌与主题
  platform/            托盘、系统代理、自启等平台层
  ui/                  各页面与组件
assets/                图标与字体（Inter / JetBrains Mono）
design/icon/           世界树图标源文件
docs/images/           README 图片
installer/setup.nsi    NSIS 安装包脚本
test/                  单元 / 冒烟 / 端到端测试
tool/                  开发探针与截图脚本（非运行时依赖）
windows/               Windows runner（托盘、单实例、窗口）
android/ macos/ linux/ 其余平台工程骨架
```

## 安全说明

- 所有代理端口只监听 `127.0.0.1`，不对局域网 / 外网开放
- 默认不接管系统代理；接管是显式开关，关闭恢复原值
- 失效拒绝不直连：端口没起来或节点不可用时连接被拒绝，
  不会悄悄退回直连暴露真实 IP
- 订阅链接与节点凭据只存在本机 `%APPDATA%\egress-nest`，
  不上传任何服务器；提交 issue / 截图前请打码订阅域名与出口 IP
- 内核控制端口使用随机 secret，仅本机可达

## 许可证

本项目以 [GNU General Public License v3.0](LICENSE) 发布。
随包分发的第三方组件（mihomo 内核、Flutter 运行时、字体等）与来源见
[NOTICE.md](NOTICE.md)。本项目与 MetaCubeX 无关。
