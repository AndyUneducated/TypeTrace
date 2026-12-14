<p align="center">
  <img src="docs/images/icon.png" width="128" alt="字迹图标">
</p>

<h1 align="center">字迹 (TypeTrace)</h1>

<p align="center">一个轻量、原生的 macOS 应用，记录你每天真正打了多少字。</p>

<p align="center"><a href="README.md">English</a> · <b>简体中文</b></p>

> **状态：** 早期开发中。完整设计见 [docs/design.md](docs/design.md)（英文）。本文档随里程碑更新。

## 功能

- 统计真正上屏的字数，包括通过输入法打出的汉字，而不只是按键次数。
- 按日、周、月、年，按小时和应用，查看产出量、打字时长、速度和纠错。
- 可选保存打字原文，加密存储，查看需要 Touch ID。
- 完全不联网，应用内没有任何网络代码。
- 支持完整导出和导入，数据可以在多台 Mac 之间迁移。

## 从源码构建

需要 Xcode 16 及以上和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```bash
brew install xcodegen
xcodegen generate
open TypeTrace.xcodeproj
```

## 许可证

[MIT](LICENSE)
