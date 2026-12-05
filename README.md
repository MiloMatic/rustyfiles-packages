# rustyfiles packages

Community packages for the **Marketplace** in [rustyfiles](https://github.com/gelenmedya/rustyfiles)
for macOS, and the guide for making your own.

A package adds things to rustyfiles: actions in the files' right-click menu, a card in the details
pane, a filter in the command bar, and panels of its own with sliders, buttons, fields and lists
in the sidebar or the details pane. It never puts code inside rustyfiles: it is a folder with a
`package.json`, which says what the package adds, and programs of its own. rustyfiles draws every
menu item, button, card and panel itself, with the same controls as the rest of the app, and runs
the package's programs. No package comes with rustyfiles; every package is one the user adds.

- [Adding a package to rustyfiles](#adding-a-package-to-rustyfiles)
- [The packages](#the-packages)
- [Making a package](#making-a-package): start from [`hello-world`](hello-world)
- [Rules for a pull request with a package](CONTRIBUTING.md)
- [Building the packages here](#building-the-packages-here)
- [Publishing](#publishing-for-the-maintainers-of-this-repository)
- [Sharing your package](#sharing-your-package)

## Adding a package to rustyfiles

The packages in this repository are listed under **Available** in Settings › Marketplace:
click **Install**. A package from somewhere else, or one you are making:

1. Get the package as a folder or a `.zip`.
2. Put it in Local packages,
   `~/Library/Application Support/rustyfiles/marketplace/source/`. The **Local packages** button
   in Settings › Marketplace opens it. (Packages from this repository are never put
   there: Install puts them straight into rustyfiles' `installed/` folder.)
3. It shows up under **Available** in Settings › Marketplace: click **Install**.

Nothing a package adds shows up or runs until it is installed. A package's programs run as you, so
install packages only from people you trust (see [Trust](#what-a-package-can-and-cannot-do)).
When a newer version is put in the folder, Settings shows **Marketplace (1)** and the package
gets **Update** and **What's new**.

## The packages

| Package | What it adds |
| --- | --- |
| `hello-world` | A starting point for your own package: **Say Hello** in Quick Actions, a **Hello World** card in the details pane, a **Hello** dropdown in the command bar and a **Hello** panel with a slider in the sidebar, all shell scripts |
| `finder-quick-actions` | The picture Quick Actions macOS keeps for Finder: Create PDF, Convert Image (PNG, JPEG, HEIC), Remove Background |
| `extension-filter` | Lets you filter by file type, with a dropdown of the file types in the current folder |
| `video-encoder` | A simple way to encode videos to formats optimised for social media |
| `image-converter` | A simple way to convert images to formats optimised for social media |
| `image-resizer` | A **Resize** panel in the details pane for pictures: sliders for the size and the quality, the new size and file size as you move them, and a button that saves a copy |
| `mesh-repair` | **3D Mesh repair**: a **Mesh check** section for one STL or 3MF file that lists what is wrong with the mesh, and **Fix issues**, which saves a repaired copy |

The Video encoder package uses AVFoundation, so the Mac's own hardware encoders do the work and
the package is small (no ffmpeg). It writes "Name (Instagram Reel).mp4" beside each video and
never changes the original. Its presets are in `Sources/EncoderCore/Presets.swift`, and a test
checks that they match the ids in `package.json`. What macOS cannot decode (VP9, AV1, and most
MKV, WebM and AVI files) fails with a message naming it.

The Image converter package does the same for pictures with ImageIO. It writes "Name (Instagram
4x5).jpg" beside each picture. A picture for a platform is turned upright, made sRGB and saved
without its place and camera details, since those would be published with it; the formats keep
the picture's own colours and details. Presets with a platform's file size limit lower the JPEG
quality until the file fits. SVG, which ImageIO does not read, is drawn by macOS at the size it
is needed. WebP cannot be written: macOS reads it but has no writer for it.

The 3D Mesh repair package uses `report`: selecting an STL or 3MF file checks it (holes,
non-manifold edges and vertices, flipped faces, inside-out shells, degenerate and duplicate
faces; self-intersections and overlapping shells are shown only), and **Fix issues** writes
"Name (repaired).stl/.3mf" beside it, which is then selected and checked in turn. With
**Replace file** ticked it repairs the file itself instead: the repaired mesh is written beside it
first and then takes its place, so a failed or stopped run leaves the file as it was. In a 3MF only
the meshes are rewritten; plates, settings and thumbnails are copied as they are. Its engine
(MeshKit) is pure Swift with tests (`swift test`).

The Extension filter package groups the extensions by kind: Images, Videos, Audio, 3D & CAD,
Documents, Spreadsheets, Presentations, Text, Web pages, Code, Data & config, Fonts, Archives,
Apps & installers, Keys & certificates, and Other for the rest, so every extension is in a group.
Each kind has its own list of extensions (`Sources/ExtensionKinds/Kinds.swift`); an extension in
no list falls back to its system type (UTType). The lists come first because the system type is
not enough: types that apps declare often conform to nothing (3MF, STEP, F3D, Blender files), many
extensions have none (SCAD, SKP, SLDPRT), and some mean something else to macOS (.ts is a video
to it, TypeScript in practice). A kind with more than one extension in the folder is a submenu
with **All** and each extension; a kind with one is just that extension (HTML). Kinds come by
how many items they have, Other last. `swift test` in the package checks the grouping.

Why there is a Finder Quick Actions package: Finder's Create PDF,
Convert Image and Remove Background are Shortcuts actions that macOS gives only to Finder (Finder
holds a private entitlement, `com.apple.shortcuts.contextual-actions-client`, that no other app
can have).

## Making a package

The quickest start is a copy of [`hello-world`](hello-world). It has one of each thing a package
can add, written as shell scripts, so nothing needs to be built:

```
hello-world/
  package.json        what it adds: an action, a card, a filter and a panel
  bin/hello           the action, the card's report and the card's button
  bin/hello-filter    the filter, which keeps running and talks in JSON lines
  bin/hello-panel     the sidebar panel, which keeps running and talks in JSON lines
```

1. Copy the folder and give the copy its own `id` (and `name`) in `package.json`.
2. Remove what you do not need from `contributes`, and change the scripts. Each script says at
   the top how rustyfiles runs it.
3. Try the programs in Terminal first, in a folder with a few files:

   ```
   bin/hello report notes.txt
   bin/hello card da --shout notes.txt
   printf '%s\n' '{"type":"folder","entries":[]}' '{"type":"select","ids":["text"]}' | bin/hello-filter
   printf '%s\n' '{"type":"context","selection":[],"count":2}' '{"type":"event","id":"size","kind":"change","value":70}' | bin/hello-panel
   ```

4. Put the folder in Local packages; it shows up under **Available**: click **Install** (see
   [Trying a package](#trying-a-package) to keep your own settings out of it).

After that, write the programs in whatever you like: a Swift tool, a Python script, a binary.
The packages in this repository are written in Swift and are complete examples of each kind of
contribution: `finder-quick-actions` (actions), `extension-filter` (a filter), `video-encoder`
and `image-converter` (cards with choices), `mesh-repair` (a card with a report and a checkbox),
`image-resizer` (a panel with sliders and a live estimate).

A package that needs more than a card's one dropdown and one button makes a
[panel](#panels-controls-of-your-own-in-the-sidebar-or-the-details-pane): it describes its controls
and rustyfiles draws them, so it can have any number of sliders, fields and buttons without
rustyfiles changing.

The rest of this section is the reference: the manifest, how programs are run, and the
protocols.

### What a package can and cannot do

| A package can | A package cannot |
| --- | --- |
| Add actions to the files' right-click menu (**Quick Actions** submenu) | Add items to rustyfiles' own menus and toolbar |
| Add a card to the details pane, with a report, one dropdown of choices, one checkbox and one button | Draw pixels itself, or open windows inside rustyfiles |
| Add panels to the sidebar or the details pane, made of any number of rustyfiles' controls (sliders, buttons, fields, dropdowns, lists, pictures …), changed live by its program | Use a control rustyfiles does not have (it is then added to rustyfiles for everyone) |
| Show a web page in a panel, in a package you keep in Local packages for yourself | Have a web panel in this repository's Marketplace (see [webPanels](#webpanels-a-web-page-for-your-own-packages-only)) |
| Add a dropdown to the command bar that filters the list **by extension** (and folders) | Filter by size, date, contents or name, or sort the list |
| Run any program you ship: a Swift tool, a shell script, a Python script, … | Run code inside rustyfiles, or read its settings or state |
| Read and write files, use the network and the Mac's frameworks (it runs as the user) | Run on its own: a program only runs when the user uses what it adds |
| Show progress and an error on a Status Center card | Show notifications or alerts of its own through rustyfiles |
| Have the new files it made selected afterwards | Choose the selection, change folder or open tabs |
| Use the icons rustyfiles has (see [Icons](#icons)) | Bring its own icon images |
| Say what each version changed (`changes`) | Have settings of its own (not done yet) |

Packages are for the macOS app only. The Windows app has no Marketplace.

**Trust.** rustyfiles does not sandbox packages or check signatures. A package's programs can do
anything the user can do, so a package is trusted as much as whoever made it. Write programs that
only touch the files they are given, and never overwrite those files unless the user asked for it
(see the `toggle` checkbox in [detailSections](#detailsections-a-card-in-the-details-pane)).

### The package folder

```
my-package/
  package.json        what the package adds (required, at the top)
  bin/…               its programs: any file that can be run (a binary, or a script with #!)
  …                   anything else the programs need
```

To share a package, zip the folder. The zip may have `package.json` at its top, or a single
folder that has it. Put the folder or the `.zip` in
`~/Library/Application Support/rustyfiles/marketplace/source/` (Local packages); it shows up
under **Available** at once. When that folder has more than one version of a package, the newest
is offered.

Keep the programs' execute permission in the zip. rustyfiles unpacks it with `ditto`, which
keeps it, and `zip -r` and Finder's Compress also keep it.

Packages written in Swift can use this repository's `build.sh` (see
[Building the packages here](#building-the-packages-here)): it builds the Swift package and puts
the programs that the manifest names into `bin/`.

### package.json

```json
{
  "id": "hello-world",
  "name": "Hello World",
  "version": "0.2.0",
  "description": "Shown under the name in Settings › Marketplace.",
  "author": "you",
  "minAppVersion": "0.1.0",
  "changes": [
    { "version": "0.2.0", "notes": ["What this version changed, one line per change."] },
    { "version": "0.1.0", "notes": ["The first version."] }
  ],
  "contributes": {
    "contextActions": [ … ],
    "detailSections": [ … ],
    "toolbarFilters": [ … ],
    "panels": [ … ]
  }
}
```

| Field | Required | What it is |
| --- | --- | --- |
| `id` | yes | Lower case `a-z 0-9 . - _`, not starting with a dot. It must never change: it is how an update finds the installed package. |
| `name` | yes | Shown in Settings › Marketplace. |
| `version` | yes | Numbers with dots (`1.2.0`); a leading `v` is ignored. A higher version is offered as an update. Only `a-z 0-9 . - _`. |
| `description` | no | Shown under the name: say what the package adds and where it appears. |
| `author` | no | Shown beside the version. |
| `minAppVersion` | no | The oldest rustyfiles it works with; the install is refused on an older one. |
| `changes` | no | What each version changed. When an update is offered, **What's new** lists the notes of every version after the installed one. |
| `contributes` | yes | What the package adds: any of the lists below (`contextActions`, `detailSections`, `toolbarFilters`, `panels`, `webPanels`). |

Every `program` is a path inside the package, such as `bin/tool`. Every `id` inside
`contributes` should stay the same across versions, because what the user chose in a card is
remembered by package and section id.

### The program's side

This is the same for every program rustyfiles runs (actions, a card's button, a card's report):

- It is started directly, **not through a shell**: each item of `args` is one argument, with
  no quoting, globbing or `$VARIABLES`. Write a script with a `#!` line if you need a shell.
- Placeholders in `args`:
  - `{paths}` becomes the selected files' full paths, one argument each;
  - `{folder}` becomes the folder shown;
  - `{choice}` becomes the id of the option chosen in a card's dropdown;
  - `{toggle}` becomes a card's checkbox `value` when it is ticked, and is left out when it is not.

  Without `args`, the program gets the paths only.
- It runs in the folder shown (its working directory), with `RF_PACKAGE_DIR` set to the package's
  own folder, and the rest of the environment as rustyfiles has it. Its stdin is empty.
- It runs off rustyfiles' main thread, so a slow program never freezes the window. There is no
  time limit.
- It may print JSON lines on stdout, one object per line. Lines that are not JSON are ignored.
- It ends with exit code 0 when all went well. Otherwise it ends with another code and the reason
  on stderr: the Status Center card shows the last three lines of stderr.
- Stopping its Status Center card sends it `SIGTERM`. Remove any half-written file when that
  happens, and write to a temporary name first so a stopped run leaves nothing broken.
- Texts that you print are shown as you write them: rustyfiles does not translate them.

The lines that an action or a card's button may print:

```
{"type":"progress","done":3,"total":10}            moves the Status Center card's progress
{"type":"created","path":"/…/photo (small).jpg"}   a file it made (or changed): selected when the folder is listed again
```

After the program ends, whether it succeeded or not, the folder is listed again.

### contextActions: right-click actions

```json
{ "id": "remove-bg", "title": "Remove Background", "icon": "image-minus",
  "fileTypes": ["public.image"], "multiple": true,
  "program": "bin/quick-actions", "args": ["remove-bg", "{paths}"] }
```

| Field | What it is |
| --- | --- |
| `id`, `title`, `icon` | The menu item. |
| `fileTypes` | UTType identifiers. The action is offered when **every** selected item conforms to one of them. Leave it out for all items. |
| `multiple` | Whether it is offered when more than one item is selected. Default: false. |
| `submenu` | Actions of a package with the same `submenu` title are shown together in a submenu with that name (Convert Image ▸ PNG, JPEG, HEIC). |
| `program`, `args` | What runs (see [The program's side](#the-programs-side)). |

The actions are in the files' **Quick Actions** submenu, the last item of the right-click menu.
They are not offered inside archives or in the Trash.

### detailSections: a card in the details pane

```json
{ "id": "encode", "title": "Encode video", "icon": "video",
  "fileTypes": ["public.movie"], "multiple": true, "button": "Encode",
  "program": "bin/video-encoder", "args": ["encode", "{choice}", "{toggle}", "{paths}"],
  "choices": [
    { "title": "Instagram", "options": [
      { "id": "instagram-reel", "title": "Instagram Reel / Story",
        "detail": "1080 × 1920 (9:16) · the middle is kept · H.264, AAC" } ] },
    { "title": "Formats", "options": [ … ] } ],
  "toggle": { "title": "Replace file", "value": "--replace" },
  "report": { "program": "bin/video-encoder", "args": ["report", "{paths}"] } }
```

When the selected items match `fileTypes` and `multiple`, the details pane shows a card under the
item's details. It has the icon and `title`, "For the N selected items" when there is more than
one, and then:

- **`choices`** (optional): one dropdown. Each group's `title` is a heading in it, and the chosen
  option's `detail` is shown under it. `{choice}` becomes the option's `id`. The choice is
  remembered per package and section, so the next files get the same one.
- **`toggle`** (optional): one checkbox, left of the button. It is off at first, and is then
  remembered per package and section. Use it for something the user must ask for, like
  overwriting the file.
- **`button`**: the button's title ("Run" if left out). It runs `program` the way an action
  runs, with the same Status Center card. A program that changes a selected file itself should
  print `created` with that file's path: the card then checks the file again.
- **`report`** (optional): a program that is run as soon as the card is shown, to say something
  about the files before anything is done. The card shows "Checking…" and its button is off
  until the report ends. It is stopped when the selection changes.

What a report prints becomes the card's contents:

```
{"type":"status","text":"3 issues found","tone":"warning"}   beside the title (under it when too long)
{"type":"heading","text":"Errors"}                            a small heading
{"type":"row","label":"Open edges","value":"3","tone":"warning","detail":"…"}   label left, value right; detail is the tooltip
{"type":"row","label":"Self-intersecting faces","value":"3","help":"…"}   help: a ? after the label that shows the text at once
{"type":"text","text":"…"}                                    a paragraph; a thin line separates it from rows above it
{"type":"button","enabled":false}                             the button off: nothing to do
```

`tone` is `ok` (green), `warning` (orange) or `error` (red); without one the text is plain. When
a report fails, the last lines of its stderr are the status, in red, and the button stays on. A
report is kept for the file's path, size and date and the package's version, so selecting the
file again shows it at once. Make reports fast, and never change files in one.

### toolbarFilters: a dropdown in the command bar

```json
{ "id": "types", "title": "Types", "icon": "funnel", "program": "bin/extension-filter" }
```

The dropdown sits before the Filter button, one per pane. Its program is started the first time
the dropdown is used and **keeps running**. It runs in the package's folder (not the folder
shown), and it talks with rustyfiles in JSON lines on its stdin and stdout:

```
rustyfiles → program   {"type":"folder","entries":[{"name":"a.jpg","ext":"jpg","uti":"public.jpeg","isDir":false}, …]}
program → rustyfiles   {"type":"options","options":[{"id":"ext:html","label":"HTML","count":1},
                         {"id":"group:image","label":"Images","count":4,"children":[{"id":"kind:image","label":"All","count":4}, …]}, …]}
rustyfiles → program   {"type":"select","ids":["ext:jpg","folders"]}
program → rustyfiles   {"type":"predicate","extensions":["jpg","/"]}
```

- `folder` comes when the program starts and whenever the pane shows a folder or lists it again.
  `entries` holds every item the list could show. `ext` is the lower-case extension, and `""` for
  no extension and for folders.
- `options` may be sent at any time. `count` is optional. An option with `children` is a submenu:
  its own id is never ticked.
- `select` carries the ids the user ticked (`[]` when the choice is cleared). After a `folder`,
  the current choice is sent again if there is one.
- `predicate` says which items to keep, and it is **declarative**: rustyfiles filters by it
  without asking about each file. `extensions` holds the extensions to keep, `""` for files with
  no extension and `"/"` for folders. An empty list means no filter.
- The program must end when its stdin closes. What it writes to stderr goes to rustyfiles' own
  stderr. If it crashes, it is started again the next time the dropdown is used.

The choice belongs to the tab and starts over in each folder.

### panels: controls of your own in the sidebar or the details pane

```json
{ "id": "resize", "title": "Resize", "icon": "image-down", "place": "details",
  "fileTypes": ["public.image"], "multiple": true,
  "program": "bin/image-resizer", "args": ["panel"] }
```

| Field | What it is |
| --- | --- |
| `id`, `title`, `icon` | The panel's title line. |
| `place` | `"sidebar"`: at the bottom of the sidebar, above Settings; the title folds it away. `"details"`: a card in the details pane, under the other cards. |
| `fileTypes`, `multiple` | For `"details"`: shown when the selection matches, as for `detailSections`. The sidebar shows its panels whatever is selected. |
| `program`, `args` | The program that makes the panel. `args` has no placeholders here: the program is told the selection in messages. |

The package does not draw the panel. It sends rustyfiles a tree of controls, and rustyfiles draws
them with AppKit, the same controls as the rest of the window, in light and dark mode. So a panel
is as fast as rustyfiles' own, and needs nothing new in rustyfiles to have any number of controls.

**The program** is started when the panel is shown and **keeps running**. It runs in the package's
folder, with `RF_PACKAGE_DIR` set, and talks with rustyfiles in JSON lines:

```
rustyfiles → program   {"type":"context","folder":"/…","selection":["/…/a.jpg"],"count":1,"appearance":"dark"}
program → rustyfiles   {"type":"view","body":[ …controls… ]}
rustyfiles → program   {"type":"event","id":"size","kind":"input","value":42}
program → rustyfiles   {"type":"update","id":"newSize","props":{"value":"1680 × 1260"}}
```

- `context` comes first, then whenever the folder or the selection changes (at most every 0.1 s:
  holding an arrow key is one message). `selection` holds at most 1000 paths; `count` is how many
  there are.
- `view` replaces the whole panel. Controls with the same `id` are kept, so a slider being dragged
  or a field being typed in is not interrupted. Send `view` when the panel's shape changes (a
  new selection), and `update` for anything smaller.
- `update` changes some properties of the control with that `id` (any of the properties below).
- `event` is the user using a control: `kind` is `click` (button), `change` (a value was chosen,
  or a slider let go), `input` (a slider with `live`, while it moves, at most 20 a second; a text
  field, as it is typed, after a short pause) or `submit` (Return in a text field).
- The values the user sets are kept by rustyfiles: a slider moves at once, without waiting for the
  program. The program only answers with what follows from them.
- A program can run work and show it in Status Center:
  `{"type":"task","id":"save-1","title":"Saving 3 copies"}` starts a card,
  `{"type":"task","id":"save-1","done":1,"total":3}` moves it, and
  `{"type":"task","id":"save-1","end":"ok"}` (or `"error"` with a `"message"`, or `"cancelled"`)
  ends it. Stopping the card sends `{"type":"event","id":"save-1","kind":"cancel"}`.
  `{"type":"created","path":"…"}` selects a file it made once the folder is listed again.

**The controls.** Every control may have `id` (needed for events and updates), `enabled`
(default true) and `tooltip`.

| `type` | Properties | Events |
| --- | --- | --- |
| `column`, `row` | `children`, `spacing` (8). In a row, a control can have `width` (points) or `flex` (its share of the room left). | |
| `spacer` | `size`; without it, in a row, it takes the room left (push a button to the right) | |
| `divider` | | |
| `text` | `text`, `style` (`heading`, `title`, `secondary`, `caption`), `tone` (`ok`, `warning`, `error`) | |
| `keyValue` | `label`, `value`, `tone`, `help` (a ? that shows the text) | |
| `button` | `title`, `style` (`primary`) | `click` |
| `slider` | `label`, `min`, `max`, `step`, `value`, `format` (`"{value} %"`, shown beside the label), `live` | `input` while it moves (with `live`), `change` when let go |
| `stepper` | `label`, `min`, `max`, `step`, `value`, `format` | `change` |
| `textField` | `value`, `placeholder` | `input`, `change`, `submit` |
| `checkbox` | `title`, `value` (true/false) | `change` |
| `dropdown` | `value`, `options` `[{id,title}]` or `groups` `[{title,options}]` | `change` with the option's id |
| `segmented` | `value`, `options` `[{id,title}]` | `change` with the option's id |
| `progress` | `value` 0…1; without it, it spins | |
| `image` | `icon` (an [icon](#icons) name, `tone`) or `path` (a picture, shown as a thumbnail made off the main thread), `size`, `height` | |
| `list` | `items` `[{id,title,detail,icon}]`, `value` (the chosen id) | `change` with the row's id |

**What rustyfiles holds a panel to**, so that no package can make the window slow:

- The program starts only when the panel is shown. A panel that is hidden (folded, or another
  file selected) has its program ended after 30 seconds, unless a task of it is
  still running; shown again, it starts again and is told the context first.
- Turning the package off, removing it or quitting rustyfiles ends the program.
- At most 300 controls in a panel, and 256 KB in one line. A panel over a limit is stopped and
  says why.
- rustyfiles reads and writes the program's lines off its main thread, and draws at most once a
  frame however fast `view` lines come.
- A program that crashes takes only its own panel down: the panel shows the last lines of
  stderr and a **Start again** button.
- Pictures from `image` are made into thumbnails off the main thread, at most 512 pixels.

**The program's side.** It must answer `context` and `event` lines quickly (a `view` within 200
ms, an `update` within 50 ms), do slow work on a thread of its own and report it as a task, use no
CPU while nothing happens (wait on stdin, never poll), and end when its stdin closes. rustyfiles
ends it with `SIGTERM` when stdin closing was not enough: remove any half-written file then.
See [`hello-world/bin/hello-panel`](hello-world/bin/hello-panel) (a shell script) and
[`image-resizer`](image-resizer) (Swift).

### webPanels: a web page, for your own packages only

```json
{ "id": "selection", "title": "Web panel", "icon": "globe", "place": "details",
  "html": "panel.html", "height": 160 }
```

A web panel shows an HTML page of the package in a panel. It costs much more than a native panel
(a web view and a process of its own, some 40 MB or more), so **only a package installed from
Local packages can have one**: rustyfiles refuses to install a package with `webPanels` from this
repository's Marketplace, and this repository does not take them. Use it for a tool of your own,
or to try an idea before making it a native panel.

- `place`, `fileTypes` and `multiple` are as for `panels`; `html` is the page, inside the
  package; `height` is the panel's height until the page sets one (200).
- The page can read only the package's own folder, and cannot go to any other page.
- It is made when the panel is shown and released 30 seconds after it is hidden.
- The page has `window.rustyfiles`:
  - `onContext(fn)`: `fn({folder, selection, count, appearance})` now and on every change;
  - `run(program, args)`: runs a program of the package on the selection, as an action with
    a Status Center card (`{paths}` and `{folder}` work in `args`);
  - `setHeight(points)`: the panel's height, 40 to 800.

[`examples/web-panel`](examples/web-panel) is a complete one: put it in Local packages to try it.

### Icons

An `icon` is a [Lucide](https://lucide.dev) name, such as `list`, `image-minus` or `video`.
rustyfiles has only the icons listed in
rustyfiles' [`macos/icons.txt`](https://github.com/gelenmedya/rustyfiles/blob/main/macos/icons.txt), and draws any other name as a puzzle piece. Pick one from
that list.

### Installing, updating and removing

When the user clicks **Install** or **Update**, rustyfiles unpacks the package beside the version
in use and checks it. Only then does it switch to the new version and remove the old one, so a
failed update leaves the old version working. The install is refused when:

- `id` or `version` holds characters other than `a-z 0-9 . - _`, or starts with a dot;
- `minAppVersion` is newer than rustyfiles;
- it has `webPanels` and does not come from Local packages;
- a panel's `place` is not `sidebar` or `details`, or a web panel's `html` is not in the package;
- a `program` is missing, cannot be run, or points outside the package (an absolute path, `..`,
  or a link that leads out);
- the files are not the id and version that were listed.

An update keeps the package on or off as it was. Turning a package off hides what it adds and
ends its filter and panel programs. Uninstalling removes its files. Files that its programs made are kept.

To release a new version, raise `version`, add its notes at the top of `changes`, and put the new
folder or zip in Local packages, or publish it here (see
[Publishing](#publishing-for-the-maintainers-of-this-repository)). The user then sees **Update to x**, **What's new**, and
Settings › Marketplace (1).

### Trying a package

- Run each program on its own in Terminal first, with the arguments that rustyfiles would give
  it, and check its JSON lines and exit code.
- To keep your own rustyfiles settings out of it, start rustyfiles with
  `RF_MARKETPLACE_DIR=<an empty folder>`. It then uses `<folder>/source` and `<folder>/installed`
  instead of the ones in Application Support.
- After changing an installed package, raise its `version` (or uninstall it and install it again):
  rustyfiles runs the installed copy, not the one in Local packages.

### Before you share a package

- `id` is final, and `version` is raised for every release, with a line in `changes`.
- `description` says what the package adds and where it appears.
- Programs never overwrite the files they are given unless the user ticked a checkbox for it.
- A stopped run (`SIGTERM`) leaves no half-written files.
- Errors are a short sentence on stderr, with an exit code other than 0.
- File names with spaces, quotes and non-English letters work: `"…"` and `\` in JSON are escaped.
- The icons are in `macos/icons.txt`.
- The zip keeps the programs' execute permission.
- For a pull request here: the rules in [CONTRIBUTING.md](CONTRIBUTING.md), and `./check.sh`
  passes.

## Building the packages here

```
./build.sh                 # into ~/Library/Application Support/rustyfiles/marketplace/source
./build.sh <folder>        # or anywhere else
RF_UNIVERSAL=1 ./build.sh  # for Apple silicon and Intel
```

The script takes every folder here that has a `package.json`. A folder with a `Package.swift` is
built with SwiftPM, and the programs its manifest names are copied into `bin/`; any other folder
(such as `hello-world`) is taken as it is. The `examples` folder is not built: its packages are
for Local packages only. Each package is zipped as `<id>-<version>.zip` into the
folder. They then show up under **Available** in Settings › Marketplace in rustyfiles. When
the folder has several versions of a package, the newest is offered.

The packages with a `Tests` folder are tested with `swift test` in their folder.

## Publishing (for the maintainers of this repository)

rustyfiles lists the packages in `index.json` on the `main` branch as **Available** in
Settings › Marketplace. Each entry is a package's `package.json`, the URL of its zip and the zip's
SHA-256; rustyfiles downloads a zip only when the user clicks Install or Update, and refuses one
whose SHA-256 is not the listed one. `./release.sh` makes the entries:

```
./release.sh               # build, upload to GitHub releases, write index.json
git commit -m "…" index.json && git push
```

For every package whose version is not in `index.json` yet, it builds the package for Apple
silicon and Intel, uploads the zip to a GitHub release named `<id>-<version>`, and writes its
entry. A version already in `index.json` is left as it is, so a new version of a package needs a
higher `version` (and a line in `changes`). It needs `gh`, signed in with write access.

## Sharing your package

Open a pull request that adds your package's folder here, with its source (not only a binary),
a `description` that says what it adds and where, and a line in the table above. The rules a
package must keep to (speed, memory, what it may touch) and how they are checked are in
[CONTRIBUTING.md](CONTRIBUTING.md); `./check.sh` checks what can be checked by a script.
