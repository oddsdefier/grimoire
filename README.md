<img src="packaging/Grimoire.png" width="128" alt="Grimoire icon">

# Grimoire

Your agent skills, one keystroke away.

Made by Jeffry James Paner. Open source under the [MIT License](LICENSE).

Grimoire is a macOS menu bar app. It shows agent skills as **Spells**. Use **Local** to edit spells on this Mac. A **tailnet source** gives you read-only access to a skill folder on another machine.

## Install

Grimoire requires macOS 14 or newer. To build it, you need Swift 6 (Xcode 16 or newer).

```sh
bash scripts/package-mac.sh
```

The script writes `dist/Grimoire-<version>.dmg`. Open the disk image and drag Grimoire to Applications.

The build is ad hoc signed and not notarized. On another Mac, macOS blocks the first launch. To allow it, open **System Settings → Privacy & Security** and click **Open Anyway**. To sign with your own identity, set `GRIMOIRE_SIGN_IDENTITY`.

To build only the app, run `bash scripts/build-mac.sh`.

## Use the Mac app

Click the book in the menu bar or press **⌥⌘G**. Grimoire opens with search in focus.

1. Type part of a spell name or description. Use words in any order. Names that start with your text come first, then other name matches. Press **⌘K** to return to search and replace the query.
2. The first match is ready to copy. Press **↓** to go to the next one. Use **↑** and **↓** to move through the list. **Home** and **End** go to the first and last spell. Press **↑** on the first spell to return to search, or type to add to the search.
3. Press **→** to read the spell. Scroll with **↑**, **↓**, **Space**, **Page Up**, **Page Down**, **Home**, or **End**. Press **←** to return to the list. You can also click either pane to move keyboard focus.
4. Press **Return** to copy the full `SKILL.md` and close the panel. The menu bar icon shows a check, and the app you came from gets the keyboard back. Press **⌘C** to copy and keep the panel open. A copy includes metadata and Markdown formatting. You can also click the copy icon. If text is selected, **⌘C** copies only that text.

Press **Escape** to close the panel. **⌘W** and **⌥⌘G** also close it. After a copy, the next opening clears the search.

To keep a favorite at the top, right-click it in the list and choose **Pin**. Choose **Unpin** to put it back. Each library keeps its own pins. In a search, pinned spells lead each group of matches.

Click the book in the header or press **⇧⌘R** to enter reading mode. The preview grows taller and keeps its width. Use the same button or shortcut to return to the compact view.

The line under the spell title shows the author, if `SKILL.md` names one. Local spells also show **Draft** or **Ready**. **Manual only** means the agent never starts the spell by itself, so you must call it by name. The description appears above the spell text, cut to two lines. Click it to read the rest. Click a web link in the spell to open it in your browser.

To name an author, add `author: Name` to the metadata, or put it under `metadata:`.

If a spell has metadata, click the info button in its header or press **⌘I**. Press **Escape** to close the popover and return to your reading position.

To change **⌥⌘G**, click it in Settings and press the new keys. Press **Delete** to turn it off, or **Escape** to cancel. Settings warns you if the shortcut replaces a key in other apps.

In Settings, you can also configure sources, hide the Dock icon, or enable launch at login. To open Settings, press **⌘,** or choose **Settings…** in the library menu. For launch at login, keep the app in Applications.

### Build in the cloud

The included **Build Grimoire for macOS** GitHub Actions workflow runs on a hosted macOS runner. Put the source in an Actions-enabled repository, then dispatch the workflow from its default branch. It tests Swift, builds the app, and uploads a disk image. The app is ad hoc–signed, not notarized for distribution. The Linux source helper can be built separately without macOS.

To verify a real tailnet connection in the same cloud run, configure [Tailscale workload identity federation](https://tailscale.com/kb/1276/tailscale-github-action) for the repository and workflow, and set Actions variables `TS_OAUTH_CLIENT_ID` and `TS_OIDC_AUDIENCE`. Give its `tag:grimoire-ci` identity only the access needed to reach the source’s HTTPS port. Dispatch with the source’s full `.ts.net` hostname in `tailnet_host`. The live test uses the production client to fetch a snapshot and open the update stream; it never edits the source or prints skill contents. Without `tailnet_host`, the workflow builds without joining a tailnet.

### Local spells

Choose **Local**, then click **+**. Enter a display name and write the Markdown. Save the spell as **Draft** or **Ready**. The list shows a **Draft** label on drafts. Changing the stage does not validate or publish the spell. Both stages work without Tailscale. Local records live under `~/Library/Application Support/Grimoire/LocalSkills`, outside `~/.agents/skills`.

Use the copy icon or **Export…** to take a local spell out of Grimoire. To publish a spell, place the exported `SKILL.md` under a skill directory on the authoritative machine. If the Mac’s agent folder is a Syncthing [Receive Only](https://docs.syncthing.net/users/foldertypes.html#receive-only-folder) mirror, exporting there will not send the new file upstream and Syncthing can revert the local change. By default the export panel starts in Downloads.

## Set up a tailnet source

On the source machine (Linux or macOS, Go 1.25+), run the helper as the account that can read the intended skill folder:

```sh
go build -o "$HOME/grimoire-source" ./cmd/grimoire-source
"$HOME/grimoire-source"
```

`~/.agents/skills` is the default. The helper looks for `SKILL.md` in immediate subdirectories. Use `-preset claude` or `-preset codex` on their own, or `-folder /absolute/path` to override a preset. If the configured folder itself is a symlink, configure its resolved path instead. If a skill is symlinked to a different tree, add `-allow-root /absolute/path/to/approved/tree` for each narrow target tree. Don’t approve an entire home directory or filesystem. Keep the helper running in a service supervisor for unattended use.

For a persistent VPS setup, save an optional JSON config:

```json
{
  "preset": "agents",
  "listen": "127.0.0.1:8734",
  "allow_roots": []
}
```

Set `folder` only to override the home-relative preset; it must be absolute. Run `grimoire-source -config /absolute/path/grimoire.json -check` to validate the file and check the configured library without serving it. Then drop `-check` to start. Flags override the corresponding file values; `-preset` replaces a configured `folder`, and repeated `-allow-root` flags replace the configured list of allowed roots.

For a Linux VPS with systemd, the included user unit runs under the account that owns the skills. Save your config to `~/.config/grimoire/source.json`, then install the unit after `-check` passes:

```sh
install -Dm755 "$HOME/grimoire-source" "$HOME/.local/bin/grimoire-source"
install -Dm644 packaging/grimoire-source.service "$HOME/.config/systemd/user/grimoire-source.service"
systemctl --user daemon-reload
systemctl --user enable --now grimoire-source.service
journalctl --user -u grimoire-source.service
```

If the user service needs to start at boot without a login, ask the VPS administrator to enable systemd lingering for that account.

On the same source machine, configure [Tailscale Serve](https://tailscale.com/kb/1312/serve) to proxy HTTPS from the tailnet to the helper:

```sh
tailscale serve --bg http://127.0.0.1:8734
tailscale serve status
```

Check your existing Serve configuration first; use a dedicated source hostname if its HTTPS root is already occupied. **Do not use Funnel.** Enable tailnet HTTPS if prompted, and restrict which users/devices can connect to the source’s HTTPS port using your tailnet policy. Grimoire relies on that policy and does not ask for an API key. Use a dedicated source account and expose only libraries you intend to share. The helper binds to IPv4 loopback and does not provide write endpoints.

In **Settings → Tailnet sources**, click **Add source…**. Enter the full `.ts.net` hostname from Serve output, **Test**, then **Save & use**. The test reports the source folder and spell count. Choose an active source in the library picker. Source names, selection, and the shortcut are saved to `~/Library/Application Support/Grimoire/Settings.json`. The helper scans for changes approximately every two seconds; Grimoire listens for an update and reconciles after sleep or reconnect. Source previews and last successful sync remain available offline after the first successful connection. Use **Clear offline copy** in Settings to remove it; an active, reachable source will sync again. Switching to Local pauses remote sync.

### Troubleshooting

- **Access denied:** Check that both devices are on the intended tailnet and allowed to reach the source’s HTTPS port.
- **Folder unavailable:** Check the helper logs for missing folders, permissions, invalid Markdown encoding, or symlinks outside the approved roots. A failed scan never replaces the last good library with an empty one.
- **Unreachable:** Verify the helper is running and `tailscale serve status` points to `127.0.0.1:8734`. Open the library menu and choose **Refresh**.
- A snapshot is limited to 2,000 skills, 512 KiB per skill, and 16 MiB of encoded data. Only `SKILL.md` files are previewed/exported; sibling assets and scripts are not fetched or executed.

## Tests

```sh
go test -race ./...
swift test
```

The Swift test suite also supports loopback integration against the real helper via `GRIMOIRE_TEST_ENDPOINT` and `GRIMOIRE_TEST_FOLDER`; point it at a **disposable** fixture with `sample/SKILL.md` containing `original` (no trailing newline). The integration test edits and deletes the fixture.
