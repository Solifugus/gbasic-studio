# share/ — the desktop files Studio ships

An application that draws a window is expected to have a name, an icon and a
desktop entry, and Studio had none of the three: `set_icon_name` was never
called, so every window carried the toolkit's fallback, and nothing in the
repository told a desktop environment what Studio was.

```
share/applications/org.gbasic.Studio.desktop   the desktop entry
share/icons/hicolor/<size>/apps/org.gbasic.Studio.png   the icon, 16 … 256
share/icons/toolbar/*.svg                      the Qt toolbar's icons for the DARK theme
share/icons/controls/down.svg                  a drop-down's arrow, for the DARK theme
share/icons/controls/check.svg                 a check box's tick, for the DARK theme
share/icons/*/*-light.svg                      the same art dark-stroked, for the PRINT theme
share/icons/controls/close-light.svg, float-light.svg   a dock's buttons, for the PRINT theme
share/fonts/                                   the fonts a `./studio shoot` figure is drawn in
share/org.kde.syntax-highlighting/themes/studio-print.theme   the PRINT editor's syntax colours
share/org.kde.syntax-highlighting/themes/studio-dark.theme    the DARK editor's syntax colours
share/art/beaver-head.png, beaver-portrait.png   Byte Beaver: the header row's mark, the welcome page and About
share/art/*-gray.png                           the same, gray, for the PRINT theme
share/licenses/<spdx-id>.txt                   the licence texts New Project can write
share/templates/project.templates              the boilerplate New Project renders
share/templates/sql.templates                  the statements the SQL builders write
```

Not everything here is a desktop file. `licenses/` and `templates/` are DATA
the application reads: Studio does not author a licence, it copies one of these
and fills in the year and the author. Its own README records where each text came from, so
a reader can check the provenance rather than take it on trust. The directory
is found through `GBASIC_STUDIO_SHARE`, which `./studio` exports for the same
reason it exports `GBASIC_STUDIO_VIEWERS` — an installed copy keeps `share/`
somewhere else, and Studio's own working directory is never the answer.

`templates/` is the same idea one step further: the `main.bas`, `README.md`
and `.gitignore` New Project writes are DECLARED here rather than written out
in gBASIC, with `{{project}}` holes that `studio_templates` fills. They are
read and never run — there are no expressions, no conditionals and no loops in
a template, because a file somebody can drop into a templates directory must
not be able to execute anything. That is the same line `viewers/` holds, and
`templates_declarative` greps for it.

The licence texts keep their own `[year]` / `[fullname]` markers and are NOT
converted to `{{...}}`. Those markers are upstream's convention — it is how
choosealicense.com ships them — and `licenses/README.md` exists to say that
each text is verbatim. Reformatting them would be editing the provenance to
suit our placeholder syntax.

The name is the application id, `org.gbasic.Studio`, so the entry and the icon
agree without anyone having to keep two spellings in step.

(The GTK window shipped a gutter error icon here too, because a
`GtkSource.MarkAttributes` drew from an icon NAME and neither freedesktop name
resolved on every theme. The Qt editor's margin draws its own marks, so that
file went with GTK.)

The application icon is the gBASIC mascot from `~/development/gbasic/docs/assets/mascot.png`,
squared to the beaver and resampled to each hicolor size. It is a raster and not
an SVG because the mascot is a raster; a real release should draw a vector
version, since 16px of a 1629px illustration is a smudge no downsampler can save.

**How a desktop finds it.** `./studio` prepends this directory to
`XDG_DATA_DIRS`, where desktop environments look for entries and icon themes.
Installed the ordinary way — these two trees copied into `/usr/local/share` or
`~/.local/share` — the same name resolves with nothing set at all.

## The Qt toolbar's dark icons

`icons/toolbar/` holds five SVGs — `save`, `reload`, `open-folder`,
`new-file`, `new-folder` — drawn in a light stroke for Studio's dark theme.

**They exist because a stylesheet cannot recolour a style's own icon.** The
toolbar's declared icons are `SP_` standard pixmaps, Qt's own 81, which are
the only source that works on a machine with no desktop icon theme installed
— and this one has none. Qt's style draws them **from the palette**, and
`qt.theme` sets a stylesheet, which does not move the palette. On a dark strip
they were dark glyphs on dark: measured invisible, while `qt.has_icon` went on
answering true for every one of them.

**SVG rather than PNG**, for two reasons. Qt ships an icon-engine plugin for
it (`libqsvgicon.so`), so a QIcon re-renders at whatever size it is asked for
— where the 24px bitmaps these replaced were resampled and soft at 200%
scaling, and the conventional fix is `@2x` variants, which is two files per
icon and a naming rule. And **an SVG is its own provenance**: it is text, it
diffs, and a reader can see what the shape is without running a generator.
That is the same argument that keeps `templates/` declarative. Apache-2.0 with
the rest of Studio, like everything else here that Studio authored — as
opposed to `licenses/`, which is verbatim upstream text with its own README.

**24x24 viewBox, 2px stroke, `#d6d6d6`** (`studio_style.dark_fg()`), with the
two "new" icons carrying a `#4a9eff` plus (`accent_color`). Keeping the stroke
weight identical across the five is what makes them look like a set.

**Studio falls back to labels if they cannot be used.** Two different failures,
both handled: `qt.set` refuses a path that is not there, so `studio_style`
checks the directory first; and it refuses a file **Qt cannot read**, which a
build without the SVG plugin would make of all five — that one cannot be
answered from the filesystem, so `app/studio.bas`'s `qt_apply_toolbar`
catches the refusal and switches the toolbar to text. Both paths are exercised:
a corrupt `save.svg` and a missing `share/` each produce a toolbar of words and
a line on stderr, not a window that will not open.

## The print theme's icons

Every `*-light.svg` is its dark-theme counterpart with the stroke changed to
`#3c3c3c` and the blue plus made the same gray — no other edit — so a print
figure's toolbar is gray only and drawn by Studio rather than by whichever Qt
style is installed. The dock's close and float buttons have no dark-theme
counterpart: the dark sheet leaves them to the platform, and the print sheet
replaces them because the Fusion style tints them warm, which `shoot_run`'s
gray check caught.

## The fonts

`fonts/` holds Noto Sans and DejaVu Sans Mono, unmodified, with their licences
and a `fonts.conf` that lists that directory and nothing else. `./studio shoot`
sets `FONTCONFIG_FILE` to it, so a figure is drawn in the same faces on every
machine. The ordinary window does not use them. See `fonts/README.md` for
where the files came from and their checksums.

`fonts.conf` also turns subpixel antialiasing off, so letters have gray edges
and not coloured ones. It must stay valid XML: fontconfig drops a file it
cannot parse, without failing, and uses the host's configuration instead.
`./studio shoot` checks that the only fonts fontconfig sees are these and
refuses otherwise. Note that an XML comment may not contain two hyphens in a
row.

## The print editor's theme

`org.kde.syntax-highlighting/themes/studio-print.theme` is a KSyntaxHighlighting
theme, written for Studio, all grays: keywords bold black, strings `#454545`,
comments italic `#6e6e6e`, numbers and operators black. KDE's own "Printing"
theme is not gray, since its strings are red. It is found because the launcher puts
`share/` on `XDG_DATA_DIRS`, which KSyntaxHighlighting searches.

## The dark theme's colours

Studio's Dark (2026-12-08) takes its colours from Byte Beaver, gBASIC's
mascot, as drawn on gBASIC's README banner and the books' covers: navy-slate
grounds (`#0d2334`, `#081a28`), teal-slate controls (`#143349`), a teal
selection (`#1e6b7f`), cream text (`#e4dccb`, the art's ledger pages) and
an amber accent (`#e0a050`, its connection dots). The palette is
`studio_style.dark_palette()`. `org.kde.syntax-highlighting/themes/studio-dark.theme`
is the editor's half, written for Studio in the same colours: keywords bold
amber, built-ins and types teal, calls pale cyan, strings cream-gold,
numbers copper, comments italic slate. The colours were sampled from the
art; the art itself (made with ChatGPT, prompted by Matthew C. Tedder, per
gbasic-books/art/README.md) is not shipped here.

## Byte Beaver (`art/`)

gBASIC's mascot, as Studio shows it: `beaver-head.png` (44 x 36, the
header row beside the name) and `beaver-portrait.png` (172 x 220, the
welcome page and Help > About), each with a `-gray` copy for the print
theme, since a book figure is black ink. Both are cut and scaled from
`gbasic-books/art/byte-beaver-portrait.png` (the head cropped at 430,80 to
890,455; the portrait at its art's bounds), with PIL's Lanczos filter; the
gray copies are the luminance with the same alpha. That source was made
with ChatGPT, prompted by Matthew C. Tedder, on 2026-09-27 (its README in
gbasic-books records it), and is the same character as gBASIC's own README
banner. A picture is shown at its pixel size (gBASIC's `picture` part), so
these are made at the size they are drawn.

**Not under the Apache License.** The artwork is copyright Matthew C.
Tedder, all rights reserved, and the mascot and the project's names are
covered by `TRADEMARKS.md` (see `NOTICE`). The rest of `share/` is
Studio's, under Studio's licence, except `licenses/` (data, each text
under its own terms).
