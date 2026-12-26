<img src="packaging/Grimoire.png" width="96" alt="Grimoire icon">

# Grimoire

Grimoire puts your agent skills in the Mac menu bar. Press **⌥⌘G**, search by name or description, then press **Return** to copy the full `SKILL.md`. Paste it into your agent's chat.

## Install

You need macOS 14 or later on Apple silicon.

1. [Download the latest disk image](https://github.com/oddsdefier/grimoire/releases/latest).
2. Open the disk image and drag Grimoire to Applications.
3. Open Grimoire. If macOS blocks it, go to **System Settings → Privacy & Security** and click **Open Anyway**. Grimoire is not notarized.

## Spells and ideas

**Spells** lists the skills in `~/.agents/skills`. Grimoire watches this folder for changes and never writes to it. Pin a spell to keep it at the top.

**Ideas** holds notes for new skills. Press **⌘N** to write an idea. Press **⌘Return** to copy a prompt that asks your agent to check for similar skills before it builds one.

Grimoire saves each idea as you type in `~/Library/Application Support/Grimoire/Ideas`.

Press **⌘1** for Spells, **⌘2** for Ideas, or **⌘,** to change the global shortcut.

## Build

Use Swift 6 with Xcode 16 or later.

```sh
swift test
bash scripts/package-mac.sh
```

The script puts the app and disk image in `dist/`. Set `GRIMOIRE_SIGN_IDENTITY` to use your own signing identity.

## Contribute

Run `git config core.hooksPath .githooks` once per clone. Use lowercase [Conventional Commits](https://www.conventionalcommits.org/) for commits and pull request titles.

To release, update both versions in `packaging/Info.plist` and add notes to [CHANGELOG.md](CHANGELOG.md). Push the matching `v<version>` tag. GitHub Actions tests, packages, and publishes the app.

[MIT license](LICENSE)
