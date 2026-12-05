# Adding a package to this repository

Every package here is offered to everyone who opens Settings › Marketplace in rustyfiles, so
each one has to be as fast, as careful with files and as plain to use as rustyfiles itself. These
are the rules a pull request with a new package, or a new version of one, is held to. Read the
[guide in the README](README.md#making-a-package) first.

A package that does not keep to them can still be made and used: put it in your own Local
packages. Only this repository's Marketplace is held to them.

## What a package must do

**Speed**

- A panel's first `view` comes within 200 ms of the program starting, and an `update` within
  50 ms of the event it answers. A `report` for a detail section ends within 300 ms for an
  ordinary file (a photo, a document, a model of a few MB).
- Anything slower (converting, saving, checking a large file) runs on a thread of its own and
  is shown as a Status Center card (`progress`, or a panel's `task` lines), never as a panel that
  does not answer.
- A program that keeps running (a filter or a panel) uses **0 % CPU** when nothing happens: it
  waits on its stdin, and never polls or wakes itself on a timer.
- It uses less than **50 MB** of memory while it waits, and frees what it took for a task when
  the task ends. Large pictures are read as thumbnails at the size they are needed, not whole.
- It ends when its stdin closes, and on `SIGTERM` it removes any half-written file.

rustyfiles enforces part of this itself (programs start only when what they add is shown, a
hidden panel's program is ended after 30 seconds, at most 300 controls and 256 KB a line, a
crash takes down only its own panel), but the numbers above are for the package to keep.

**Care with files**

- A package never changes or overwrites a file the user selected unless they ticked a checkbox
  for it (`toggle`) or pressed a button that says so. New files go beside the originals under a
  name that is not taken ("Name (small).jpg", then "… 2").
- It writes to a temporary name and renames when done, so a stopped or failed run leaves nothing
  broken behind.
- It touches only the files it is given and the folder shown, and its own folder.
- It uses the network only if its `description` says what for. It never sends the user's files,
  names or paths anywhere the description does not name.

**What it is made of**

- **No `webPanels`.** Web panels are for packages people keep in Local packages for themselves;
  rustyfiles refuses to install one from here. Make a native panel (`panels`); if a control you
  need is missing, ask for it in rustyfiles.
- The source of every program is in the pull request, and it builds with `./build.sh`. Binaries
  are built by the maintainers, for Apple silicon and Intel (`RF_UNIVERSAL=1`), not taken from
  the pull request.
- No new dependency that has to be installed on the user's Mac (Homebrew, Python packages,
  ffmpeg): a package uses what macOS has, or carries what it needs.
- No secrets, keys, personal names, email addresses or paths from your own Mac in any file.

**How it looks and reads**

- `description` says in one or two plain sentences what the package adds and where it appears.
- `version` is raised for every change, with a line in `changes`, written for the person using
  it ("The panel shows the new file size", not "refactor").
- Texts are short, plain English, in the words rustyfiles uses (folder, item, selected). Errors
  are one sentence that says what went wrong and with which file.
- Icons are from `macos/icons.txt` in rustyfiles.
- Panels and cards look right in light and dark mode, and in a narrow sidebar.

## What the pull request has

- The package's folder, and a line for it in the README's table.
- `./check.sh` passes (it checks the manifest, the programs, web panels, personal data and the
  zip's size).
- Tests (`swift test`, or a script) for anything that computes: sizes, names, parsing, presets.
- What you measured: the time to the first `view` or the report, and the memory and CPU of the
  program while it waits (`ps -o %cpu,rss -p <pid>`), on which Mac.
- A screenshot in light mode and one in dark mode of what the package adds.
- What you did not try (Intel Macs, very large files, file names with quotes), said plainly.

## How a package is reviewed

A maintainer runs `./check.sh`, builds the package, installs it in a copy of rustyfiles with its
own settings (`RF_MARKETPLACE_DIR=<empty folder>`), measures it as above and reads the source,
mainly for what it does with files and the network. A package is published with
`./release.sh` once it is merged (see the README's Publishing).
