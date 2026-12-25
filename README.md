# Mino 1.3.0

这是 Mino 1.3.0（构建 21）的源代码快照，包含当时的配置、测试和构建脚本。当前的下载、开发与发布请使用 [Mino 主分支](https://github.com/tyuer11/Mino#readme)。

[获取 1.3.0](https://github.com/tyuer11/Mino/releases/tag/v1.3.0) · [MIT 许可证](LICENSE)

![Mino 桌面便签](assets/desktop-light.webp)

## 从源码构建

需要 macOS 14 或更高版本、Swift 工具链和 macOS SDK。第一次构建会通过 Swift Package Manager 下载 Sparkle。无需官方发布密钥。

```sh
./Scripts/build.sh
./Scripts/test.sh
```

构建产物为项目目录下的 `Mino.app`。开发版本和正式版本共用数据目录。打开本地构建前请先退出 Mino，备份 `~/Library/Application Support/Mino/`。
