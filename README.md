# Right-Click Menu — MyT Studio

A Windows tool that controls what appears in the right-click context menu: hide what you don't want, bring back what you do, add your own entries, and convert files straight from the menu.

**Version 0.4.1 · MIT License · by MyT Studio**

## ⬇ Download

**[Download MyT-ContextMenu-v0.4.1.zip](https://github.com/MyT-Studio/context-menu-studio/releases/latest)**

Unzip it anywhere (for example `My Documents\MyT-ContextMenu`) and double-click `launch.cmd`.
No installer, no admin rights, no internet connection needed.

العربية: [README.ar.md](README.ar.md)

## Installation

There is no installer, nothing is written to `Program Files` or to the Start menu, and no administrator rights are required.

1. Download the ZIP above and unpack it wherever you like — for example `My Documents\MyT-ContextMenu`.
2. **If Windows warns you** that the files are not signed by a developer: before unpacking, right-click the ZIP → **Properties** → tick **Unblock** → **OK**, then unpack. If SmartScreen shows up when launching, click **More info** → **Run anyway**.
3. Double-click `launch.cmd` — the tool's page opens in your browser.
4. **Desktop shortcut (optional):** right-click `launch.cmd` → **Send to** → **Desktop (create shortcut)**.
5. To close the tool, click **Close** at the top of the page.

Requirements: Windows 10 or 11 only. No internet connection is needed and no helper tools are installed.

- If you move the folder after turning on "Convert to", switch it off and on again so the menu points to the new location.

## How to use it

1. Double-click `launch.cmd`.
2. The tool's page opens in your browser automatically.
3. Pick a location: Desktop, folder, file, or drive.
4. Press the button next to any entry to switch it from **Visible** to **Hidden** — or back.

## What it can do

- **Full menu immediately:** one button at the top of the entries page turns off "Show more options", so every entry — installed programs and Windows entries alike — is on the first click. Explorer restarts automatically, and the same button brings the modern menu back.
- **Per file type:** pick **File type**, then an extension such as `.pdf`, `.zip` or `.docx`, and hide entries for that type only (38 supported types).
- **Convert from the menu:** one switch adds a **Convert to** submenu for 25 file types, with the right targets for each type — images (PNG · JPG · WebP · PDF · GIF · BMP · TIFF), Word (PDF), PowerPoint (PDF), Excel (PDF · CSV), video (MP3 · WAV · GIF), audio (MP3 · WAV). The result is saved next to the original without touching it; if a file with the same name exists, a number is appended.
- **Hide an entry** that gets in your way, and bring it back any time with the same click.
- **Add your own entry** with a name and a command.
- **Arabic and English:** the language button at the top switches the whole interface between **ع / EN** and remembers your choice.
- **Undo:** every change is preceded by a backup, restored from the **Backups** tab in one click.
- **Restore default state:** the first run records your device's menu as it is; after any change, one button in the **Backups** tab puts every entry back to that state and removes anything we added plus the "Convert to" menu.
- **Core Windows entries are never touched** — Copy, Paste, Delete, Rename stay in a separate, collapsed section called **Core Windows entries** that opens only if you want it.
- To close the tool, click **Close** at the top of the page.

## Limits you should know

- Hiding/showing entries applies to the classic menu: on Windows 11 you reach it via right-click → **Show more options**, or Shift + right-click — or turn on **Full menu immediately** and reach it on the first click.
- Turning on **Full menu immediately** restarts Explorer (open File Explorer windows close) and the modern menu and its top icons disappear.
- Some Windows updates may reset this preference; the button re-enables it, and checking the status afterwards is recommended.
- Conversion uses tools already on your device: Word, PowerPoint and Excel conversion need Office installed, and video/audio conversion needs `ffmpeg` (which also handles WebP). When a tool is missing, its conversion entry simply does not appear — no error messages and no automatic installation.
- Conversion creates a new copy and never changes the original. Large files take longer; there is no progress window.
- Conversion errors are written to `state/convert.log` instead of interrupting you with dialogs.

## Troubleshooting

| What you see | Cause | Fix |
|---|---|---|
| "Windows protected your PC" when unpacking or launching | Files have no developer signature | Right-click the ZIP → Properties → Unblock → OK, then unpack. At launch: More info → Run anyway |
| Defender reports a threat | Typical false positive for unsigned PowerShell scripts | Windows Security → Virus & threat protection → Exclusions → add the folder manually. Do not turn protection off |
| Ran `launch.cmd` twice | — | The second copy only opens the page; it does not start a second server |
| Port 8781 is busy | Another program is using it | The tool tries 8782 to 8800 and prints the address in the launch window |
| Entries appear under "Show more options" | Windows 11 shows the modern menu by default | "Full menu immediately" or Shift + right-click |
| Moved the tool folder after turning on "Convert to" | The menu still points to the old path | Switch it off and on again |
| No video, audio or WebP conversion entries | `ffmpeg` is not installed | Install it yourself; the tool installs nothing |
| A conversion fails | Office not installed, the file is open, or the disk is full | Check `state\convert.log`; the original file is untouched |
| A hidden entry won't come back | Another tool set `LegacyDisable` or a global policy on it | Show it from the tool; if it stays hidden, the value comes from another tool |
| `.pdf` entries | We never write to `.pdf` | They belong to other tools and are left alone |

### Menu walkthrough

- Desktop menu: View · Sort by · Refresh · Paste · New · Display settings · Personalise (without "Show more options").

## Feedback

Found a bug or have an idea? [Open an issue](https://github.com/MyT-Studio/context-menu-studio/issues/new/choose) — it can be in Arabic or English. Issues stay public so others can follow along. Please leave out personal file paths or your username when you paste error text.

## Disclaimer

- The tool is provided **"as is"** without any express or implied warranty; using it and changing context-menu settings is at your own risk.
- We collect no data and send it to no one; the page talks to no external server.
- The developer is not liable for any loss or damage resulting from use of the tool; the full license is in `LICENSE`.
- You can go back at any time: **Restore default state** or the backups.

## Security

- The tool runs on your device only; the page never contacts an external party.
- Every change is preceded by a backup of the previous setting in `state/backups`.
- System-wide settings are not modified; changes are written to your own account (HKCU), which is why no admin rights are needed.
- The local server answers its own page only: any request carrying another site's `Origin` (or `Sec-Fetch-Site: cross-site`) is refused with 403, and the listener is bound to `localhost` only.
- Other tools on your device are never touched: all our keys carry the `MyTStudio…` name, and disabling/removing never goes outside our keys.

## For advanced users

<details>
<summary>Technical details</summary>

- Server: PowerShell + `HttpListener` on `localhost` only, default port 8781 (picks the next free one if busy).
- Hiding: `LegacyDisable` for classic entries (when the entry lives in `HKLM`, the `LegacyDisable` flag is written to `HKCU` under the same path so `HKLM` stays intact), and `Shell Extensions\Blocked` for `CLSID` extensions.
- Writes are allowed only under `Software\Classes\<ext>\shell`, `Software\Classes\<ext>\shellex`, system file-association class paths (`SystemFileAssociations`) and `HKCU` — any other path is rejected.
- Restore deletes the current tree and rebuilds it from a JSON snapshot (no `.reg` import, because it merges and never removes).
- "Convert to": a submenu under `HKCU\Software\Classes\SystemFileAssociations\<ext>\shell\MyTStudioConvert`, with numbered keys `01_…` per target; each calls `bin\convert.ps1 -Target <fmt> -Path "%1"`. Engines: System.Drawing for images, Office COM for documents, `ffmpeg` for video and audio. Turning it off deletes our branch only.
- From a terminal: `powershell -NoProfile -ExecutionPolicy Bypass -File server.ps1 -Port 8781 -NoBrowser`.
- Files: `server.ps1` server and API, `core.ps1` registry/backup/convert-menu logic, `bin\convert.ps1` conversion engine, `web\index.html` interface, `state\` state, backups and logs.
- Default state: the first run saves in `state\baseline.json` every entry of the supported menus with its state (visible/hidden) plus the "Full menu" and `Blocked` states. The restore button compares the present with that file and applies the differences through the same functions (hide/show/remove), then clears the change log.

</details>
