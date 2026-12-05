# rustyfiles packages

Packages for the [Marketplace](https://github.com/gelenmedya/rustyfiles) in rustyfiles for macOS.
They are not part of rustyfiles: rustyfiles has the Marketplace, and these are packages a user
can add, the way a community marketplace would offer them.

How a package is made, what it can and cannot do, and the protocols its programs speak are in
rustyfiles' `marketplace/DEVELOPING.md`.

## Building and adding them

```
./build.sh                 # into ~/Library/Application Support/rustyfiles/marketplace/source
./build.sh <folder>        # or anywhere else
RF_UNIVERSAL=1 ./build.sh  # for Apple silicon and Intel
```

The script builds every folder here that has a `package.json` and a `Package.swift`, and zips
each one as `<id>-<version>.zip` into the folder. Then click **Look again** in
Settings › Marketplace in rustyfiles, and **Install**. When the folder has several versions of a
package, the newest is offered.

| Package | What it adds |
| --- | --- |
| `finder-quick-actions` | The picture Quick Actions macOS keeps for Finder: Create PDF, Convert Image (PNG, JPEG, HEIC), Remove Background |
| `extension-filter` | A **Types** dropdown in the command bar that keeps the extensions you tick, grouped by kind: Images ▸ All, JPG, PNG; HTML |
| `video-encoder` | An **Encode video** section in the details pane: ready-made settings for social media, Facebook, Instagram, TikTok, YouTube, LinkedIn and X, and formats (H.264, HEVC, 720p, ProRes, M4A, GIF) |
| `image-converter` | A **Convert image** section in the details pane: ready-made sizes for social media, Facebook, Instagram, LinkedIn, X and YouTube, for the web and mail, and formats (JPEG, PNG, HEIC, AVIF) |
| `mesh-repair` | **3D Mesh repair**: a **Mesh check** section for one STL or 3MF file that lists what is wrong with the mesh, and **Fix issues**, which saves a repaired copy |

## The packages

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

The packages with a `Tests` folder are tested with `swift test` in their folder.
