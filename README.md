<p align="center">
  <img src="assets/mino.png" width="100" alt="Mino 应用图标">
</p>

<h1 align="center">Mino</h1>

<p align="center">
  <strong>为 Mac 设计的桌面便签和待办清单</strong><br>
  随手贴上，忙完揉成纸团。想再看时，点一下就摊开。
</p>

<p align="center">
  <a href="https://github.com/tyuer11/Mino-Releases/releases/latest"><strong>下载最新版</strong></a>
  &nbsp; · &nbsp; <a href="#安装">安装指南</a>
  &nbsp; · &nbsp; <a href="#在-mino-里更新">应用内更新</a>
  &nbsp; · &nbsp; <a href="#快捷键">快捷键</a>
  &nbsp; · &nbsp; <a href="https://github.com/tyuer11/Mino-Releases/releases">更新日志</a>
  &nbsp; · &nbsp; <a href="https://github.com/tyuer11/Mino-Releases/issues/new">反馈问题</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/desktop-dark.webp">
  <img src="assets/desktop-light.webp" width="100%" alt="Mino 桌面实景示例。置顶的拍照清单完成了两项，薄荷色便签记着散步路线，右侧栏列出四张便签。">
</picture>

<p align="center">
  macOS 14 或更高版本 &nbsp; · &nbsp; Apple 芯片 &nbsp; · &nbsp; 无需登录 &nbsp; · &nbsp; 本地保存<br>
  <a href="assets/desktop-light.webp">浅色预览</a> &nbsp; / &nbsp; <a href="assets/desktop-dark.webp">深色预览</a>
</p>

## 安装

1. 打开[最新版本](https://github.com/tyuer11/Mino-Releases/releases/latest)，在 **Assets** 里下载 `Mino-版本号.zip`。跳过 `Source code` 和 `appcast.xml`。
2. 解压，把 **Mino.app** 拖到「应用程序」文件夹，双击打开。若已安装旧版，请先从菜单栏退出 Mino，再替换应用。已有便签和设置会保留。
3. 按 <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>N</kbd> 新建一张便签。第一行是标题，换行写正文。写完即可关闭，Mino 会自动保存。

> [!IMPORTANT]
> 只支持配备 Apple 芯片的 Mac。可在「苹果菜单 → 关于本机」查看芯片和系统版本。Mino 使用本机临时签名，未经 Apple 公证。若 macOS 提示无法验证开发者，请先核实下载来源，并阅读 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。

## 写在桌面上，收进侧栏里

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="assets/paper.gif" width="100%" alt="拍照清单从四角向内揉成纸团，再摊回原来的位置，勾选状态保持不变。">
      <br><br>
      <strong>把便签揉成纸团</strong><br>
      鼠标移到纸张上沿，双击顶栏或点减号。把纸团拖到一边，单击就能摊开，接着写。
    </td>
    <td width="50%" valign="top">
      <img src="assets/island.gif" width="100%" alt="鼠标移向屏幕顶部，小橘猫旁展开便签列表，移开后列表收回灵动岛。">
      <br><br>
      <strong>从屏幕边缘找回便签</strong><br>
      悬停预览，点击搜索。把列表里的便签拖到桌面，松手就能在落点展开。也可以把侧栏拖到屏幕顶部中央。
    </td>
  </tr>
</table>

### 做一张拍照清单

1. 第一行写「周末去拍照」。下面写「买一卷彩色胶片」「给相机充好电」，每件事占一行。
2. 选中这两行，点右下角「待办」。按回车继续添加下一项，在空项再按一次回车就能结束清单。
3. 点行首的圆圈勾选。便签和侧栏显示这张清单的进度。灵动岛汇总各张便签的待办，跳过草稿、暂藏和废纸篓。

点顶栏的图钉，让清单留在眼前。点「…」可以换纸色，麦芽、薄荷、杏桃、雾蓝和浅藤任你选。想把图里的手写体换成系统字体，点侧栏底部的齿轮，打开「便签字体」。

### 刘海旁边的小猫

<p align="center">
  <img src="assets/cat.gif" width="600" alt="白色像素猫跳下刘海，沿底边走到右侧，咬住待办进度环再松开。">
</p>

在「设置 → 侧栏 → 把手位置」选择「顶部灵动岛」。有刘海的 Mac 上，小猫会沿刘海下方走到另一边。没有刘海的屏幕也能用。

- **圆环**表示完成比例，旁边的数字是剩余待办数。全部勾完，圆环变成绿色对勾，小猫也会庆祝。没有待办时，这里显示便签数。
- **小猫**可以换成小橘猫或白色像素猫。在 macOS 中开启「减少动态效果」，小猫就会安静下来。

## 快捷键

| 想做什么 | 默认快捷键 |
| --- | --- |
| 在任何应用中新建便签 | <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>N</kbd> |
| 搜索标题和正文 | <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>F</kbd> |
| 选择并打开搜索结果 | <kbd>↑</kbd> <kbd>↓</kbd> 选择，<kbd>Return</kbd> 打开 |
| 把当前行或选中多行转为待办，再按一次还原 | <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>L</kbd> |
| 勾选或取消勾选 | <kbd>⌘</kbd> <kbd>Return</kbd> |
| 置顶或取消置顶 | <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>P</kbd> |
| 关闭当前窗口，保留有内容的便签 | <kbd>⌘</kbd> <kbd>W</kbd> |

⌃ 是 Control，⌥ 是 Option，⌘ 是 Command，⇧ 是 Shift。新建和搜索的组合键可以在「设置 → 全局快捷键」里更改。

## 在 Mino 里更新

从 **1.3.0** 起，点侧栏底部的齿轮，找到「软件更新」，点「检查更新…」即可。使用 **1.2.8 或更早版本** 的用户，请先按上面的[安装步骤](#安装)手动升级一次。

<img src="assets/update.png" width="100%" alt="Mino 1.3.0 的软件更新设置和点击检查更新后返回的最新版提示。">

Mino 运行且联网时，默认约每 6 小时检查一次。发现新版本后会提醒一次，侧栏齿轮上也会出现橙点。点「立即更新…」查看说明，确认后下载安装并重启。关掉「自动检查更新」后，仍可随时手动检查。

## 常见问题

<details>
<summary><strong>打开后找不到 Mino，或者关掉了最后一张便签？</strong></summary>

Mino 常驻菜单栏。点击屏幕顶部两个方框叠在一起的图标，选择「新建便签」或「搜索便签」。右侧的侧栏把手也能唤出列表。要结束程序，请从菜单栏选择「退出 Mino」。

</details>

<details>
<summary><strong>关掉、折叠和删除有什么区别？</strong></summary>

折叠会在桌面上留下纸团。关闭会收起窗口，有内容的便签依然能从侧栏打开，纯空白草稿会被移除。移入废纸篓后有 5 秒可以撤销，之后也能从侧栏底部的「废纸篓」恢复，直到永久删除。

</details>

<details>
<summary><strong>共享屏幕前，怎么暂时收起所有便签？</strong></summary>

从菜单栏选择「全部暂藏」，共享结束后点「恢复」。暂藏时，鼠标悬停只会显示数量。主动点击侧栏或搜索仍能看到内容。

</details>

<details>
<summary><strong>便签存在哪里？如何导出或备份？</strong></summary>

便签保存在这台 Mac 的 `~/Library/Application Support/Mino/`，无需账号。检查更新会向 GitHub 请求版本信息，不会上传便签正文。

- **导出文字**　从菜单栏选择「导出全部便签…」，每张便签会生成一个 UTF-8 文本文件，包含已关闭和暂藏的便签，跳过空白草稿及废纸篓。
- **备份数据**　先退出 Mino，在访达按 <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>G</kbd>，粘贴上面的路径，复制整个 Mino 文件夹。TXT 导出只保留文字。

如果便签显示「未保存」，先复制正文或另存文件，再重试保存。

</details>

<details>
<summary><strong>如何核对 1.3.0 安装包？</strong></summary>

在[正式发布页](https://github.com/tyuer11/Mino-Releases/releases/tag/v1.3.0)下载 [Mino-1.3.0.zip](https://github.com/tyuer11/Mino-Releases/releases/download/v1.3.0/Mino-1.3.0.zip)。若文件保存在默认下载目录，可在终端运行以下命令。

```sh
shasum -a 256 ~/Downloads/Mino-1.3.0.zip
```

1.3.0 安装包的 SHA-256 应为 `7d033627f1e5c30c265c4d1259418323d1d9fd969875f7340894a732b0fba0b1`。若结果不同，请停止安装并重新核实文件来源。

</details>

---

遇到问题？请在 [Issues](https://github.com/tyuer11/Mino-Releases/issues/new) 里附上 Mino 版本、macOS 版本和复现步骤。提交前请遮住截图中的私人便签内容。
