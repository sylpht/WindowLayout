<p align="center">
  <strong>English</strong> &nbsp;·&nbsp; <a href="README.ru.md">Русский</a> &nbsp;·&nbsp; <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/hero-en.png">
    <img src="docs/media/hero-en.gif" width="100%" alt="WindowLayout for Mac. Illustration of open windows returning to a saved layout after a monitor reconnects.">
  </picture>
</p>

<p align="center"><strong>Save your window layout. Restore it from the menu bar or when your display reconnects.</strong></p>

<p align="center">
  <a href="https://github.com/sylpht/WindowLayout/releases/download/v1.1.2/WindowLayout.dmg"><img src="docs/media/download-en.svg" alt="Download WindowLayout 1.1.2 for Mac (stable DMG)" width="202"></a>
  &nbsp;
  <a href="https://github.com/sylpht/WindowLayout/releases"><img src="docs/media/test-en.svg" alt="Browse WindowLayout test builds on GitHub" width="108"></a>
</p>

<p align="center">macOS 13+ &nbsp;·&nbsp; Apple silicon &amp; Intel &nbsp;·&nbsp; Free &amp; open source &nbsp;·&nbsp; <a href="LICENSE">MIT</a></p>

## Try it with two windows

1. **Install WindowLayout.** Open the [1.1.2 disk image](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.2), drag the app to Applications and launch it from there.
2. **Allow access.** In **System Settings → Privacy & Security → Accessibility**, enable WindowLayout so it can read window positions and move windows.
3. **Save and restore.** Place a browser and a note side by side. Click **Save New Layout…** in the menu bar and name it **Work**. Move the windows, then click **Work** to bring them back.

Apple has not notarized 1.1.2 or the RC4–RC6 test builds. Review [Apple’s guidance](https://support.apple.com/en-us/102445) if macOS blocks them. Only grant access to apps you trust.

<details>
<summary>Install the stable version with Homebrew</summary>

```bash
brew install --cask sylpht/tap/windowlayout
```

To update later, run `brew upgrade --cask windowlayout`. macOS may ask you to grant Accessibility again after an update.

</details>

<details>
<summary>Why is macOS asking again after an update?</summary>

Check that you launched the installed copy. After a change in signing identity, the switch can appear enabled while the running app still lacks access. In RC4 and later, check **Help → Diagnostics…**. In RC5 and RC6, choose **Not listed? → Request Access** if the app is missing. Confirm access in macOS.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/access-en-dark.png">
  <img src="docs/media/access-en-light.png" width="492" alt="Build 18 example. The Not listed? guide shows how to add the running copy in System Settings.">
</picture>

[Read the guide to updates and Accessibility](docs/guide.md#access-after-an-update)

</details>

## A layout for each setup

Save **Work** and **Calls** for the same displays. Switch between them by name. In 1.1.2, enable **Auto-restore on reconnect** to have WindowLayout try the saved layout when the same monitors return.

- **Stage Manager** pauses automatic restoration. Use the menu to restore manually.
- **Spaces** are outside the saved layout. WindowLayout moves open windows, skips minimized and full-screen windows, and leaves closed apps closed.
- **Privacy** — layouts are stored locally. iCloud sync is optional. Turn on **Don’t save window titles** before saving if you want titles left out.

## Which version should I use?

| Version | What you get |
| --- | --- |
| [1.1.2 · Stable](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.2) | Named layouts, keyboard shortcuts and automatic restore on reconnect. Start here for everyday use. |
| [1.1.3 RC4 · Build 14](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.4) | Test selective restore, diagnostics and retries after wake or restart. Back up your layouts first. |
| [1.1.3 RC5 · Build 23](https://github.com/sylpht/WindowLayout/releases/tag/v1.1.3-rc.5) | Check final window positions and sizes after a restore. Back up your layouts first. |
| [1.1.3 RC6 · Build 25](https://github.com/sylpht/WindowLayout/releases) | Once available, use this build to test the Stage Manager warning with **⌘⇧⌥S**. Choose **Cancel** to keep your layouts unchanged. |

### Keep Mail where it is

In RC4 you can restore just the windows you select. Here, four windows will move and Mail will stay put. The menu illustration and preview below show the **build 18 design** with sample data.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/menu-en-dark.png">
    <img src="docs/media/menu-en-light.png" width="34%" alt="Build 18 menu illustration with Preview and Select Windows highlighted">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/preview-en-dark.png">
    <img src="docs/media/preview-en-light.png" width="63%" alt="Build 18 preview with four of five windows selected across two displays. Mail is unchecked.">
  </picture>
</p>

[View the menu](docs/media/menu-en-light.png) · [Enlarge the preview](docs/media/preview-en-light.png)

<details>
<summary>WindowLayout, Rectangle or Stay?</summary>

| App | A good fit when you want to… |
| --- | --- |
| **WindowLayout** | Save several named layouts per display setup in a free, open-source Mac utility. |
| [Rectangle](https://rectangleapp.com/) | Snap the active window to a screen region using shortcuts or drag targets. [Rectangle Pro](https://rectangleapp.com/pro) also supports app layouts. |
| [Stay](https://cordlessdog.com/stay/) | Store window positions for different display combinations and restore them automatically on connection changes. |

</details>

## Help test two external displays

The animation above illustrates the workflow. We still need results from a MacBook with two external monitors for [issue #2](https://github.com/sylpht/WindowLayout/issues/2). With RC5 or RC6, first move and resize windows on the current desktop and restore them manually. Then test sleep, restart and display reconnection separately. [Follow the test steps](docs/restore-diagnostics.md) and share the build, macOS version and results. Remove personal details from logs.

[Report a bug](https://github.com/sylpht/WindowLayout/issues/new/choose) · [Build from source](docs/guide.md#development) · [Contribute](CONTRIBUTING.md) · [Security](SECURITY.md) · [CI](https://github.com/sylpht/WindowLayout/actions/workflows/ci.yml)
