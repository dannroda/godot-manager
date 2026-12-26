# Changelog

All notable changes to godot-manager. The release workflow (Actions → Release → Run workflow) publishes the **Unreleased** section as the release notes and turns it into the new version's section, so write entries here, in English, as changes land. Versions before 2.4.0 are on the [releases page](https://github.com/dannroda/godot-manager/releases).

## [Unreleased]

### Changed

- **Plugins that are up to date stand out less:** in the plugin list, "Latest: …" is now gray when there is nothing else to report. Blue is left for new versions and other notices.

## [2.9.5] - 2026-12-26

### Added

- **Plugin list shows the latest version and the GitHub repo's releases:** after **Check for updates**, each plugin shows its latest version even when it is up to date. For an Asset Store plugin whose store page links a GitHub repo, the list also shows when the repo has a newer release than the Store (LimboAI 1.9.0 on GitHub while the Store has 1.8.1), and what Godot it needs. **Use GitHub…** switches the plugin to the repo and installs that release over it; on the CLI, `plugins add github:owner/repo --name <plugin>` changes the source of a plugin already in `plugins.json`, and `plugins outdated` lists the repo's release.

### Changed

- **Plugin search no longer hides plugins the Asset Store hasn't verified for your Godot:** they are listed with an **Unverified** tag (`[sin verificar para Godot X]` on the CLI, `unverified` in `--json`). Adding one installs the release closest to the project's Godot, with a warning on the CLI, instead of failing.

### Fixed

- **GitHub releases with several zips:** installing from a release that also ships a demo project, editor builds or export templates (LimboAI) picked the first zip, the demo. It now picks the plugin's zip, and a `gdextension-4.8` in its name sets the Godot version it needs.

## [2.9.4] - 2026-12-15

### Fixed

- **ForgeAgent and AnvilMcp 0.6 updates:** projects with both plugins on 0.6.x, which share `addons/forge_anvil_common`, said they were up to date when ForgeAgent and AnvilMcp had different latest versions (0.7.1 and 0.7.0). Now the update moves both together, each to its own latest version.

## [2.9.3] - 2026-12-14

### Added

- **Wayland or X11 per project (Linux):** the project panel has a **Display server** choice (Automatic, Wayland, X11). **Open** and **Run** pass it to Godot as `--display-driver`; Automatic leaves Godot's own choice. Wayland needs Godot 4.3 or newer. The plugin list in the panel can now be folded.
- **Upgrade project files:** a button in the project panel runs Godot's **Upgrade Project Files** tool (`--run-upgrade-tool`) with the version the project opens with, after asking: Godot saves every scene and resource again in its format, then opens the editor. It needs Godot 4.8 or newer; on 4.5 to 4.7 the tool is only in the editor's **Project > Tools** menu.

### Fixed

- **ForgeAgent and AnvilMcp in their own repos:** the suggested plugins now install ForgeAgent from `dannroda/forge-agent` and AnvilMcp from `dannroda/anvil-mcp`. Projects that installed AnvilMcp from the agent's repo (`github:dannroda/godot-agent#anvil-mcp`) follow it to `dannroda/anvil-mcp` without reinstalling, and the two plugins no longer have to update together, so ForgeAgent keeps getting updates. `github:dannroda/forge-agent` also installs the older releases, whose zip is `godot-agent-harness-*`.
- **ForgeAgent and AnvilMcp 0.7:** the plugin list no longer flags them when their shared library moves into `addons/anvil_mcp/common`. From 0.7.0 on, it checks AnvilMcp against that folder and no longer requires ForgeAgent to be on the same version.

## [2.9.2] - 2026-12-13

### Fixed

- **Plugins panel:** fixed a busy-counter leak that could leave plugin actions permanently disabled, and captured the active project path in confirmation dialogs so switching projects mid-prompt cannot target the wrong project.
- **Settings:** editing the binary path while a **Test** probe is running now re-enables the button.
- **Persistence & safety:** migrated UI settings and project lists to atomic JSON writes (with one-way migration from legacy `.cfg` files and `.bak` backup on corruption), replaced `ConfigFile` parsing of `project.godot` and zip `plugin.cfg` files with safe line-based readers, and rejected backslash path traversal in `pluginkit`.
- **Keyboard navigation & contrast:** switching to **Settings**, opening confirmation/error dialogs, and focusing empty lists now places keyboard focus cleanly; selected rows distinguish keyboard focus from inactive selection; and muted placeholder text meets WCAG AA 4.5:1 contrast.

## [2.9.1] - 2026-12-12

### Fixed

- **Plugins that share files:** after updating one of them (like AnvilMcp and ForgeAgent from godot-agent), the other no longer keeps showing "New" and an **Update** button for the version it is already on.

## [2.9.0] - 2026-12-12

### Added

- **See what a plugin update changes before it runs:** **Update** in the plugins panel now lists, per plugin, the files it adds, changes and deletes, and the ones changed by hand that stay as they are, and asks before updating. From the CLI: `plugins update --dry-run`.
- **Check that plugins load after an update:** after updating, the plugins panel opens the project without a window (`godot --import`) and lists the script errors in each plugin's folder; if one broke, it offers to undo its update. From the CLI: `plugins check [<name>...]`.
- **Clean up leftover files:** after **Link…** installs over a plugin copied in by hand, the panel lists the files in its folder that are not part of the installed version and offers to delete them. From the CLI: `plugins clean <name> [--dry-run]`.
- **Release notes and conflicts in the update preview:** the preview shows what changed in the new version (from the Store or GitHub), and the files that would only be overwritten with `--force` (changed by hand or not the plugin's), with an **Overwrite and update** button.
- **Undo a plugin update:** an update saves what it overwrites or deletes in the project's `.godot/` folder. **Undo update** on the plugin (or `plugins rollback <name>`) goes back to the previous version: it deletes what the update added, restores the rest and the lock entry, and rolls back any plugin that was updated together with it. Only the last update of each plugin can be undone. Before undoing, it warns about files you changed by hand since the update (`plugins rollback <name> --dry-run`).
- **Plugins from a local .zip:** `plugins add <path/to/plugin.zip>` (or **From a .zip…** in Add plugin) installs a plugin you downloaded. It is recorded in `plugins.json` as `file:<absolute path>` with the version from its `plugin.cfg`, so status and remove work as usual; `outdated` and `update` skip it, and `plugins install` only needs the zip when the files are missing.

### Fixed

- **A plugin install that fails halfway no longer leaves it half-written:** whatever it had already overwritten is put back. Confirming an update also no longer downloads the zip a second time.
- **Plugin updates keep local configuration:** a plugin file you changed by hand (such as a settings file) no longer blocks `plugins update` when the new version doesn't change it; it is kept as it is instead of being overwritten with `--force`. `plugins install` no longer reinstalls a plugin just because one of its files was edited. A `.uid` or `.import` file the editor generated is replaced when the new version ships its own, instead of being reported as a conflict.
- **Add plugin opened huge:** on HiDPI screens the status line made the dialog taller than the screen.

## [2.8.0] - 2026-12-09

### Added

- **Plugins from a release with several zips:** `github:owner/repo#prefix` installs the release zip whose name starts with `prefix-`, and the plugin takes that name. With no prefix, godot-manager picks the zip named after the repo instead of the first one, and never installs an `update-from-*` zip. The suggested plugins now list ForgeAgent and AnvilMcp (godot-agent 0.5) separately.

### Fixed

- **Plugins that share files:** when two plugins install the same files (ForgeAgent and AnvilMcp both bring `addons/forge_anvil_common`), `plugins update` updates them together to the same version, or neither, and uninstalling one keeps the files the other still uses. Plugins from the same GitHub repo always come from the same tag: adding ForgeAgent next to AnvilMcp 0.5.0 installs 0.5.0, not the older stable 0.4.2, and installing a different tag is refused. The plugin list flags ForgeAgent or AnvilMcp when their version doesn't match `addons/forge_anvil_common`.
- **`plugins update` keeps `project.godot` in step:** a plugin that a new version brings is enabled, and one it no longer ships is removed from the enabled list (updating godot-agent 0.4 to 0.5 swaps `godot_agent` for `forge_agent`). Plugins you had turned off stay off.

## [2.7.0] - 2026-12-04

### Added

- **Remove individual export templates:** `templates <ver> --remove=<platform|variant>,...` deletes just those templates and their debug symbols (and the whole folder once none are left). The "Export templates…" dialog now works like the editor's template manager: on top, only the templates still missing (to install); below, the installed ones grouped by platform with checkboxes and "Delete selected".

- **Update plugins installed by hand:** plugins copied into `addons/` outside godot-manager get a "Link…" button that searches the Asset Store for them by name (or takes a `github:`/`store:` source). Linking installs the newest compatible version over the plugin and records it in `plugins.json`/`plugins.lock`, so it shows up in "Check for updates" and "Update" from then on. In the CLI: `plugins add <source> --force --no-enable`.

### Changed

- **GUI usability pass:**
  - Project rows give the name the full width: the version a project opens with moves to the second line next to the path (shortened with `~`), and ▶/Open only show on the selected or hovered row.
  - Deleting a version lists the projects in your list that use it.
  - Leaving Settings with unsaved changes asks whether to save, discard, or keep editing; the language hint (needs a restart) sits under the selector.
  - New "Status" sort in Projects puts projects whose version isn't installed first.
  - Download preselects the newest version, so the panel isn't empty.
  - Version rows show "Templates (5)" with the platforms in the tooltip.
  - Plugin actions sit in one row under the plugin's info, so the folder isn't cut off; "Pin" becomes "Pin version"/"Unpin".
  - "Open editor" in Versions is now "Open Project Manager", which is what it does; destructive buttons and the confirm buttons of dialogs that delete files use a danger style.
  - Consistent wording: removing a version or its templates says "Uninstall" everywhere (Versions, Download, Free up space, templates), "Refresh" replaces "Reload" in plugins, "Choose…" replaces "Browse…", and buttons that open a dialog end in "…" ("New project…", "Add custom build…"). "Debug symbols" in Versions is now "Add debug symbols", since it installs right away.
  - Export templates to install use the same tree as the installed ones (platform with its variants inside) in the install dialog, the templates dialog, and Download.
  - The command preview in install/change-version dialogs is folded behind "Show command" and omits `--json`.
  - Status colors come from the theme, and "not installed" also shows ⚠ (not just red).
  - Spanish texts consistently say "versión por defecto".

### Fixed

- **Spanish UI showed "Cancel" in the dialog to delete templates**, which also didn't focus Cancel like the other delete confirmations; removing a plugin that isn't installed asked to "Uninstall" it instead of "Remove".
- **Plugin toggle looked like a checkbox when off:** the previous fix for empty checkboxes also replaced the switch's "off" icon.
- **Projects without an icon showed Godot Manager's logo:** they now show Godot's icon.
- **Sidebar title cut off:** the godot-manager version moved below, next to the default version.
- **Unchecked boxes were invisible:** the theme now draws empty check boxes and radio buttons (and those of trees and menus), which were nearly invisible on the dark palette.

## [2.6.2] - 2026-12-04

### Added

- **No update checks for package-manager installs:** `self-update --check` no longer queries GitHub when godot-manager was installed by a package manager (`/usr/bin`, Homebrew, Scoop, Nix); the GUI says why instead of showing a banner.
- **Export template variants:** `templates`/`install --platforms` now also take a single variant, like the editor's template manager: `linux.x86_64|x86_32|arm64|arm32`, `windows.x86_64|x86_32|arm64`, `web.threads|nothreads|dlink|dlink_nothreads` (plain platform names still install the whole platform). `list --json` adds `template_kinds`, and the GUI offers each variant as its own checkbox.

## [2.6.1] - 2026-12-03

### Added

- **Resizable sidebars:** the navigation sidebar and the right-hand inspector panels in Projects, Versions, and Download can now be resized by dragging their dividers, and their widths are remembered across sessions.

### Fixed

- **Consistent UI theming:** set `app_theme.tres` as the project-wide custom theme (`gui/theme/custom`) and styled base Godot controls (`Button`, `LineEdit`, `CheckBox`, `PopupMenu`, `ItemList`, `RichTextLabel`, `AcceptDialog`/`ConfirmationDialog`, `TooltipPanel`, scrollbars, and splitters) so dialogs, dropdowns, context menus, and tooltips all match the dark palette.

## [2.6.0] - 2026-12-02

### Added

- **The GUI shows godot-manager's version** next to its name in the sidebar and in Settings → Updates. Before, you only saw it after clicking **Check now**.
- **Stricter checksum verification:** official downloads now fail if no checksum is published, unless `--no-verify` is explicitly passed on the CLI.

### Fixed

- **Security & data integrity:** blocked path traversal in `plugins remove`, symlink zip-slip in archive extraction, and invalid version names in `templates`; prevented `cleanStaleTemps` from removing active temp folders of the same process; switched `plugins.json`, `plugins.lock`, presets, `default`, and `.godot-version` to atomic writes; prevented `pluginkit` from wiping corrupt manifests or lockfiles.
- **Cancelling plugin jobs** now terminates the child headless Godot process cleanly and stages writes atomically.
- **Plugin & version ordering:** fixed SemVer pre-release ordering (`beta.10 > beta.9`), sorted Asset Store releases by version, supported 4-part Godot tags in the GUI, and handled custom builds in `projectGodot`/`new --preset`.
- **GUI stability & i18n:** eliminated cross-project async races in `ProjectPlugins`, implicit state machines in `ProjectsScreen`/`RemoteScreen`, unserialized async probes in dialogs/settings, orphan processes/leaked signals on exit, double `selected` emissions, and untranslated Spanish strings in English mode.
- **CLI consistency:** unified command metadata (`self-update --check --json`, `symbols --yes`, `presets save --dir`) and flag parsing across commands.

## [2.5.2] - 2026-12-01

### Added

- **A projects folder.** Set it in Settings, and the GUI adds the new projects in it (and its subfolders) every time it opens. **Rescan** in Projects, or F5, looks again by hand. Projects that are no longer there stay in the list, as with **Scan…**.
- **Choose the GUI's language** in Settings: Spanish, English, or the system's (the default, as before). It changes the next time you open the GUI.

## [2.5.1] - 2026-11-27

### Changed

- **Settings is a section of the sidebar**, like Projects, Versions and Download, instead of a separate window, and matches the new look. Each time you open it, it shows what's saved; changes you don't **Save** are discarded.
- **Shorter plugin rows in Projects.** A plugin's description is in the row's tooltip, with its full name, instead of taking several lines of the panel.

## [2.5.0] - 2026-11-27

### Changed

- **A redesigned GUI.**
  - A sidebar replaces the tabs: Projects, Versions and Download, with the app's logo, how many projects you have, a badge with how many installed versions have a newer release of their series, and the default version. Settings is at the bottom.
  - Progress of installs and other long operations is a card in the sidebar, with Cancel, instead of a bar at the bottom of the window.
  - Each screen has a header with its actions (New project, Add build, Free up space…) and a panel on the right for what's selected, instead of a column of buttons.
  - **Projects:** each row has its own **Open** and **Run** buttons, and the panel shows the project's folder, the version it opens with and its plugins. Activating, updating, pinning and uninstalling plugins, adding plugins and presets are all there; the separate Details window is gone.
  - **Versions:** grouped by series (4.8, 4.7…), with custom builds at the end. **Update** says which version it installs.
  - **Download:** the install options (standard or Mono, debug symbols, export templates per platform) are in the panel, so **Install** installs right away. Double-click or Enter on a release moves to the **Install** button instead of starting a download.
  - New look: a darker theme with the logo's blue as the accent, and the [Inter](https://github.com/rsms/inter) and [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) fonts (SIL Open Font License; their licenses ship with the GUI).
- **Versions loads when the GUI starts**, not when you first open it, so the sidebar shows the default version and available updates right away. This makes one more request to GitHub per start (`godot-manager outdated`).
- **Missing version dialog suggests a newer installed build of the same minor.** When a project is pinned to an uninstalled version (e.g. `4.8-beta3`) and a newer build of the same minor is already installed (e.g. `4.8-beta5`), the dialog offers **Use 4.8-beta5** as the primary action while keeping **Install 4.8-beta3** as a secondary button. Matches standard/Mono and never suggests an older version.

## [2.4.6] - 2026-11-24

### Fixed

- **Download tab: uninstall installed versions and update buttons.** Selecting an installed release now shows **Uninstall…** (also in the right-click menu and via Delete, with an edition picker when both standard and Mono are installed). **Install…** stays enabled with the missing edition preselected when only one edition is installed, disables once all editions of the release are installed, and refreshes automatically after installing or uninstalling.

## [2.4.5] - 2026-11-23

### Changed

- **A new Add plugin window.**
  - It opens with suggestions: our plugins (Godot Agent and Scope Compass) next to the top-rated Asset Store items that work with the project's Godot. Before, it was empty until you searched, and ours were a row of buttons above it.
  - Each result is a card with its image, name, author, license, review score, description and Store tags. A **View in the Store** (or **View on GitHub**) button opens its page.
  - Cards are labeled **Plugin** or **Assets** (art, sound and other files) so you can tell them apart. The Asset Store doesn't say which is which, so the label is a guess from the item's tags and description.
- **`godot-manager plugins search`** with no text lists the top-rated Asset Store items, and each result now includes its tags, image and that plugin/assets guess.

### Fixed

- **Right-click menus open where you click.** Since 2.4.1 they opened at the top-left corner of the screen.
- **Updating from the GUI works again.** In 2.4.4 the update banner didn't load, so the GUI never offered new versions and Settings → **Check now** didn't work either. **If you're on 2.4.4**, update once from a terminal with `godot-manager self-update` (in the folder where you extracted it), or download the archive again; from 2.4.5 on, the GUI does it.
- **Asset Store items that aren't editor plugins** (music, sprites and other packs) show up in the project's details as **Assets** once installed, and can be updated, pinned and uninstalled. Before, they showed as "not installed" forever. They're still installed with the same paths as in their zip, as Godot does, so their `res://` references keep working.

## [2.4.4] - 2026-11-23

### Fixed

- **Restart after updating, on Linux.** After the GUI updated itself, **Restart** closed it without opening the new version, so you had to open it yourself. It now opens the new version. If it still can't, the GUI stays open and says so.

## [2.4.3] - 2026-11-23

### Changed

- **New projects match Godot's Project Manager.**
  - The GUI's **New…** names the project folder the way Godot does: in kebab-case by default (`My Game` → `my-game`), or with the directory naming convention set in Godot's editor settings. Before, the folder kept the project name as typed.
  - `godot-manager new` now adds the Godot icon (`icon.svg`, set as the project icon) and `.editorconfig`, like a project created from Godot.

## [2.4.2] - 2026-11-20

### Fixed

- **Checking for updates.** Settings has a **Check now** button that says whether you have the latest version, shows the new one, or says why it couldn't check. Before, there was no way to check by hand, and nothing showed when you were up to date. A check that fails on startup, for example with no network, now runs again the next time you open the GUI instead of waiting a day.

## [2.4.1] - 2026-11-20

### Added

- **`godot-manager dirs`** prints the folders godot-manager uses: `GODOT_DIR`, the one it uses when `GODOT_DIR` is not set, and where versions and export templates go.

### Changed

- **GUI dialogs open in their own windows** instead of inside the main window, and choosing a file or folder uses the system's file picker.
- **A roomier GUI.** The top bar, the screens, the action buttons and the list rows have more padding, and the window opens at 1152×720.
- **Settings are grouped in sections.** The versions folder shows the actual default folder instead of an empty field, and **Restore** goes back to it after you pick another one.

## [2.4.0] - 2026-11-19

### Plugins

- `godot-manager plugins add` installs plugins from the [Godot Asset Store](https://store.godotengine.org) (`store:publisher/slug`) or from a GitHub repo's releases (`github:owner/repo`), picking the newest version that works with the project's Godot.
- Each project tracks its plugins in `plugins.json` (what it asks for) and `plugins.lock` (exact versions, zip sha256 and a hash of every file). You can commit both, and `plugins install` rebuilds `addons/` from them.
- New subcommands:
  - `plugins search`: search the Asset Store.
  - `plugins outdated`: shows new versions that work with the project's Godot, and which ones need a newer Godot.
  - `plugins update`: never overwrites files you changed by hand unless you pass `--force`.
  - `plugins pin` / `plugins unpin`: freeze a plugin on a version, or let it follow the newest one again.
- **Presets**: `presets save|add|show|drop|remove` keep the plugins you always use, and `plugins apply <preset>` adds them to a project.
- **`godot-manager new`** creates an empty Godot 4 project with a pinned version, a renderer and a plugin preset.
- The work is done by [`pluginkit/`](https://github.com/dannroda/godot-manager/tree/main/pluginkit), a GDScript library that editor addons can use too. The CLI runs it with an installed Godot 4.2+.

### GUI

- **Projects → New…** creates a project with a Godot version and a plugin preset.
- A project's details let you:
  - add plugins from the Asset Store or GitHub (godot-agent and scope-compass are one click away);
  - check for and apply updates;
  - pin or unpin a version;
  - install missing plugins;
  - apply or save presets.
- The Versions tab marks versions that have a newer release in their series and upgrades them. **Free up space** deletes the versions no project uses.
- Settings can put godot-manager on the `PATH`.

### CLI

- **macOS support**: installs the `.app` (universal or per architecture) and the dSYM debug symbols. There are release archives for `darwin-amd64` and `darwin-arm64`.
- **`outdated` / `upgrade`**: find newer releases in a version's series and install them with the same extras.
- **`prune`**: deletes the versions that neither the default nor any of your projects use.
- **`path add|remove`**: puts `godot-manager` and `godot` on the `PATH`.
- **`completion bash|zsh|fish|powershell`**: shell completion.
- `self-update` detects Scoop, Homebrew and system packages and tells you to update through them.
- `godot-manager.exe` and `godot.exe` now have the app icon.

### Packaging

- **Scoop**: `scoop bucket add godot-manager https://github.com/dannroda/godot-manager` then `scoop install godot-manager`.
- **Arch Linux**: `packaging/arch/PKGBUILD` builds a `godot-manager-bin` package from the release binaries, for use with `makepkg -si`.
