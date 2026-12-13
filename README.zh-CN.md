<p align="center">
  <a href="README.md">English</a> &nbsp;·&nbsp; <a href="README.ru.md">Русский</a> &nbsp;·&nbsp; <strong>简体中文</strong>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/hero-zh.png">
    <img src="docs/media/hero-zh.gif" width="100%" alt="Mac 版 WindowLayout 示意图。重新连接显示器后，已打开的窗口回到保存的位置。">
  </picture>
</p>

<p align="center"><strong>为每组显示器保存窗口布局。从菜单栏一键还原，也可以在重新连接时自动还原。</strong></p>

<p align="center">
  <a href="https://github.com/sylpht/WindowLayout/releases/download/v1.1.2/WindowLayout.dmg"><img src="docs/media/download-zh.svg" alt="下载 Mac 版 WindowLayout 1.1.2（稳定版 DMG）" width="202"></a>
  &nbsp;
  <a href="https://github.com/sylpht/WindowLayout/releases"><img src="docs/media/test-zh.svg" alt="在 GitHub 上查看 WindowLayout 测试版本" width="108"></a>
</p>

<p align="center">macOS 13+ &nbsp;·&nbsp; Apple 芯片与 Intel &nbsp;·&nbsp; 免费开源 &nbsp;·&nbsp; <a href="LICENSE">MIT</a></p>

## 用两个窗口试一试

1. **安装 WindowLayout。** 打开 [1.1.2 版 DMG](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.2)，将应用拖到“应用程序”文件夹，然后从该文件夹启动。
2. **授权。** 前往 **系统设置 → 隐私与安全性 → 辅助功能**，开启 WindowLayout，允许它读取窗口位置并移动窗口。
3. **保存并还原。** 将浏览器和“备忘录”窗口并排放好。在菜单栏中选取 **保存新布局…**，将布局命名为 **工作**。移动这两个窗口，然后在菜单中点按 **工作**，让窗口回到原位。

稳定版 1.1.2 和 RC4 至 RC6 测试版本均未经 Apple 公证。如果 macOS 阻止打开应用，请先阅读 [Apple 的说明](https://support.apple.com/en-us/102445)。请只向你信任的应用授予此权限。

<details>
<summary>使用 Homebrew 安装稳定版</summary>

```bash
brew install --cask sylpht/tap/windowlayout
```

以后可以运行 `brew upgrade --cask windowlayout` 更新。更新后，macOS 可能会要求你重新授予辅助功能权限。

</details>

<details>
<summary>为什么更新后 macOS 再次要求授权？</summary>

请确认你打开的是“应用程序”中的副本。签名发生变化后，即使开关已开启，当前运行的副本也可能没有权限。从 RC4 开始，可在“帮助”→“诊断…”中查看权限状态。如果列表中没有该应用，请在 RC5 或 RC6 中选择“列表中没有？”→“请求权限”，然后在 macOS 中确认授权。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/access-zh-dark.png">
  <img src="docs/media/access-zh-light.png" width="492" alt="构建版本 18 的示例。指引显示当前运行的副本的路径。">
</picture>

[更新和辅助功能授权指南（英文）](docs/guide.md#access-after-an-update)

</details>

## 同一组显示器，多种布局

你可以为同一组显示器分别保存 **工作** 和 **通话** 两套布局，点按名称即可切换。在 1.1.2 中开启 **重新连接时自动还原**，下次接入同一组显示器时，WindowLayout 会尝试还原已保存的布局。

- **台前调度** 开启时，自动还原会暂停。你仍可在菜单栏中手动还原。
- **桌面空间（Spaces）** — 布局不会记录窗口属于哪个桌面空间。WindowLayout 只移动已打开的窗口，跳过最小化和全屏窗口，也不会启动已退出的应用。
- **隐私** — 布局保存在本机，你可以自行开启 iCloud 同步。如果不想保存窗口标题，请在保存布局前开启 **不保存窗口标题**。

## 该选哪个版本？

| 版本 | 功能与建议 |
| --- | --- |
| [1.1.2 · 稳定版](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.2) | 日常使用推荐此版本。支持为布局命名、使用键盘快捷键以及重新连接显示器时自动还原。 |
| [1.1.3 RC4 · 构建版本 14](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.4) | 可测试按需还原所选窗口、查看诊断信息，以及在唤醒或重启后重试还原。请先备份布局。 |
| [1.1.3 RC5 · 构建版本 23](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.5) | 请先备份布局，再检查还原后窗口的位置和大小是否正确。 |
| [1.1.3 RC6 · 构建版本 25](https://github.com/sylpht/WindowLayout/releases) | 此版本发布后，请按 **⌘⇧⌥S** 检查台前调度的提示是否立即显示。选择“取消”可保留原有布局。 |

### 让“邮件”窗口留在原位

从 RC4 开始，你可以只还原选中的窗口。下例中，四个窗口将移回保存的位置，“邮件”窗口保持不动。下方的菜单示意图和预览窗口展示了 **构建版本 18 的界面**，使用的是示例数据。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/menu-zh-dark.png">
    <img src="docs/media/menu-zh-light.png" width="34%" alt="构建版本 18 的菜单示意图，突出显示了“预览并选择窗口…”">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/preview-zh-dark.png">
    <img src="docs/media/preview-zh-light.png" width="63%" alt="构建版本 18 的预览窗口。两台显示器上共有五个窗口，其中四个已选中，“邮件”未勾选。">
  </picture>
</p>

[查看菜单](docs/media/menu-zh-light.png) · [放大预览图](docs/media/preview-zh-light.png)

<details>
<summary>WindowLayout、Rectangle 和 Stay 怎么选？</summary>

| 应用 | 适用场景 |
| --- | --- |
| **WindowLayout** | 想用一款免费开源的 Mac 工具，为每组显示器保存多套可命名的窗口布局。 |
| [Rectangle](https://rectangleapp.com/) | 通过快捷键或拖放将当前窗口贴靠到屏幕的指定区域。[Rectangle Pro](https://rectangleapp.com/pro) 还支持应用布局。 |
| [Stay](https://cordlessdog.com/stay/) | 为不同的显示器组合保存窗口位置，并在接入或断开显示器时自动还原。 |

</details>

## 帮忙测试两台外接显示器

页首的动画是操作示意。我们还需要验证[问题 #2](https://github.com/sylpht/WindowLayout/issues/2) 中的使用场景，即一台 MacBook 连接两台外接显示器。测试 RC5 或 RC6 时，请先在当前桌面空间内移动窗口并调整大小，再手动还原布局。然后分别测试睡眠唤醒、重启应用以及重新连接显示器。请按照[测试步骤](docs/restore-diagnostics.md)操作，分享构建版本号、macOS 版本和测试结果。分享日志前，请删除个人信息。

[报告问题](https://github.com/sylpht/WindowLayout/issues/new/choose) · [从源码构建](docs/guide.md#development) · [参与贡献](CONTRIBUTING.md) · [安全政策](SECURITY.md) · [持续集成](https://github.com/sylpht/WindowLayout/actions/workflows/ci.yml)
