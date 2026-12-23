# The look, version 3 (owner asked 2026-12-23: «تشتغل على جماليات التطبيق في النسختين وتحسن مظهره بالكامل وكل الاقسام»)

Targets to look at: `docs/design-v3/tv1.jpg` (home), `tv2.jpg` (performer), `tv3.jpg` (watch), `phone.jpg` (home, performer, works, statistics).
Replaces docs/DESIGN.md where they differ. Nothing is removed: every section, button and setting of today stays reachable in the same number of steps or fewer.

## The idea: «الستارة»
The picture is the interface. On every page that has a subject, its photo fills the free side (TV) or the top (phone) edge to edge and fades into the page. Everything else is quiet: words and
pictures directly on the background, no boxes around them. What was a grid of brown cards becomes type, pictures and space.

## Rules
1. **No box without a reason.** A filled surface only for: forms and settings groups, dialogs and panels, notices, a control that needs a field. Not for: a work, a performer, a number, a section, a paragraph, a chart.
   No borders, no gradients as decoration, no glow, no shadow except the text shadow on pictures and the focused card's lift.
2. **Type carries the hierarchy.** Alexandria SemiBold for names, page and section titles and numbers that are the point; IBM Plex Sans Arabic for everything else. Per screen: one large thing, sections at one size,
   the rest small and calm. Latin names are set left-to-right and aligned to the reading side. Numbers are Latin digits, tabular in lists. Nothing below 12 pt (phone) / 14 sp (TV).
3. **One accent, rarely.** `gold` marks: what is chosen (the line under a tab), stars, progress, one number per screen. Not icons, not section titles, not borders, not every link. `rose` only the heart, `ok` only seen/ready.
4. **One primary button** per screen: light with dark text (phone), on the TV light = has the focus, and the primary one carries the accent until then. Verb first: «شغّل أعمالها», «قيّمها».
5. **Tabs and filters are words** with a line under the chosen one (`Chip` / `FavChip`). A control that opens something is a quiet pill (`MenuChip`, `LinkChip`, `FavButton`). At most one row of tabs and one row of filters above a
   list; what doesn't fit goes into «فلترة».
6. **Lines of facts** are separated by space or «،», never by dots («·») or dashes. At most three facts in a line. Facts with numbers become a strip: number large, label small under it (`StatTile`), 3–5 in a row, no boxes.
7. **Shelves differ by what they are**: continue = wide with progress; people = portraits; a ranking = large numerals beside round photos; one pick of the day = one large picture with its title on it; photos = tight mosaic. Never three
   identical shelves in a row on a page.
8. **Sections are generous**: 28–36 between sections on the phone, 26–34 dp on the TV, tight inside a section. Everything starts on the same edge (20 pt phone, 48 dp free side / rail + 24 on the TV).
9. **States**: loading = quiet still placeholders in the final shape; empty = one icon in muted, one title, one sentence what to do, one button; error = what happened + retry. No spinner alone on an empty page.
10. **Copy**: simple Gulf Arabic, short, no «—» chains, no all-in-one sentences with three topics, buttons say what happens.
11. **Motion** only answers him: focus lift, tab line sliding, picture cross-fading when the subject changes, sheets. Nothing moves by itself except the home picture. Reduce Motion / the lower performance levels switch it off.
12. **Contrast**: text on a picture only over the fade; body text ≥ 4.5:1 in every palette. Touch targets ≥ 44 pt. RTL everywhere, chevrons point the reading way.

## Tokens
Palettes (same ids in both apps; keys `palette`): wine 13070D/210E17/331722, black, night, emerald, picture («يتغير مع الصورة»: the page takes the hue of its main picture; TV `FavLook.picture`, phone: tint of the page).
Never write a colour in a screen: `Theme.*` / `Fav.*`. Radius: pictures 10 (phone) / 12 dp (TV), panels 16–20, controls full. Spacing 4 8 12 16 24 32 48.
Phone type: display 40–46 (name over her photo), 32–34 page, 20 section, 15 body, 13 note, 12 small. TV: `FavType.hero` 50, `pageTitle` 30, `section` 20, `number` 28, `cardTitle` 16, `meta` 15, `badge` 14.

## Building blocks (done by the lead, use them)
TV: `StagePicture(ref, HERO | PORTRAIT | MOOD)` puts the page's picture behind everything (the page itself has no background; the shell draws it), `PictureCard` / `MediaCard` / `PerformerCard` / `WorkCard` (no box, light ring with focus; the
card keeps `Dims.ring` around the picture, so rows start at `padH - Dims.ring`), `FavChip` = tab, `FavButton` = pill, `FavCard` = a pressable panel (few places), `PictureText`, `SectionHeader`, `Shelf`, `EmptyState`.
Phone: `Theme.display(size)`, `Chip`, `MenuChip`, `LinkChip`, `PrimaryLabel`, `CardImage`, `PerformerTile`, `WorkCard`, `WorkRow`, `StatTile`, `SectionHeader`, `Shelf`, `Card` (forms and notices only), `EmptyStateView`, `Palette`, `LookStamp`.

## Screens
TV home: the star of the day / the focused card's picture as HERO; name, stars, three facts, one sentence why, buttons; then «كمّل», then the rows; the picture follows the focused card in rows that have one, slowly.
TV performer: PORTRAIT on the free side for the whole page; name, stars + heart, number strip, buttons, tabs («أعمالها» «من المواقع» «صورها» «اللي اشتغلت معهم») with their row; no small photo card.
TV work: HERO; title, studio and date, stars, buttons, performers as portraits, more of them below. TV library / works / watch / sites / search: tabs line, filters line, grid without boxes over MOOD of the focused card.
TV discover, news (list with a reading pane, no boxes), statistics (large numbers and bars on the page), clips, settings (groups at the left of a list of sections, or one calm column), welcome, lock, VPN, health, diagnostics, dialogs, players' bars and panels.
Phone home: photo under the status bar to ~58 % of the height, name and buttons on its fade, then «كمّل», «يومك» as one calm sentence with links, then shelves by rule 7. Performer: photo, name, stars + heart, strip, primary + «قيّمها», tabs
(«أعمالها» «صورها» «مسيرتها» «عنها» «حساباتها»), all facts under «عنها» as a plain two-column list. Works: tabs line, one large newest for a favourite, rows with a real picture. Library: tabs line, two or three columns, pictures close together.
Discover: one candidate large (swipe), then shelves. Watch: as TV. More: search, last opened, groups; icons in muted, no accent. Statistics, recap, records, rating studio, lists, tools, all sections of the catalogue: same rules.
