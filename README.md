<img src="packaging/Grimoire.png" width="128" alt="Grimoire icon">

# Grimoire

**Every agent skill, ready to paste.**

Grimoire is a macOS menu bar app. Press **⌥⌘G**, find a skill, press **Return**, and paste it to your agent.

- **Spells** are the skills in `~/.agents/skills`. Grimoire never writes there.
- **Ideas** are notes for skills you want an agent to build.

## Install

Grimoire requires macOS 14 or newer on Apple silicon.

1. Download the disk image from the [latest release](https://github.com/oddsdefier/grimoire/releases/latest).
2. Open it and drag Grimoire to Applications.
3. Open Grimoire. macOS blocks the first launch because the app is not notarized.
4. In System Settings, open **Privacy & Security** and click **Open Anyway**.

## Spells

Grimoire reads each `SKILL.md` one folder below `~/.agents/skills`. The list updates when the files change.

Type part of a name or description, with words in any order. Name matches come first.

| Key | Action |
| --- | --- |
| **⌥⌘G** | Open or close Grimoire |
| **⌘K** | Search |
| **↑** **↓** | Move through the list, or scroll the spell |
| **→** **←** | Read the spell, or return to the list |
| **Return** | Copy the full `SKILL.md` and close |
| **⌘C** | Copy the selected text, or the full `SKILL.md`, and stay open |
| **⌘I** | Show metadata |
| **⇧⌘R** | Turn reading mode on or off |
| **Escape** | Close |

With the mouse, double-click a spell to copy it and close. To keep a spell at the top, point to it and click the pin.

**Manual only** means the agent never starts the spell by itself. Call it by name.

To show an author, add `author: Name` to the metadata in `SKILL.md`.

## Ideas

Grimoire saves an idea as you type. The first line is the title.

| Key | Action |
| --- | --- |
| **⌘1** **⌘2** | Show Spells or Ideas |
| **⌘N** | Start an idea |
| **⌘Return** | Copy the idea as a prompt and close |
| **⌘Delete** | Move the idea to the Trash, from the list |
| **⌘Z** | Undo the delete while the message shows |

Paste the prompt to your agent. It tells the agent to check your existing skills first, then create the new one.

Ideas are Markdown files in `~/Library/Application Support/Grimoire/Ideas`.

## Settings

Press **⌘,** to change the shortcut, show Grimoire in the Dock, or launch it at login.

## Build

You need Swift 6 (Xcode 16 or newer).

```sh
swift test                    # Run the tests
bash scripts/build-mac.sh     # Build dist/Grimoire.app
bash scripts/package-mac.sh   # Build the app and its disk image
```

Builds are ad hoc signed. To use your own identity, set `GRIMOIRE_SIGN_IDENTITY`.

## Contribute

Turn on the Git hooks once per clone:

```sh
git config core.hooksPath .githooks
```

The hooks scan each commit for secrets if you have `gitleaks`. They run the tests before each push.

Write commit messages and pull request titles as lowercase [Conventional Commits](https://www.conventionalcommits.org/), such as `fix: keep the draft when a save fails`.

GitHub checks the title, body, and commit messages of each pull request. It runs the macOS tests and build after the merge.
To test a branch before the merge, run `gh workflow run ci.yml --ref <branch>`.

## Release

1. Set both version numbers in `packaging/Info.plist`.
2. Add a `## <version>` section to `CHANGELOG.md`.
3. Push a `v<version>` tag. GitHub Actions tests, builds, and publishes the release.

## License

[MIT](LICENSE). Made by Jeffry James Paner.
