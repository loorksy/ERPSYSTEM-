# توجيه العمل على LorkERP (تطبيق الهاتف)

تطبيق Flutter (Android) منفصل عن «المدقق» (`loorksy/ERPapk`):

- **المعرّف:** `cloud.lork.erp`، والحزمة `lork_erp`.
- **التخزين:** لا Backend. كل البيانات في SQLite على الهاتف، قاعدة لكل مساحة عمل (`lork_erp.db` للرئيسية).
- **Google:** Google Sheets وDrive يُستدعيان من الهاتف مباشرة.

ابدأ بـ[README](README.md) ثم [المحاسبة](docs/ACCOUNTING.md).

## قرار المالك (2026-11-23)

- تطبيق ERP كامل: نفس «المدقق» مع باقي أقسام نظام الويب.
- **بلا** الذكاء الاصطناعي ووكيل واتساب.
- إصلاح أخطاء وتناقضات المحاسبة ليصبح نظامًا محاسبيًا متكاملًا.

اختيارات المالك:

- البيانات على الهاتف مع نسخ احتياطي.
- قيد مزدوج بشجرة حسابات.
- نظام جديد يبدأ بأرصدة افتتاحية، بلا نقل من الويب.
- الكود في `mobile-erp/` داخل `loorksy/ERPSYSTEM-`.

التسليم على مراحل (`docs/ACCOUNTING.md`): المرحلة 1 في 0.1.0، والمراحل الأربع في 1.0.0.

## قواعد المحاسبة (`lib/accounting/`)

- **لا تكتب في `acc_*` إلا عبر `Ledger.post` / `Ledger.reverse`.** لا تعديل ولا حذف لقيد مسجّل؛ الإلغاء قيد عكسي.
- **كل عملية جديدة دالة في `Books`** (أو صنف مشابه فوق `Ledger`) تنتج قيدًا واحدًا متوازنًا. لا جداول أرصدة موازية ولا «صندوق ربح».
- **المبالغ `int` بالسنتات.** الإدخال بـ`parseCents`، والعرض بـ`formatCents` / `Money`.
- **ابحث عن الحسابات بالدور (`Roles`، `byRole`، `childrenOfRole`)، لا بالاسم أو الرمز.** الاسم يغيّره المستخدم.
- **حساب جديد في الشجرة الافتراضية:** أضفه إلى `defaultChart` برمز جديد. `ensureSeeded` يضيفه للمساحات الموجودة. لا تغيّر رموز أو أدوار الموجود.
- **التقارير** تُحسب من `balances` / `statement` / `tree` فقط. اللوحة والتقارير يجب أن تبقى متطابقة.
- **بعد أي كتابة من الواجهة** استدعِ `AppServices.booksChanged()` (أو استعمل `runPosting`) لتُحدَّث الشاشات.
- **المخطط 6:** جداول `acc_accounts` و`acc_entries` و`acc_lines` في قاعدة مساحة العمل نفسها (`Ledger.createTables`). أي تغيير في المخطط يرفع `AppDatabase.schemaVersion` مع `onUpgrade`، واختبار ترقية في `test/accounting/upgrade_test.dart`. المخطط الحالي 9.

## الأقسام فوق الدفتر (المراحل 2–4)

- **`parties.dart`:** لكل طرف حساب جارٍ تحت مجموعة نوعه (`PartyKind.groupRole`)، وبياناته في `acc_parties`. الرصيد الموجب «لنا» والسالب «علينا». كل عملية تأخذ حسابًا مقابلًا صريحًا؛ لا تضف عملية تغيّر رصيد طرف بلا طرف آخر.
- **المعتمد (قرار المالك 2026-11-23، 1.0.1):** «لنا» و«علينا» منفصلان كما في الويب، ولا يتقاصّان وحدهما.
  - الحسابان: «لنا» `Party.account` تحت `accreditations`، و«علينا» `Party.payable` تحت `accreditations_payable`، مربوطان بـ`payable_account_id`.
  - أي عملية تُدخل مبلغًا للمعتمد وعليه «لنا» تطلب `offset`: خصم كامل، أو مخصص، أو تأجيل = 0. `null` = لم يختر، فتُرفض العملية.
  - استعمل `_credit` و`_debit` في `Parties`. ما يُستحق لطرف يُقيَّد على `Parties.owedAccount` / `owedAccountId`، لا على حساب «لنا».
  - لا تُرجع التقاصّ التلقائي للمعتمد.
- **`trading.dart`:**
  - الأصناف حسابات تحت `inventory`، والكمية في `acc_stock_moves` بالأجزاء من الألف (`qtyScale`) مع `entry_id`.
  - الكمية المتوفرة = حركات القيود غير الملغاة.
  - القيد وحركته في `ledger.transaction` واحدة.
  - `reverseGuards` يمنع إلغاء شراء بيع منه.
- **`cycle_posting.dart`:** كل جزء من الدورة له `ref` = `cycle:<id>:<part>`، وإعادة الترحيل تلغي الحي ثم تسجّل. الأرقام من الكاش أو من صفوف الدورة (دورات الملفات).
- **`services/pdf_reports.dart`:**
  - خط Tajawal من الأصول، والتواريخ داخل النص العربي بأسماء الأشهر (`PdfReports.d`).
  - أضف زر PDF لشاشة جديدة عبر `BooksPage.actions` و`PdfButton`.
- **المخطط 7:** `meta` في `acc_entries` (JSON لتفاصيل العملية: نسب، أسعار، كميات). يُقرأ في `JournalEntry.meta`.
- **الميزانية:** تنقل أرصدة الأطراف المعاكسة لجهة مجموعتها (`Reports._strip`). أي مجموعة أطراف جديدة تُضاف إلى `Roles.partyGroups`.

## الإصدار 1.1 (المخطط 9، `docs/ACCOUNTING.md` ← «الإصدار 1.1»)

- **الصناديق بعملة أخرى:** كل سطر على صندوق في `ledger.foreignFunds()` يحمل `fxAmount`، وإلا يرفضه `Ledger.post`. احسب جهة الصندوق بـ`books.fundSide` (القبض بسعر، والصرف بمتوسط التكلفة)، ولا تكتب سطر صندوق بنفسك.
  - العمليات التي لا تأخذ مبلغًا بعملة الصندوق تختار صناديق عملة الدفاتر فقط: `pickFund` بلا `foreign`، و`books.baseFunds()`.
- **القفل والإقفال:**
  - `_post` يرفض أي تاريخ ≤ `lockedUntil()`.
  - قيود `EntryKind.closing` خارج قائمة الدخل (`Reports._closing`).
  - إلغاء قيد إقفال يُسجَّل بتاريخه وبنوعه.
- **المؤجل:** `acc_deferred_lines` تفصيل لحساب `deferred_salaries`.
  - غيّر الأسطر عبر `Deferred` فقط (`rebuild`، `deduct`، `addToMember`، `merge`)، ثم `sync()` يسجّل الفرق مقابل المعتمد الرئيسي.
  - ما يُكتب في الحساب مع السطر في القيد نفسه (المكافأة) لا يحتاج `sync`.
  - `rebuild` يحترم ما أُخذ أو دُمج من الدورة (`acc_member_events`). لا تحذف الأحداث.
- **التقارير:** كل تقرير جديد `ReportDoc` في `ReportCenter` أو `ReportDocs`. يُعرض بـ`ExportButton` في رأس الصفحة، أو بـ`exportReport` / `previewReport`. لا ترسم PDF في الشاشة نفسها.
  - **لا يخرج تقرير دون معاينة** (طلب المالك، 1.1.1): كل حفظ أو إرسال يمر بصفحة `ReportPreviewPage`. لا تستدعِ `saveFile` أو المشاركة مباشرة لتقرير.
  - **في PDF** لا تفرض `TextDirection.ltr` على نص قد يكون عربيًا. استعمل `textDirectionOf`: العربي من اليسار يُطبع مقلوبًا ويفسد تشكيل الخط في بقية المستند.
  - **خط PDF** هو `assets/fonts/pdf/TajawalLorkPDF-*` لا Tajawal الأصلي، وإلا تختفي مسافات بين كلمات عربية. إن تغيّر Tajawal أعد توليده بـ`python3 tool/make_pdf_fonts.py`.
- **قفل التطبيق** (`AppHost.lock`، `services/app_lock.dart`):
  - الإعدادات في `kv` السجل لكل التطبيق، والرمز تجزئة مملّحة فقط.
  - `LockGate` في `MaterialApp.builder` بـ`Overlay` خاص.
  - `MainActivity` يبقى `FlutterFragmentActivity` بثيمات AppCompat، لأن البصمة (`local_auth`) تحتاجه.
- **متحكمات النصوص في الأوراق:** لا تستدعِ `dispose()` بعد `await showAppSheet(...)` مباشرة، فالورقة ما زالت تُغلق وحقولها تستمع. استعمل `disposeLater([...])`، أو اجعل الورقة `StatefulWidget` تملك متحكماتها.

## الواجهة

- **التبويبات** (`AppTabs` في `shell.dart`): الرئيسية، العمليات، الدورات (تدقيق الرواتب)، التقارير، المزيد.
  - العمليات والتقارير والمزيد صفحات فهرس (`HubPage`). الرئيسية فيها «صادر / وارد» (`showQuickActions`). صفحاتها تُفتح داخل التبويب بـ`openPage`، و`ScreenHeader` يُظهر «→» عندما يمكن الرجوع.
  - `AppTabs.settings` ليس تبويبًا: يفتح الإعدادات فوق «المزيد».
- **صفحات المحاسبة** في `lib/ui/books/`:
  - `parties_pages`، `debts_page`، `trading_pages`، `members_page`، `cycle_posting_page`، `deferred_page`، `closing_page`، `funds_page`، `reports_pages` (ومركز التقارير). الإطار `BooksPage`: تحميل، سحب للتحديث، وإعادة تحميل عند تغيّر `booksRevision`.
  - المكونات في `books_kit.dart`: `Money`، `AmountField`، `PickerValue`، `DateValue`، `pickAccount`، `pickFund`، `FxFields`، `EntryRow`، `showEntrySheet` (مع طباعة السند)، `HubRow`، `ExportButton`، `disposeLater`.
- **التصميم** نفسه تصميم «المدقق» (`docs/design/almudaqqiq-redesign.html`، `Ds`/`Tw`، `ui_kit.dart`):
  - الألوان عبر `Tw.*` فقط.
  - الشرح خلف «؟» واحدة لكل شاشة (`HelpItem`).
  - الحقول داخل الأوراق بخلفية `Tw.surface2`.

## تدقيق الرواتب

`lib/erp/`، و`lib/services/` (عدا `backup_service.dart`)، وشاشات الدورات والتسويات والفرز والاستعلام: نسخة من «المدقق» 3.4.1. تنطبق عليها قواعد `AGENTS.md` في `loorksy/ERPapk`:

- مطابقة محرك ERP.
- مهام الخلفية القابلة للاستئناف.
- `putBlob` للبيانات الكبيرة.
- الدورة «بدون جدول الإدارة».
- مصطلح «الدورة المالية».

أصلح الخطأ في التطبيقين إن وُجد فيهما.

## النسخ الاحتياطي (`services/backup_service.dart`)

- **الصيغة:** ملف `.lorkerp`، وهو JSON مضغوط gzip فيه كل جداول قاعدة المساحة (`format: lorkerp-backup`، مع `schema`).
- **الاستعادة** تستبدل كل الجداول في معاملة واحدة (`defer_foreign_keys`). تُرفض أثناء تدقيق قيد التنفيذ، أو لنسخة من مخطط أحدث. بعدها `AppHost.reloadActive()`.
- **Drive:**
  - النطاق `drive.file` (الملفات التي ينشئها التطبيق فقط)، ومجلد «LorkERP».
  - كل نسخة تحمل `appProperties`: `lorkerp=backup` و`book` (معرّف ثابت للدفاتر في `kv`).
  - يُحتفظ بآخر 20 نسخة لكل دفاتر.
  - النسخ اليومي التلقائي عند فتح التطبيق (`autoBackupIfDue`).
- **عند إضافة جدول جديد** لا حاجة لتعديل النسخ: يُنسخ كل جدول تلقائيًا.

## التوقيع وGoogle

- **مفتاح التوقيع** `android/app/lork-erp-release.jks` و`android/key.properties` **خارج Git** (`.gitignore`).
  - لا تضعهما في المستودع.
  - فقدانهما يعني أن التحديثات لن تُثبَّت فوق النسخة الموجودة.
  - بصمة المفتاح الحالي SHA-1: `04:9C:EC:53:E1:17:51:FF:44:0C:BC:7B:9E:0F:27:23:15:BD:AB:3E`.
  - لا تستعمل مفتاح «المدقق» المكشوف.
- **Google Sign-In** يحتاج عميل OAuth من نوع Android في مشروع Google Cloud، بالحزمة `cloud.lork.erp` وبصمة SHA-1 أعلاه.
  - بدونه يعمل التطبيق كله ما عدا Google: التدقيق من ملفات Excel/CSV، والنسخ إلى ملف.
- **الاختبارات:** `flutter test` (ledger، backup، وكل اختبارات «المدقق») و`flutter analyze` قبل أي دفع.
- **الفرع:** راجع حالة GitHub قبل الدفع. لا force-push. لا دفع إلى main إلا بطلب صريح من المالك.
