# ترتيب القوائم (v4, 2026-12-26)

The contract is the order rules in `docs/PLAN-V4.md`. Phone part: worker MP writes it above this one (branch `work/v4-menus-ios`). This branch holds the TV part only.

## التلفزيون

The order lives in one file: `tv/app/src/main/java/com/favlib/tv/ui/menus/Menus.kt` (rail, places, card menu, performer menu, panel sections, settings), tested by `MenusTest`. The screens draw what is listed there.

### Rules of the remote
- A row of controls is entered with ▲ ▼ at its first item, or at the chosen one (`RowStart`). Cards are entered straight down, so the column stays.
- Back in the content of المشاهدة، الأعمال، المكتبة goes to the page's tabs (list at its top), Back again goes home. In الإعدادات it goes from the options to the categories. In a menu's second page it goes to the first page. In a player's panel it closes the panel.
- Holding OK or the menu key on any card opens the same menu.
- المشاهدة opens with the focus on the first card once it is there (not on من المواقع and ممثلاتي, where results still stream in), unless he pressed something first.

### Fixed orders
- **Rail**: الرئيسية، المشاهدة، المكتبة، الأعمال، اكتشف، المقاطع، الأخبار، الإحصائيات، الإعدادات.
- **المشاهدة, line 1** tabs: لك، كمّل، من المواقع، للمشاهدة، ممثلاتي، استديوهات، ثنائيات; then icons: بحث، صوت، حدّث, and «المزيد» (not on «لك»).
- **Line 2**, at most four: فلترة، [من المواقع: النوع]، الترتيب، ما شفته، [غيرها: جاهز, with add-ons only]; the count at the free side.
- **Line 3**, only on من المواقع، ممثلاتي، استديوهات، ثنائيات: «الكل», then faces / studios / pairs.
- **فلترة**: عروضي المحفوظة ‖ المصدر (من المواقع: الموقع والوسوم) ‖ المدة ‖ الجودة ‖ التاريخ ‖ عمرها وقت التصوير ‖ الممثلات ‖ الاستديو ‖ الوسوم; under it always: اعرض، امسح، احفظ العرض.
- **Places**: قناتك، لمحات، لحظاتي، القنوات، قوائمي، صفوفي; behind «المزيد» also منصات ممثلاتي، إعدادات المواقع.
- **Card menu**: شغّل، كل المصادر ‖ أضفه للمشاهدة، علّمه شفته، قيّمه ‖ صفحة العمل، مثل هذا، ممثلاته، الاستديو، تابع القناة، وش هذا الفيديو؟ ‖ لا تقترح لي هذا، مو هي، أخفه. What does not apply is left out. The TV has no reminders, so ذكّرني is the phone's only.
- **كل المصادر**: من ملفاتي في MEGA، ريل ديبريد والإضافات ‖ every copy on the sites ‖ دوّر له نسخة.
- **Performer menu**: افتح ملفها، شغّل قناتها ‖ أضفها للمفضلة، قيّمها ‖ ألبومها، ثبّته في صفوفي ‖ لا تقترح لي هذا.
- **Panel of both players**: التشغيل (القناة، السرعة، مؤقت النوم، الرابط التالي، تعتيم)، الصوت والترجمة، الصورة (الحجم، الألوان، الحركة والمعلومات)، لحظاتي، هذا العمل (وش هذا الفيديو؟، المصادر، معلومات). ▲ opens the section he used last.
- **Buttons of a page**: play ‖ keep ‖ rate ‖ about.

### Old place → new place

| What | Before | Now |
|---|---|---|
| المشاهدة in the rail | fifth | second |
| صفوفي، لمحات، قوائمي، قناتك، لحظاتي | chips among the filters of «لك» | places: first shelf of «لك», «المزيد» on the other tabs |
| لمحات، القنوات | chips in the third row of من المواقع | places |
| ما شفته | eighth chip of the row | line 2, always |
| جاهز في ريل ديبريد | chip | line 2 as «جاهز», only when there are add-ons |
| ريل ديبريد، المواقع، 1080 وفوق، 4K، قصير، أكثر من ساعة، آخر أسبوع، آخر شهر | chips (also in فلترة) | فلترة only: المصدر، الجودة، المدة، التاريخ |
| Saved views | chips among the filters | فلترة, first section; a view in use names the button |
| الترتيب in المشاهدة، المكتبة | each press the next order | a short list, as in الأعمال |
| الترتيب، ما شفته، جاهز inside فلترة | second place of the same thing | only in line 2 |
| اسألني كل مرة | last in فلترة | الإعدادات، المشاهدة، «اسألني من وين أشغّل» |
| Performers of ممثلاتي / من المواقع, studios, pairs | chips after the filters | line 3 with her face, «الكل» first |
| أسماء ‹her› (names searched) | chip that opened a list | فلترة of من المواقع, «أدوّر لهن بهالأسماء» |
| كاملة، مقاطع، الكل، غير مؤكدة، المحفوظة | five chips | one control in line 2, with the counts |
| الوسوم، كل المواقع (one site)، جودة عالية | chips in the third row | فلترة of من المواقع |
| ١٠ دقايق وفوق | third row, and the sites manager | الإعدادات، المواقع |
| إدارة المواقع | third row only | الإعدادات، المواقع (and the empty state when all are off) |
| ‹n› موقوف، صحة المواقع | third row, manager, settings | الإعدادات، المواقع، «صحة المواقع» |
| منصات ممثلاتي | third row | «المزيد» |
| رجّع المخفي | third row | الإعدادات، المواقع |
| Notice about add-ons | bar over every list of «لك» and «كمّل» | one line after the shelves of «لك», and الإعدادات، المشاهدة، «شروط الروابط» |
| الأعمال: nine tabs with nine numbers | one cut row | seven tabs, بانتظار تقييمي and المفضّلة behind «المزيد» at their end; the number is in line 2 |
| الأعمال: الممثلة، الاستديو، الوسم، المدة، عمرها | five chips | فلترة |
| الأعمال: مسح | chip | «امسح» in فلترة |
| المكتبة: قوائمي | among the tabs | a tool at the free side |
| المكتبة: متحركة / ثابتة | tool | الإعدادات، الشكل والرئيسية، «صور المكتبة تتحرك» |
| Card menu: شغّل أفضل مصدر | first line | «شغّل» |
| Card menu: من ريل ديبريد والإضافات، من المواقع، the copies، دوّر له نسخة | four lines | «كل المصادر» |
| Card menu on الأعمال، المكتبة، her page، القوائم، الإحصائيات، مفضلاتك، أضيفت حديثًا، للمشاهدة | none | the same menu |
| Card menu on الرئيسية، اكتشف، صفحة العمل | افتح، ثبّته، لا تقترح | the same menu |
| Card of «كمّل» on the home page, held OK | opened the work page | the menu, with «صفحة العمل» in it |
| Her page: قناتها، قلب، تثبيت after ألبومها | | قلب، قيّمها، ألبومها، قناتها، تثبيت |
| صفحة العمل: قيّمه before شفته | | أضفه للمشاهدة، علّمه شفته، قيّمه |
| صفحة العمل: المصادر والجودة | | «كل المصادر» |
| Add-on page: icon that switched the trailer off | beside the buttons | الإعدادات، المشاهدة، «الإعلان خلف صفحة العمل» |
| من المواقع for one work: a chip per site | row of 30 | one button «المواقع», each site with its answer inside |
| المشغّل: التطبيق أول / صفحة الموقع | chip there | الإعدادات، المواقع، «شغّل داخل التطبيق» |
| الأخبار: three buttons and a title | | tabs ممثلاتي، كل أخبار المجال; two icons; names under them |
| بحث المشاهدة: الإضافات، المكتبة، المواقع | | المكتبة، المواقع، الإضافات |
| Player panel: one list of about 35 lines | | five sections |
| حدّث in القنوات | «شف الجديد الحين» | «حدّث» |

**Settings** (14 sections on one page → 7 categories):

| Before | Now |
|---|---|
| التطبيق: الإصدار، تحديث لحاله | التطبيق |
| التطبيق: VPN للتطبيق | الخصوصية والقفل |
| التطبيق: الأداء والأعطال، آخر خطأ | التطبيق |
| الشكل | الشكل والرئيسية، «ألوان التطبيق» |
| الربط بالجوال | التلفزيون والجوال |
| الخصوصية والمعاينة: يطلع / ما يطلع | الخصوصية والقفل، «يطلع في شاشة التلفزيون» |
| الخصوصية والمعاينة: معاينة على البطاقات | المشاهدة |
| التخزين السحابي | المشاهدة |
| المواقع | المواقع |
| الرئيسية والاقتراحات: صفوفي، ما تبغاه يُقترح، الرئيسية تتبع الوقت | الشكل والرئيسية |
| شاشة التوقف (all of it) | الشكل والرئيسية |
| الأداء | التطبيق، «مستوى المؤثرات» (memory in its line) |
| المكتبة (facts) | التلفزيون والجوال، «اللي وصل من جوالك» |
| المشاهدة (facts) | المشاهدة، «شروط الروابط» |
| حد سجل المشاهدة | المشاهدة |
| قفل التطبيق | الخصوصية والقفل |
| only in the players' panel: صوت الليل، نفس علو الصوت، بداية هادية، حركة ناعمة، ألوان الفيديو، حجم الصورة، معلومات التشغيل | there as before, and الصوت والصورة |

### Presses for ten frequent things

Counted from the page as it opens (the rail for the first), OK included.

| | Before | Now |
|---|---|---|
| Open المشاهدة from the first button of the home page | 6 | 3 |
| Play the first suggestion of «لك» | 3 | 1 |
| Open قناتك from المشاهدة | 7 | 2 |
| Open لحظاتي from المشاهدة | 8 | 4 |
| Only what he has not seen, in «لك» | 9 | 5 |
| One performer in من المواقع (the first face) | 4 | 4 |
| Open the rating of a work from its card in المشاهدة | 12 | 6 |
| Mark a work in الأعمال as seen (from its card) | 5, and Back | 5, stays in the list |
| Speed 1.5 in the main player | 8 or more, by the number of sound tracks and moments | 5 |
| Open إدارة المواقع, from الإعدادات | not there | 4 |

Longer than before: «كمّل» after opening on «لك» (5 → 6, the focus starts lower; the shelf on the home page is unchanged), the search icon (8 → 9), a saved view (now inside فلترة), the photos of المكتبة standing still (now in الإعدادات).
