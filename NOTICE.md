# 第三方组件与许可声明 / Third-Party Notices

本项目（EgressNest）整体以 **GNU General Public License v3.0** 发布，全文见 [LICENSE](LICENSE)。

安装包内随附下列第三方组件，来源与许可如下。

## 1. mihomo（代理内核，随包分发二进制）

| 项 | 内容 |
| --- | --- |
| 组件 | mihomo（原名 Clash.Meta） |
| 版本 | v1.19.36（安装目录 `bin\mihomo.exe`） |
| 上游 | https://github.com/MetaCubeX/mihomo |
| 下载来源 | https://github.com/MetaCubeX/mihomo/releases |
| 许可 | GPL-3.0；发行版打包口径为 `GPL-3.0-only AND MPL-2.0`（因静态链接了少量 MPL-2.0 模块，见 openSUSE Factory 的 legal-review 记录） |
| 是否修改 | 未修改，直接使用上游发布的可执行文件 |
| 源码获取 | 上游仓库 `v1.19.36` 标签源码，或 releases 页提供的源码包 |

据 openSUSE 打包评审记录，以 MPL-2.0 链接进 mihomo 二进制的模块包括：
`metacubex/zerotier-go`、`metacubex/mipstack`、`metacubex/yamux`、`hashicorp/golang-lru`；
这些模块的源码见其各自仓库，MPL-2.0 全文见 https://mozilla.org/MPL/2.0/ 。

## 2. Flutter / Dart 运行时

- Flutter Engine 与 Dart SDK：BSD-3-Clause，https://github.com/flutter/flutter
- 本项目使用的 Dart/Flutter 第三方包及其许可，随 `pubspec.lock` 记录，可在构建时用
  `flutter pub deps` 查看；各包许可见其 pub.dev 页面。

## 3. 本项目自身代码

- 许可：GPL-3.0（见 [LICENSE](LICENSE)）
- 版权：Copyright (C) 2026 EgressNest contributors

## 4. 名称说明

mihomo 项目在其 README 的 License 段落中写明：与 MetaCubeX 无关的下游项目，**名称中不得包含 "mihomo" 一词**。

本项目按此要求取名 **EgressNest**，显示名、窗口标题、安装包名、快捷方式名、安装目录、数据目录均不含该词；
仅内核二进制文件名（`bin\mihomo.exe`）与本文档第 1 节的组件归属说明保留上游原名，用于指明实际使用与分发的内核。
