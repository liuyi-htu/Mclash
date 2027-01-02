# Mclash

Mclash 是一款基于 Flutter 开发的开源代理客户端，支持 Android 和 Windows，兼容 Mihomo / Clash 配置，支持多内核管理。

[下载安装包](https://github.com/liuyi-htu/Mclash/releases) · [独立 Rust 内核](https://github.com/liuyi-htu/mclash-core) · [构建指南](docs/BUILD.md)

## 支持平台

| 平台 | 代理模式 | 内核 |
| --- | --- | --- |
| Android 7.0+ | VPN、Root TUN、TProxy、热点共享 | 默认内置 [Mclash Core](https://github.com/liuyi-htu/mclash-core)，支持下载 [Mihomo](https://github.com/MetaCubeX/mihomo/tree/Meta) 或兼容的自定义内核 |
| Windows 10+（x64） | 系统代理、TUN | 支持安装 Mihomo 或兼容的自定义内核 |

> Android VPN 模式无需 Root；Mclash Core 目前为预览版，部分功能仍待真机验证。

## 界面预览

<p align="center">
  <img src="docs/screenshots/android-home-light.png" width="240" alt="首页（浅色）">&nbsp;
  <img src="docs/screenshots/android-proxy-light.png" width="240" alt="代理面板（浅色）">&nbsp;
  <img src="docs/screenshots/android-nettest-light.png" width="240" alt="网络测试（浅色）">
</p>

<p align="center">
  <img src="docs/screenshots/android-home-dark.png" width="240" alt="首页（深色）">&nbsp;
  <img src="docs/screenshots/android-proxy-dark.png" width="240" alt="代理面板（深色）">&nbsp;
  <img src="docs/screenshots/android-nettest-dark.png" width="240" alt="网络测试（深色）">
</p>

<p align="center">
  <img src="docs/screenshots/android-edit-group-dark.png" width="240" alt="编辑代理组">&nbsp;
  <img src="docs/screenshots/android-theme-settings-dark.png" width="240" alt="主题设置">
</p>

## 构建与开发

Android、Windows 构建及测试方法见 [BUILD.md](docs/BUILD.md)。

客户端源码分别位于 [android/](android/) 和 [windows/](windows/)，共用资源位于 [assets/](assets/)。

## 开源许可

[GPL-3.0](LICENSE) · [第三方许可说明](docs/THIRD_PARTY_NOTICES.txt)
