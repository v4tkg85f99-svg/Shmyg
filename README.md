# Shmyg

[По-русски](README.ru.md)

A fast file manager for the Mac with the habits of Windows Explorer: an address bar you can type in, Cut and Paste for files, Enter to open, F2 to rename, folder sizes in the list, tabs, and a disk cleanup that explains every finding. Written in Swift and AppKit, with no third-party libraries. Speaks English and Russian.

![Files as a list](docs/files.png)

## Build

```bash
./build.sh
```

The app appears next to the script as `Шмыг.app`; on an English Mac Finder shows it as **Shmyg**. You need macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`). It has been tested on Apple silicon only.

The app isn't signed with an Apple certificate. A copy you build yourself opens right away; a downloaded one is stopped on first launch until you allow it in System Settings → Privacy & Security.

To show the sizes of all folders, Shmyg needs Full Disk Access. Without it everything else works, and macOS asks about each protected folder separately.

## What it does

- **Folder sizes** count by themselves, are remembered between launches, and only changed folders are read again.
- **Search** looks in the current folder and everything inside it as you type. Any keyboard layout works.
- **Jump** (⌘P) takes you to a folder by a few letters of its name.
- **Disks** are labeled for what they are: internal, external, an open .dmg, or one on the network.
- **Network disks are fast.** Shmyg talks to the router directly and sends hundreds of commands at once. Over Wi-Fi it copied 1,800 files there in 2 seconds and deleted 6,000 in a couple of seconds, where Finder's way handles a few files a second. Every copy is checked against what is really on the disk. It uses the same SMB commands as macOS and changes nothing on the router. This needs SMB 2 or later and a disk connected as Guest; otherwise Shmyg copies and deletes the ordinary, slower way. Tested on a Keenetic router only.
- **Standard macOS folders** can't be renamed, moved or deleted by accident.
- **Cleanup** finds build leftovers, caches, forgotten files and identical copies on the Mac and on any connected disk.

![Files as tiles](docs/tiles.png)

![Cleanup](docs/cleanup.png)

## Before you use Cleanup

**It deletes files.** On the Mac's own disk, what you select goes to the Trash. The exceptions are emptying the Trash and removing Docker's build layers and unused images: those go for good. A disk without a Trash, such as most network disks, also loses the files for good, and Shmyg says so before it starts, naming your own files. Look at the list before you agree, and keep backups of what matters.

How it decides:

1. **Evidence, not names.** `node_modules` counts as junk only next to a `package.json`; from `target` it takes only the parts Cargo made. Anything else in those folders is treated as yours.
2. **Only the space you will really get back.** Clones and hard links share their data, so the private size is counted, not the apparent one.
3. **Files in use.** Shmyg names the apps that hold the selected files and closes them only if you agree.
4. **Checked again before removal.** Is it the same folder, is the project file still there, are the copies identical byte for byte. The last copy of a file always stays.
5. **You can stop it.** Progress is always visible, and Stop acts at once; only Docker's own step has to finish first.

## Keys

| Keys | Action |
| --- | --- |
| Enter, Backspace, ⌥← ⌥→ | Open, up, back and forward |
| F2, Delete, ⇧Delete, ⌘Z | Rename, move to Trash, delete forever, undo |
| ⌘X ⌘C ⌘V (Ctrl works too) | Cut, copy, paste |
| F5, ⌘R | Refresh and recount sizes |
| ⌘T, ⌘W, ⇧⌘T, ⌘1…9 | New tab, close, reopen, switch |
| ⌘F, ⌘P, ⌘L | Search, Jump, type a path |
| Space | Quick Look |
| ⌥⌘1, ⌥⌘2, ⌘=, ⌘- | List, tiles, tile size |
| ⇧⌘U | Cleanup |
| ⇧⌘. | Hidden files |

## License

[MIT](LICENSE). Use it, change it, share it; keep the copyright notice. There is no warranty: Shmyg deletes files, and what you do with it is up to you.

## Development

`ShmygCore` holds everything that touches the disk, `Shmyg` is the app, `ShmygCheck` checks the core. The checks work on temporary folders:

```bash
.build/release/ShmygCheck
.build/release/Shmyg --check-keys      # also --check-address, --check-tabs, --check-cleanup, --check-sizes
.build/release/Shmyg --check-lang --lang en
```

Run the window checks one at a time: they share settings. Every text in the code is a pair, `tr("по-русски", "in English")`, and `texts.py` stops the build if the English half is missing. A new cleanup rule needs a trap for it in `ShmygCheck`. Comments in the code are in Russian.
