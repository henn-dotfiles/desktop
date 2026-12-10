# henn-desktop

Builds and installs the patched desktop stack on Ubuntu 26.04. The stack
follows upstream master ("rolling"), with the henn patches on top. Every
dependency we do not patch comes from Ubuntu's repositories:

| Component | Source | Installed to |
|---|---|---|
| wlroots master (0.21.0-dev) | [henn-dotfiles/wlroots](https://github.com/henn-dotfiles/wlroots) | `/opt/henn/lib` |
| labwc master | [henn-dotfiles/labwc](https://github.com/henn-dotfiles/labwc) | `/opt/henn/bin/labwc` |
| quickshell master | [quickshell](https://git.outfoxxed.me/quickshell/quickshell) (unpatched) | `/opt/henn/bin/quickshell` |
| DMS master | [henn-dotfiles/dux-shell](https://github.com/henn-dotfiles/dux-shell) | `/opt/henn/bin/dms` |
| dms-greeter master | [henn-dotfiles/dux-greeter](https://github.com/henn-dotfiles/dux-greeter) | `/opt/henn/bin/dms-greeter` |
| TLP, TLP-RDW, TLP-PD master | [henn-dotfiles/TLP](https://github.com/henn-dotfiles/TLP) | debs `tlp`, `tlp-rdw`, `tlp-pd` (laptops only) |
| Dotfiles | [henn-dotfiles/dotfiles](https://github.com/henn-dotfiles/dotfiles) | `~/dotfiles`, linked into `$HOME` |

Each patch is a commit on a `henn/<name>` branch of its fork. The forks merge
their patch branches into `henn/main`, and `PATCHED.md` in each fork lists
the patches. This repo only pins which commit of each fork to build
(`versions.env`).

## Install

On a fresh Ubuntu 26.04:

```sh
git clone https://github.com/henn-dotfiles/desktop.git
cd desktop
./install.sh
```

The script:

1. Adds the DMS PPAs (`ppa:avengemedia/dms`, `ppa:avengemedia/danklinux`)
   and installs the build dependencies, Go and the `dms` package.
2. Clones the sources at the pinned refs into `~/.cache/henn-desktop/src`.
3. Prepares wayland-protocols 1.50 in the cache directory for the wlroots and
   labwc builds (Ubuntu's 1.47 is too old). It is not installed.
4. Builds wlroots into `/opt/henn`, then labwc against it. The apt
   `libwlroots` is left alone.
5. Builds quickshell into `/opt/henn` and diverts `/usr/bin/quickshell` (and
   so `/usr/bin/qs`) to it with `dpkg-divert`.
6. Builds the `dms` binary from the fork with the patched QML shell and the
   `dux-qt-base` runtime (DMS's quickshell fork, which it loads instead of
   `qs`) embedded, installs it to `/opt/henn/bin/dms` and diverts
   `/usr/bin/dms` to it. The apt `dms` package still supplies the other
   runtime dependencies and the systemd user unit. apt upgrades put their
   binaries at `/usr/bin/*.distrib` and do not replace ours.
7. Builds `dms-greeter` the same way and links `/usr/local/bin/dms-greeter`
   to it.
8. Builds TLP debs (`tlp`, `tlp-rdw`, `tlp-pd`) from the fork with upstream's
   Debian packaging, pins Ubuntu's TLP and power-profiles-daemon out in
   `/etc/apt/preferences.d/henn-tlp`, and installs the debs keeping a changed
   `/etc/tlp.conf`. Ubuntu's TLP 1.8 has no `tlp-pd`, which DMS needs for
   power profiles.
9. Clones the dotfiles to `~/dotfiles` if they aren't there and runs their
   `install.sh`. Files it replaces are backed up.
10. Restarts the `dms` user service if it is running.

The installed pins are recorded in `/opt/henn/share/henn-desktop/installed.env`.
Running `./install.sh` again rebuilds only the components whose pin changed.

Options: `--skip-apt` skips step 1, `--force` rebuilds everything, and
component names (`wlroots`, `labwc`, `quickshell`, `dms`, `greeter`, `tlp`,
`dotfiles`) limit the run to those. `--no-dotfiles` leaves the dotfiles out,
and `HENN_DOTFILES` puts them in another directory. `PREFIX` and `HENN_SRC` override the install and
source directories. `HENN_JOBS` sets the build parallelism (default 8).

Then log out and pick "labwc (henn)" on the login screen. Without the
dotfiles, start the session with `/opt/henn/bin/labwc`.

## Adding a patch

1. In the fork, branch `henn/<name>` off upstream master, commit the patch,
   and merge it with `--no-ff` into `henn/main`. Add it to `PATCHED.md`.
2. Push both branches.
3. Put the new `henn/main` commit in `versions.env` and commit it here.
4. Run `./install.sh`.

## Upgrading upstream

Rebase `henn/main` with its merges onto the new upstream master
(`git rebase --rebase-merges --update-refs --onto <new> <old> henn/main`),
which moves every `henn/*` branch along, then bump the pin here. A wlroots
bump usually needs labwc changes (see labwc's `henn/wlroots-0.21`).

## Uninstall

```sh
sudo rm /usr/bin/dms /usr/bin/quickshell /usr/local/bin/dms-greeter
sudo dpkg-divert --rename --remove /usr/bin/dms
sudo dpkg-divert --rename --remove /usr/bin/quickshell
sudo rm -rf /opt/henn
# TLP back to Ubuntu's (it has no tlp-pd):
sudo rm /etc/apt/preferences.d/henn-tlp
sudo apt-get install --allow-downgrades tlp=$(apt-cache policy tlp | awk '/ubuntu/{print $1; exit}') tlp-rdw && sudo apt-get purge tlp-pd
```
