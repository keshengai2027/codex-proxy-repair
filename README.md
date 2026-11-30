# Codex 一键修复重连

这是一个非官方 Windows 批处理脚本，适用于 Windows 已配置可用的系统代理、Codex 桌面应用仍反复重连的情况。

## 使用方法

1. 确认代理已运行。如果使用 Clash Verge或v2ray，在应用里开启「系统代理」。
2. 打开 [Codex一键修复重连.bat](./Codex一键修复重连.bat)，点 **Download raw file** 下载。在平时使用 Codex 的 Windows 账户下双击运行。
3. 脚本会尝试关闭并重新打开桌面应用。若应用留在托盘，选择「退出」让它完全关闭。如果应用仍未重开，从开始菜单打开。随后发送一条消息确认连接。

如果想等手头的工作结束后再重启，可以在命令提示符（CMD）里运行以下命令，然后在方便时手动退出并重新打开 Codex。

```cmd
"Codex一键修复重连.bat" --no-restart
```

## 脚本如何应用设置

- 脚本优先通过 Codex 命令启用 `respect_system_proxy`。命令无法运行或启用失败时，脚本直接更新当前用户的 `config.toml`，使 `features.respect_system_proxy` 为 `true`。设置了 `CODEX_HOME` 时使用其中的配置文件，否则使用 `%USERPROFILE%\.codex\config.toml`。
- 直接修改已有配置时，脚本会把原文件备份到同一目录的 `config.toml.proxy-repair-<标识>.bak`，并显示备份路径。若需要撤销这次文件修改，可在退出 Codex 后用该备份替换 `config.toml`，再打开 Codex。备份可能含本机配置，请留在自己的电脑上。
- Codex 命令可用时，脚本会尝试检查 WebSocket 连通性。无法自动验证时，可以在重启后发送一条消息确认连接。

## 兼容性

- 脚本使用 Windows PowerShell。自动退出并重新打开桌面应用依赖可识别的 `OpenAI.Codex` 应用包和开始菜单入口。其他安装方式，或应用未能自动退出时，可以手动重启。
- 如果配置采用脚本无法安全识别的 TOML 写法，例如 `features` 内联表，脚本会提示写入失败。

## 许可证

[MIT](./LICENSE)
