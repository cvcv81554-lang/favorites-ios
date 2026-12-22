# Stage 2 design — APPROVED by the owner 2026-12-22 01:58

Decisions: whole plan approved. The iPhone watch section may take the shared wine colours ONLY (via Theme values); no other
change to Watch*/Sites* files. TV rail: «اكتشف» moves above «المشاهدة». Nothing is removed. Starts after stage 1 merges.
Shots: /home/claude/design/{s2tv,s2ios,s2ios-old,s2sheets}

## Tokens (same names both apps; TV values are the base)
bg 140A0F, surface 22131A, surface2 2E1B24, line white 12%, text F4EEF0, muted A89BA1, accent D4AF6A (iPhone keeps its 5 accent
choices), wine 5A1A2A (selected only), rose E0607E (favourite), ok 5BBF8A (seen/ready).
Type iPhone pt 32/20/15/13/12; TV sp 34/24/17/16/14. Spacing 4 8 12 16 24 32 48; edge 16 iPhone, 48 TV. Radii 8/12/20/full.
Cards: performer 2:3, work 16:9, text below the image (none over photos except the hero). Max two badges per image, black 70%:
duration bottom-left, rating bottom-right, status top-right, heart top-left. Chips idle surface+muted, selected wine+gold, TV
focus solid gold+black. One primary button per screen; TV unfocused primary = surface2 + gold outline/text. States: skeleton,
empty (reason + one action), error (reason + retry), offline/stale line. No glows, no emoji icons.

## iPhone sections (ids, routes, pins, search unchanged; tabs stay; «أقسام» sheet in each content tab)
المكتبة: young countries cohorts career worldmap | rating top compare bracket pairs | gallery
الأعمال: fresh calendar missed missing debuts | series movies studios studioMonth directors tags | journal
اكتشف: taste intel journey news | sources faces | guess dreams race
المزيد: watch reels social stash network srchealth | stats recap records | tvsync autobackup import export rollback |
        privacy appearance notify keys | find tools review health diag
Also catalogue (kept in «الأدوات» too): duel, tiers, quick session, lists, smart lists, wish list, random pick, work lists,
evening mood, achievements, on this day, duplicates, completeness, «المحذوفات وفحص الصور», «خصّص الشريط السفلي».

## TV rail (9 items, 44 dp each, 518 dp total)
الرئيسية المكتبة الأعمال اكتشف المشاهدة المقاطع الأخبار الإحصائيات الإعدادات

## Changes
TV cheap: cloud button inside a card (SettingsScreen:170, PerformerScreen:189), rail height, primary button, scrolling tabs with a
cut-off cue, two-line titles. TV large: watch header two rows + dismissible add-ons notice, Home hero full-height photo column,
performer page uses its empty area for facts and latest work.
iPhone cheap: dark launch colour, catalogue the tools, regroup More without duplicate rows, Home hero ~42% then «يومك» then first
shelf (keep all 20 blocks), Discover candidates first, Works list first. iPhone large: token/card migration, «أقسام» sheets,
performer page one facts block (merge duplicates only).
Unify: iPhone PosterCard/MiniPerformer/PerformerCard; WorkCard/MovieTile; shelf headers; Chip/ConfidenceBadge/ConfidenceChip;
EmptyStateView/SocialEmptyState. TV WorkCard/WideWorkCard/WatchCard/BrowseCard/HitCard; Badge/CardBadge/Pill/InfoChip; headers; empties.

## Work packages
0 CI shots (fix Home swipe in the UI test, capture every tab) · 1 iPhone Theme/DesignKit/Components/project.yml · 2 iPhone
AppSections/MoreView/Experience/ToolsViews · 3 RootView/HomeToday · 4 LibraryView/PerformerView/ContentViews · 5 WorksView/
DiscoverView/NewsView · 6 TV Theme/Cards/CardParts/FavTvApp · 7 TV ui/screens · 8 TV ui/watch + SitesScreen. Start 0, 2, 6.
