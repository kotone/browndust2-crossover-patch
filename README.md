# Brown Dust II CrossOver 补丁

**[下载最新版补丁 ZIP](https://github.com/kotone/browndust2-crossover-patch/releases/latest/download/BD2-CrossOver-Multi.zip)** · [发布说明](https://github.com/kotone/browndust2-crossover-patch/releases/latest)

**能正常启动、登录并进入游戏，就不用打补丁。** 遇到启动闪退、Google 登录窗口白屏或崩溃、按键重复输入时，使用同一个 **安装补丁.command**。无需按游戏版本选包。

已安装游戏的用户可直接跳到[安装补丁](#安装补丁)。

## 推荐运行环境

打开 macOS 上的 CrossOver，选择「容器」→「新建容器」，按下表设置。已有容器可以继续使用。

| 设置 | 建议 |
| --- | --- |
| 容器名称 | 自定，例如 `BrownDust2` |
| 类型 | Windows 10 64 位（Intel / x86-64，`win10_64`） |
| 高级设置 → 图形 | DXMT |
| 高级设置 → MSync | 关闭 |

本项目测试使用 CrossOver Preview 27.0.0.41073。[Whozki 在 CrossOver 26.3 上验证了游戏 2.41.12 的资源更新、登录和进入游戏](https://github.com/kotone/browndust2-crossover-patch/pull/1)。**Preview 可选**，正式版能正常玩就不用切换。其他版本尚未验证。

## 安装游戏

1. 在左侧选中目标容器，点「安装应用程序到容器」→「安装未列出的应用程序」。选择已有的安装文件（例如 `BD2StarterSetup.exe`），确认容器后按向导安装，建议保留默认路径。
2. 从容器里的游戏图标启动。若只有卸载图标，或启动器提示「暂无运行信息」，点「运行命令」，粘贴下面整行后运行。点击「将指令保存到面板」可创建快捷入口。

   ```text
   "C:\ProgramData\Neowiz\BrownDust2Starter\BrownDust2Starter.exe" "browndust2:games/10000002?usn=0"
   ```

3. 等启动器完成游戏安装或更新，先尝试启动。游戏版本号可在标题或登录界面左上角查看。

## 安装补丁

1. 保存容器中其他应用的工作，选中游戏容器，点击「退出所有应用程序」。等游戏和启动器退出。
2. 把 ZIP 解压到任意新文件夹，保持文件放在一起，双击 **安装补丁.command**。终端会列出容器。只有一个时按回车，有多个时输入编号。
3. 核对目标路径和「待安装」列表，输入 **Y** 并按回车。脚本会先备份原文件，再安装和校验。完成后从原快捷入口启动游戏。

找不到容器时，按提示手动选择。在 CrossOver 点「打开 C: 盘」，依次打开 `Neowiz → Browndust2 → BrownDust2_10000002`，把 **BrownDust II_Data** 文件夹拖入终端后按回车。

## 游戏更新后怎么办

| 情况 | 怎么做 |
| --- | --- |
| 游戏正常 | 保持现状，无需重装 |
| 旧问题复发 | 再次运行 **安装补丁.command**。脚本会跳过已安装的补丁 |
| 提示「跳过（不兼容）」 | 可继续处理其他匹配的文件。被跳过的功能可能仍有问题，请检查是否有[新版补丁](https://github.com/kotone/browndust2-crossover-patch/releases/latest) |
| 提示「跳过（缺少文件）」 | 确认目录正确，等游戏更新完整后再试 |
| 已是最新版仍有问题 | 保留提示和游戏版本号，向[项目反馈](https://github.com/kotone/browndust2-crossover-patch/issues)。请遮盖账号、令牌等个人信息 |

不要用旧版本的 DLL 覆盖新游戏文件。脚本按文件状态判断适用性，无法保证未来每个版本都兼容。

## 回退补丁

退出对应容器内的应用，双击 **回退补丁.command**，选择同一容器。核对「待回退」列表后输入 **Y**。脚本只恢复能确认已打补丁且备份通过校验的文件，保留备份供后续使用。

如果提示备份缺失或校验失败，脚本会停止。请保留游戏目录中的隐藏备份文件夹。

## 修复内容与更新记录

- 启动和退出时的音频、数据库缓存写入及临时目录清理异常。
- Google 登录窗口白屏、停留后崩溃、Tab 连跳或输入重复。

查看[更新记录](CHANGELOG.md)和[技术说明](TECHNICAL.md)。
