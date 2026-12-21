# linux-intelligent-tiering

Automatic, age-based cleanup for `~/Downloads` and `~/Pictures/Screenshots` on Linux.

`tier` sorts files into "storage tiers" as they get older, the same way Amazon S3 moves objects you stop touching into cheaper storage classes. New files stay where you left them. Older files move into tier folders, and files nobody has touched in two months go to the Trash. Anything you want to keep forever can be locked.

It's a small set of Bash scripts plus a systemd user timer that runs the cleanup every night at midnight. There's also an optional right-click menu for the GNOME Files app.

> Inspired by AWS S3 Intelligent-Tiering. Not affiliated with Amazon Web Services.

## Why I built this

After moving to Ubuntu, my Downloads and Screenshots folders filled up fast: certificates, school files, installers, and hundreds of screenshots I only needed once. I was studying AWS at the time, and S3's lifecycle tiers seemed like a good model for the problem: don't delete things right away, just move them further back the older they get.

I also wanted a real project to learn Bash, systemd and Git properly, so I wrote everything here by hand.

## How it works

Each folder it manages is called a **bucket**. A file's tier depends on how many days ago it was created on your disk:

| Age | Where the file lives |
|---|---|
| 0 to 7 days | The bucket's main folder (untouched) |
| 8 to 14 days | `Tiers/1-Standard-IA` |
| 15 to 30 days | `Tiers/2-Glacier` |
| 31 to 60 days | `Tiers/3-Deep-Archive` |
| 61+ days | Your desktop Trash (recoverable) |
| Locked | `Tiers/0-Object-Lock` (never moved or trashed) |

After the first run, each bucket looks like this:

```text
~/Downloads/
├── (your newest files)
└── Tiers/
    ├── 0-Object-Lock/
    ├── 1-Standard-IA/
    ├── 2-Glacier/
    ├── 3-Deep-Archive/
    └── logs/
        └── 2026-12 intelligent-tiering.log
```

A few details worth knowing:

- **Age means creation date on this disk** (the file's "birth time"), not when it was last edited. Moving a file keeps its age. Copying a file gives the copy a fresh age.
- **Retrieving or unlocking a file restarts its clock**, so a file you bring back gets a full week in the main folder again.
- **Name clashes are numbered.** If `report.pdf` already exists in the destination, the new one becomes `(1) report.pdf`, then `(2) report.pdf`, and so on.
- **Files with an unknown birth time are skipped**, never moved.
- **Everything is logged**, one log file per bucket per month.

## Requirements

- Linux with **systemd** (for the nightly timer)
- **Bash 4** or newer
- A filesystem that records birth time, such as **ext4**, **btrfs** or **XFS**. Check with `stat -c %W <file>`: any number other than `0` means it works.
- `gio` (for moving files to the Trash) and `notify-send` (for pop-ups)
- `zenity` and **GNOME Files (Nautilus)**, only if you want the right-click menu

On Ubuntu, the tools can be installed with:

```bash
sudo apt install libglib2.0-bin libnotify-bin zenity
```

Tested on Ubuntu 26.04 LTS with GNOME on Wayland.

## Installation

### 1. Get the files

```bash
git clone https://github.com/jayveedelarosa/linux-intelligent-tiering.git
cd linux-intelligent-tiering
chmod +x intelligent-tiering.sh tier-menu.sh
```

Clone it somewhere permanent, like `~/Projects`. The steps below create links that point into this folder, so moving it later will break them (see [Troubleshooting](#troubleshooting)).

Both buckets need to exist before the first run:

```bash
mkdir -p ~/Downloads ~/Pictures/Screenshots
```

### 2. Install the `tier` command

```bash
mkdir -p ~/.local/bin
ln -s "$PWD/intelligent-tiering.sh" ~/.local/bin/tier
tier help
```

If `tier` isn't found, log out and back in. Ubuntu only adds `~/.local/bin` to your `PATH` if the folder existed when you logged in.

The timer and the right-click menu both expect the command at `~/.local/bin/tier`, so keep that location.

### 3. Do a safe first run

Your first real run may move a lot of files at once, and anything older than 60 days goes straight to the Trash. Preview it first:

```bash
tier run --dry-run
```

Lock anything you want to keep forever (certificates, resumes, IDs):

```bash
tier lock ~/Downloads/important-file.pdf
```

Then run it for real:

```bash
tier run
tier status
```

### 4. Turn on the nightly timer

```bash
systemctl --user link "$PWD/tier.service" "$PWD/tier.timer"
systemctl --user enable --now tier.timer
systemctl --user list-timers
```

The `tier.timer` row should show the next run at midnight. If your computer is off or asleep at midnight, the missed run happens once, right after you log in or wake it up.

### 5. Add the right-click menu (optional)

```bash
mkdir -p ~/.local/share/nautilus/scripts
ln -s "$PWD/tier-menu.sh" ~/.local/share/nautilus/scripts/Tier
nautilus -q
```

Open Files again, right-click one or more files, and choose **Scripts > Tier**.

## Usage

```text
tier <command> [options]
```

| Command | What it does |
|---|---|
| `tier run` | Move files to the right tier based on their age |
| `tier run --dry-run` | Show what `run` would do, without moving anything |
| `tier status` | Count the items in each tier |
| `tier lock <path>` | Move an item into Object-Lock (never moved or trashed) |
| `tier unlock <path>` | Take an item out of Object-Lock and back to the main folder |
| `tier retrieve <path>` | Bring an item from any tier straight back to the main folder |
| `tier trash <path>` | Send an item to the Trash right away (logged) |
| `tier help` | Show the built-in help |

Paths must point inside one of the buckets. Tip: drag a file from Files into the terminal to paste its full path.

Examples:

```bash
tier lock ~/Downloads/Tiers/2-Glacier/certificate.pdf
tier retrieve ~/Pictures/Screenshots/Tiers/1-Standard-IA/diagram.png
tier trash ~/Downloads/old-installer.deb
```

`tier status` shows how many items are in each tier:

![tier status output in the terminal](docs/images/status.png)

### From the Files app

Select one or more files, right-click, and choose **Scripts > Tier**:

![The Tier entry in the Files right-click menu](docs/images/menu-scripts.png)

Pick Lock, Unlock, Retrieve or Trash from the list. Trash asks for confirmation first.

![Choosing a command from the Tier list](docs/images/menu-choose.png)

When it's done, a dialog shows how many files worked, plus the reason for any that didn't.

![The result dialog after locking files](docs/images/menu-result.png)

## Logs and notifications

Each bucket keeps monthly logs in `Tiers/logs/`:

```text
=== <Downloads> run started (automatic) 2026-12-05 01:32:14 ===
[2026-12-05 01:32:15] <report.pdf> from Downloads moved to 1-Standard-IA SUCCESSFULLY
[2026-12-05 01:32:17] <setup-guide.md> from 2-Glacier moved to 3-Deep-Archive SUCCESSFULLY
Summary: 2 moved, 0 trashed, 0 failed
=== <Downloads> run ended (automatic) 2026-12-05 01:32:21 ===
```

Runs started by the timer are marked `(automatic)`. Runs you start yourself are marked `(manual)`.

After a run, you get one desktop pop-up per bucket, but only if something was moved, trashed or failed. Quiet nights stay quiet. If any move failed, the pop-up is marked urgent.

## Managing the timer

| Task | Command |
|---|---|
| See the next and last run | `systemctl --user list-timers` |
| Check the last run's result | `systemctl --user status tier.service` |
| Read error messages | `journalctl --user -u tier.service -n 20` |
| Run it now, the same way the timer does | `systemctl --user start tier.service` |
| Pause until your next login | `systemctl --user stop tier.timer` |
| Resume | `systemctl --user start tier.timer` |
| Turn it off for good | `systemctl --user disable --now tier.timer` |

If you're editing the script close to midnight, pause the timer first so a half-finished version never runs.

## Customization

All settings live at the top of the scripts or in the timer file. After changing `tier.service` or `tier.timer`, run `systemctl --user daemon-reload`.

- **Bucket folders:** change `SCREENSHOTS` and `DOWNLOADS` near the top of `intelligent-tiering.sh`. Each bucket must already exist. Adding a third bucket takes more work, since the two buckets are also used in the status, run and path-checking sections.
- **Day ranges:** edit the numbers in the `get_target_tier` function. Keep the ranges in order with no gaps, and update the help text to match.
- **Schedule:** change `OnCalendar=` in `tier.timer`. Check a new value before using it with `systemd-analyze calendar "your value"`.
- **Pop-up retries:** the nightly script tries a pop-up up to 5 times, 3 seconds apart, in case the desktop is still starting up after login.

## Troubleshooting

**`tier: command not found`**
Log out and back in, or check the link with `ls -l ~/.local/bin/tier`.

**The timer never runs**
Check `systemctl --user list-timers`. User timers only run while you're logged in (a locked screen counts). A run missed while you were logged out or powered off happens once at your next login.

**I moved or renamed the project folder and things stopped working**
The links still point to the old location. Fix them:

```bash
ln -sf "$PWD/intelligent-tiering.sh" ~/.local/bin/tier
ln -sf "$PWD/tier-menu.sh" ~/.local/share/nautilus/scripts/Tier
systemctl --user disable tier.timer
rm ~/.config/systemd/user/tier.service ~/.config/systemd/user/tier.timer
systemctl --user link "$PWD/tier.service" "$PWD/tier.timer"
systemctl --user enable --now tier.timer
```

Run these from inside the project folder.

**No pop-up after a login catch-up**
The run happens a few seconds after login, sometimes before the desktop can show notifications. The script retries for about 12 seconds. Either way, the log has every result.

**A file was skipped**
Its birth time is probably unknown (`stat -c %W` shows `0`). This happens on some filesystems and network drives.

**I want a trashed file back**
Open the Trash in Files and restore it. `tier` uses the normal desktop Trash, so nothing is deleted permanently until you empty it.

## Uninstall

```bash
systemctl --user disable --now tier.timer
rm ~/.config/systemd/user/tier.service ~/.config/systemd/user/tier.timer
systemctl --user daemon-reload
rm ~/.local/bin/tier ~/.local/share/nautilus/scripts/Tier
```

Your files stay where they are. Anything still inside a `Tiers` folder can be moved back by hand, or with `tier retrieve` before you remove the command.

## Known limitations

- Only two buckets, `~/Downloads` and `~/Pictures/Screenshots`, are supported out of the box.
- Age is based on birth time, so filesystems that don't record it will have every file skipped.
- The timer is a systemd **user** timer: it only runs while you're logged in.
- The right-click menu only works in GNOME Files (Nautilus), and it needs `zenity`.
- Moving the project folder breaks the installed links until you recreate them.
- Locked files are never moved or trashed. If you lock a lot, `0-Object-Lock` will keep growing.

## License

[MIT](LICENSE)
