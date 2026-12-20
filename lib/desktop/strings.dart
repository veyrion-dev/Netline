// Netline desktop strings (Arabic / English). Self-contained so the
// desktop entrypoint never depends on the Android i18n/state files.
class DStrings {
  DStrings(this.lang);
  final String lang; // 'ar' | 'en'
  bool get isAr => lang == 'ar';
  String t(String key) =>
      _table[key]?[lang] ?? _table[key]?['en'] ?? key;

  static const Map<String, Map<String, String>> _table = {
    'newTab': {'en': 'New tab', 'ar': 'علامة تبويب جديدة'},
    'closeTab': {'en': 'Close tab', 'ar': 'إغلاق التبويب'},
    'reopenTab': {'en': 'Reopen closed tab', 'ar': 'إعادة فتح التبويب المغلق'},
    'duplicateTab': {'en': 'Duplicate tab', 'ar': 'تكرار التبويب'},
    'closeOthers': {'en': 'Close other tabs', 'ar': 'إغلاق باقي التبويبات'},
    'back': {'en': 'Back', 'ar': 'رجوع'},
    'forward': {'en': 'Forward', 'ar': 'تقديم'},
    'reload': {'en': 'Reload', 'ar': 'تحديث'},
    'stop': {'en': 'Stop', 'ar': 'إيقاف'},
    'home': {'en': 'Home', 'ar': 'الرئيسية'},
    'addressHint': {
      'en': 'Search or enter address',
      'ar': 'ابحث أو اكتب عنوانًا'
    },
    'searchHint': {'en': 'Search the web privately', 'ar': 'ابحث في الويب بخصوصية'},
    'shield': {'en': 'Shield', 'ar': 'الدرع'},
    'shieldOn': {'en': 'Ad & tracker blocking is on', 'ar': 'حظر الإعلانات والمتعقبات مفعّل'},
    'shieldOff': {'en': 'Ad & tracker blocking is off', 'ar': 'حظر الإعلانات والمتعقبات متوقف'},
    'blockedHere': {'en': 'blocked on this tab', 'ar': 'تم حظرها في هذا التبويب'},
    'blockedTotal': {'en': 'blocked in total', 'ar': 'إجمالي المحظور'},
    'shieldNote': {
      'en': 'Linux shield = WebKit content filter (bundled domain blocklist) '
          '+ cosmetic hiding. Firefox extensions do not run on Linux.',
      'ar': 'درع لينكس = مرشح محتوى WebKit (قائمة نطاقات مدمجة) + إخفاء '
          'تجميلي. إضافات فايرفوكس لا تعمل على لينكس.'
    },
    'bookmarks': {'en': 'Bookmarks', 'ar': 'العلامات المرجعية'},
    'bookmark': {'en': 'Bookmark this page', 'ar': 'حفظ الصفحة في العلامات'},
    'bookmarked': {'en': 'Bookmarked', 'ar': 'محفوظة في العلامات'},
    'history': {'en': 'History', 'ar': 'السجل'},
    'passwords': {'en': 'Passwords', 'ar': 'كلمات المرور'},
    'tempMail': {'en': 'Temp mail', 'ar': 'البريد المؤقت'},
    'vpn': {'en': 'V2Ray VPN', 'ar': 'VPN ‏V2Ray'},
    'downloads': {'en': 'Downloads', 'ar': 'التنزيلات'},
    'settings': {'en': 'Settings', 'ar': 'الإعدادات'},
    'find': {'en': 'Find in page', 'ar': 'بحث في الصفحة'},
    'findHint': {'en': 'Find…', 'ar': 'ابحث…'},
    'zoomIn': {'en': 'Zoom in', 'ar': 'تكبير'},
    'zoomOut': {'en': 'Zoom out', 'ar': 'تصغير'},
    'zoomReset': {'en': 'Reset zoom', 'ar': 'إعادة ضبط التكبير'},
    'fullscreen': {'en': 'Fullscreen (F11)', 'ar': 'ملء الشاشة (F11)'},
    'print': {'en': 'Print…', 'ar': 'طباعة…'},
    'inspector': {'en': 'Developer tools (F12)', 'ar': 'أدوات المطور (F12)'},
    'verticalTabs': {'en': 'Vertical tabs', 'ar': 'تبويبات عمودية'},
    'language': {'en': 'Language', 'ar': 'اللغة'},
    'auto': {'en': 'Auto (system)', 'ar': 'تلقائي (النظام)'},
    'arabic': {'en': 'العربية', 'ar': 'العربية'},
    'english': {'en': 'English', 'ar': 'English'},
    'searchEngine': {'en': 'Search engine', 'ar': 'محرك البحث'},
    'theme': {'en': 'Theme', 'ar': 'المظهر'},
    'dark': {'en': 'Dark', 'ar': 'داكن'},
    'light': {'en': 'Light', 'ar': 'فاتح'},
    'restoreSession': {'en': 'Restore tabs on launch', 'ar': 'استعادة التبويبات عند الفتح'},
    'clearData': {'en': 'Clear browsing data', 'ar': 'مسح بيانات التصفح'},
    'clearHistory': {'en': 'Clear history', 'ar': 'مسح السجل'},
    'cleared': {'en': 'Cleared', 'ar': 'تم المسح'},
    'about': {'en': 'About Netline Linux', 'ar': 'عن Netline لينكس'},
    'aboutBody': {
      'en': 'Engine: WebKitGTK 4.1 (system library) — no Chromium, no CEF, '
          'no Electron. UI: Flutter desktop composed with native web views.\n'
          'Partial on Linux: no Firefox extensions; password autofill is '
          'manual (you press Fill); temp mail and V2Ray work as on Android.',
      'ar': 'المحرك: WebKitGTK 4.1 (مكتبة النظام) — بدون Chromium وبدون CEF '
          'وبدون Electron. الواجهة: Flutter لسطح المكتب مع عروض ويب أصلية.\n'
          'جزئي على لينكس: لا إضافات فايرفوكس؛ ملء كلمات المرور يدوي '
          '(تضغط «املأ»)؛ البريد المؤقت وV2Ray يعملان كما في أندرويد.'
    },
    'open': {'en': 'Open', 'ar': 'فتح'},
    'delete': {'en': 'Delete', 'ar': 'حذف'},
    'copy': {'en': 'Copy', 'ar': 'نسخ'},
    'copied': {'en': 'Copied', 'ar': 'تم النسخ'},
    'edit': {'en': 'Edit', 'ar': 'تعديل'},
    'save': {'en': 'Save', 'ar': 'حفظ'},
    'cancel': {'en': 'Cancel', 'ar': 'إلغاء'},
    'add': {'en': 'Add', 'ar': 'إضافة'},
    'empty': {'en': 'Nothing here yet', 'ar': 'لا شيء هنا بعد'},
    'title': {'en': 'Title', 'ar': 'العنوان'},
    'url': {'en': 'URL', 'ar': 'الرابط'},
    'username': {'en': 'Username / email', 'ar': 'اسم المستخدم / البريد'},
    'password': {'en': 'Password', 'ar': 'كلمة المرور'},
    'masterPassword': {'en': 'Master password', 'ar': 'كلمة المرور الرئيسية'},
    'createVault': {
      'en': 'Create encrypted vault',
      'ar': 'إنشاء خزنة مشفرة'
    },
    'unlock': {'en': 'Unlock', 'ar': 'فتح القفل'},
    'lock': {'en': 'Lock', 'ar': 'قفل'},
    'vaultNote': {
      'en': 'Vault file is encrypted (PBKDF2 + AES-GCM). Never stored in '
          'plaintext. If you forget the master password it cannot be opened.',
      'ar': 'ملف الخزنة مشفر (PBKDF2 + AES-GCM) ولا يُحفظ أبدًا كنص واضح. '
          'إن نسيت كلمة المرور الرئيسية فلن يمكن فتحه.'
    },
    'wrongPassword': {'en': 'Wrong master password', 'ar': 'كلمة المرور الرئيسية غير صحيحة'},
    'fill': {'en': 'Fill', 'ar': 'املأ'},
    'fillNote': {
      'en': 'Manual fill: open the site, then press Fill. Netline never '
          'auto-fills and never captures passwords silently.',
      'ar': 'ملء يدوي: افتح الموقع ثم اضغط «املأ». Netline لا يملأ تلقائيًا '
          'ولا يلتقط كلمات المرور بصمت أبدًا.'
    },
    'generate': {'en': 'Generate', 'ar': 'توليد'},
    'show': {'en': 'Show', 'ar': 'إظهار'},
    'hide': {'en': 'Hide', 'ar': 'إخفاء'},
    // Temp mail
    'mailCreate': {'en': 'Create temp address', 'ar': 'إنشاء عنوان مؤقت'},
    'mailRefresh': {'en': 'Refresh inbox', 'ar': 'تحديث البريد الوارد'},
    'mailDelete': {'en': 'Delete mailbox', 'ar': 'حذف صندوق البريد'},
    'mailNote': {
      'en': 'Uses a provider you configure with your own credentials. '
          'No embedded key, no shared account.',
      'ar': 'يستخدم مزوّدًا تُعدّه أنت ببياناتك الخاصة. لا مفتاح مدمج '
          'ولا حساب مشترك.'
    },
    'mailSetupTitle': {
      'en': 'Temp mail is off until you add your provider',
      'ar': 'البريد المؤقت متوقف حتى تضيف مزوّدك'
    },
    'mailSetupGuide': {
      'en': 'How to get your own key/account:\n'
          '1. Pick a mail.tm-compatible temp-mail provider (for example '
          'mail.tm) and create your own free account on its website.\n'
          '2. Enter the provider API base URL below (for mail.tm that is '
          'https://api.mail.tm).\n'
          '3. Enter your own API token, or your account email + password.\n'
          'Credentials are stored encrypted on this device only and are '
          'sent only to the provider you entered. Netline ships no key '
          'and no shared account.',
      'ar': 'كيف تحصل على مفتاحك/حسابك الخاص:\n'
          '١. اختر مزوّد بريد مؤقت متوافقًا مع mail.tm (مثل mail.tm) '
          'وأنشئ حسابك المجاني الخاص على موقعه.\n'
          '٢. أدخل رابط API الأساسي للمزوّد بالأسفل (لـmail.tm هو '
          'https://api.mail.tm).\n'
          '٣. أدخل رمز API الخاص بك، أو بريد حسابك + كلمة المرور.\n'
          'تُحفظ البيانات مشفرة على هذا الجهاز فقط وتُرسل فقط إلى '
          'المزوّد الذي أدخلته. Netline لا يتضمن أي مفتاح ولا حسابًا مشتركًا.'
    },
    'mailBaseUrl': {'en': 'Provider API base URL', 'ar': 'رابط API الأساسي للمزوّد'},
    'mailApiToken': {'en': 'Your API token / key (optional if account below)', 'ar': 'رمز API / مفتاحك (اختياري إن أدخلت الحساب بالأسفل)'},
    'mailAccountEmail': {'en': 'Your account email (optional)', 'ar': 'بريد حسابك (اختياري)'},
    'mailAccountPassword': {'en': 'Your account password (optional)', 'ar': 'كلمة مرور حسابك (اختياري)'},
    'mailSaveProvider': {'en': 'Save provider & enable', 'ar': 'حفظ المزوّد والتفعيل'},
    'mailRemoveProvider': {'en': 'Remove provider credentials', 'ar': 'حذف بيانات المزوّد'},
    'mailEditProvider': {'en': 'Edit provider', 'ar': 'تعديل المزوّد'},
    'mailConfigured': {'en': 'Provider configured (your credentials)', 'ar': 'المزوّد مُعدّ (بياناتك الخاصة)'},
    'mailRate': {
      'en': 'Provider rate limit — waiting and retrying…',
      'ar': 'حد المزوّد — جارٍ الانتظار وإعادة المحاولة…'
    },
    'otp': {'en': 'Code', 'ar': 'الكود'},
    'inbox': {'en': 'Inbox', 'ar': 'البريد الوارد'},
    // VPN
    'vpnImport': {'en': 'Import share link(s)', 'ar': 'استيراد رابط/روابط مشاركة'},
    'vpnImportHint': {
      'en': 'Paste vmess:// vless:// trojan:// ss:// link(s) you own',
      'ar': 'الصق روابط vmess:// vless:// trojan:// ss:// الخاصة بك'
    },
    'vpnConnect': {'en': 'Connect', 'ar': 'اتصال'},
    'vpnDisconnect': {'en': 'Disconnect', 'ar': 'قطع الاتصال'},
    'vpnConnected': {'en': 'Connected — browser traffic via Xray SOCKS', 'ar': 'متصل — حركة المتصفح عبر SOCKS الخاص بـXray'},
    'vpnOff': {'en': 'Not connected', 'ar': 'غير متصل'},
    'vpnNote': {
      'en': 'No bundled servers or configs — only servers you paste. '
          'Browser-only SOCKS proxy (not device-wide). Credentials are '
          'never logged.',
      'ar': 'لا خوادم أو إعدادات مدمجة — فقط خوادم تلصقها أنت. وكيل SOCKS '
          'للمتصفح فقط (ليس للجهاز كله). بيانات الدخول لا تُسجَّل أبدًا.'
    },
    'killSwitch': {'en': 'Kill switch (fail closed)', 'ar': 'مفتاح الإيقاف (إغلاق عند الفشل)'},
    'killSwitchNote': {
      'en': 'If VPN is on but the Xray core dies, pages are blocked instead '
          'of leaking direct.',
      'ar': 'إن كان VPN مفعّلًا وتوقف محرك Xray، تُحظر الصفحات بدل تسربها '
          'مباشرة.'
    },
    'killSwitchActive': {
      'en': 'Kill switch: VPN core is down — browsing blocked (fail closed).',
      'ar': 'مفتاح الإيقاف: محرك VPN متوقف — التصفح محظور (إغلاق آمن).'
    },
    'dns': {'en': 'DNS (inside tunnel)', 'ar': 'DNS (داخل النفق)'},
    'ping': {'en': 'Ping', 'ar': 'قياس التأخير'},
    'logs': {'en': 'Core log (secrets scrubbed)', 'ar': 'سجل المحرك (بدون أسرار)'},
    'xrayMissing': {
      'en': 'Xray core binary not found next to the app. Use the AppImage '
          'build (it bundles Xray) or set NETLINE_XRAY.',
      'ar': 'لم يُعثر على محرك Xray بجانب التطبيق. استخدم نسخة AppImage '
          '(تتضمن Xray) أو عيّن NETLINE_XRAY.'
    },
    'server': {'en': 'Server', 'ar': 'الخادم'},
    'address': {'en': 'Address', 'ar': 'العنوان'},
    'port': {'en': 'Port', 'ar': 'المنفذ'},
    'credential': {'en': 'UUID / password', 'ar': 'UUID / كلمة المرور'},
    'network': {'en': 'Network', 'ar': 'الشبكة'},
    'security': {'en': 'Security', 'ar': 'الأمان'},
    'path': {'en': 'Path', 'ar': 'المسار'},
    'hostHeader': {'en': 'Host header', 'ar': 'ترويسة Host'},
    'name': {'en': 'Name', 'ar': 'الاسم'},
    // Misc
    'loadFailed': {'en': 'Page failed to load', 'ar': 'فشل تحميل الصفحة'},
    'tlsError': {
      'en': 'TLS certificate error — page blocked.',
      'ar': 'خطأ في شهادة TLS — الصفحة محظورة.'
    },
    'tlsAllow': {'en': 'Allow for this host anyway', 'ar': 'السماح لهذا المضيف رغم ذلك'},
    'permissionDenied': {
      'en': 'Site permission request denied by default',
      'ar': 'رُفض طلب إذن الموقع افتراضيًا'
    },
    'downloadDone': {'en': 'Download finished', 'ar': 'اكتمل التنزيل'},
    'downloadStarted': {'en': 'Downloading to ~/Downloads', 'ar': 'جارٍ التنزيل إلى ~/Downloads'},
    'statsBlocked': {'en': 'Ads & trackers blocked', 'ar': 'إعلانات ومتعقبات محظورة'},
    'statsData': {'en': 'Data saved (est.)', 'ar': 'بيانات موفرة (تقديري)'},
    'statsTime': {'en': 'Time saved (est.)', 'ar': 'وقت موفر (تقديري)'},
    'quickLinks': {'en': 'Your bookmarks', 'ar': 'علاماتك المرجعية'},
    'menu': {'en': 'Menu', 'ar': 'القائمة'},
    'matches': {'en': 'matches', 'ar': 'نتيجة'},
    'engineInfo': {'en': 'Engine', 'ar': 'المحرك'},
  };
}
