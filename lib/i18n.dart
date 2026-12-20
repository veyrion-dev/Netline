import 'features/feature_strings.dart';

/// Localization: complete Arabic/English for every core key, merged with
/// `featureStrings` from lib/features/feature_strings.dart (agent C).
///
/// featureStrings is accepted in either shape:
///   {'key': {'en': '...', 'ar': '...'}}   or   {'en': {'key': '...'}, 'ar': {...}}
class L {
  L._();

  static String t(String key, String lang) {
    final core = _strings[key];
    if (core != null) return core[lang] ?? core['en'] ?? key;
    final fromFeatures = _featureLookup(key, lang);
    if (fromFeatures != null) return fromFeatures;
    return key;
  }

  static String? _featureLookup(String key, String lang) {
    try {
      final dynamic fs = featureStrings;
      if (fs is Map) {
        final byKey = fs[key];
        if (byKey is Map) {
          final v = byKey[lang] ?? byKey['en'];
          if (v is String) return v;
        }
        final byLang = fs[lang] ?? fs['en'];
        if (byLang is Map) {
          final v = byLang[key];
          if (v is String) return v;
        }
      }
    } catch (_) {
      // featureStrings shape mismatch: fall through to the key itself.
    }
    return null;
  }

  /// All core keys (for completeness checks / tests).
  static Iterable<String> get keys => _strings.keys;

  static const Map<String, Map<String, String>> _strings = {
    'appName': {'en': 'Netline', 'ar': 'Netline'},
    'home': {'en': 'Home', 'ar': 'الرئيسية'},
    'tabs': {'en': 'Tabs', 'ar': 'التبويبات'},
    'library': {'en': 'Library', 'ar': 'المكتبة'},
    'more': {'en': 'More', 'ar': 'المزيد'},
    'settings': {'en': 'Settings', 'ar': 'الإعدادات'},
    'browser': {'en': 'Browser', 'ar': 'المتصفح'},
    'searchOrTypeUrl': {
      'en': 'Search or type URL',
      'ar': 'ابحث أو اكتب عنوان URL',
    },
    'search': {'en': 'Search', 'ar': 'بحث'},
    'pinned': {'en': 'Pinned sites', 'ar': 'مواقع مثبتة'},
    'addPinned': {'en': 'Pin a site', 'ar': 'تثبيت موقع'},
    'removePinned': {'en': 'Remove pin', 'ar': 'إزالة التثبيت'},
    'siteTitle': {'en': 'Title', 'ar': 'العنوان'},
    'siteUrl': {'en': 'URL', 'ar': 'الرابط'},
    'add': {'en': 'Add', 'ar': 'إضافة'},
    'save': {'en': 'Save', 'ar': 'حفظ'},
    'delete': {'en': 'Delete', 'ar': 'حذف'},
    'close': {'en': 'Close', 'ar': 'إغلاق'},
    'open': {'en': 'Open', 'ar': 'فتح'},
    'edit': {'en': 'Edit', 'ar': 'تعديل'},
    'done': {'en': 'Done', 'ar': 'تم'},
    'shortcuts': {'en': 'Shortcuts', 'ar': 'اختصارات'},
    'privateTab': {'en': 'Private tab', 'ar': 'تبويب خاص'},
    'newTab': {'en': 'New tab', 'ar': 'تبويب جديد'},
    'newPrivateTab': {'en': 'New private tab', 'ar': 'تبويب خاص جديد'},
    'blockedTotal': {
      'en': 'ads & trackers blocked',
      'ar': 'إعلان ومتعقّب محجوب',
    },
    'back': {'en': 'Back', 'ar': 'رجوع'},
    'forward': {'en': 'Forward', 'ar': 'تقدم'},
    'reload': {'en': 'Reload', 'ar': 'تحديث'},
    'stop': {'en': 'Stop', 'ar': 'إيقاف'},
    'shield': {'en': 'Shield', 'ar': 'الدرع'},
    'menu': {'en': 'Menu', 'ar': 'القائمة'},
    'bookmark': {'en': 'Bookmark', 'ar': 'إشارة مرجعية'},
    'bookmarked': {'en': 'Bookmarked', 'ar': 'تمت الإضافة للمفضلة'},
    'bookmarkRemoved': {'en': 'Bookmark removed', 'ar': 'أُزيلت من المفضلة'},
    'bookmarks': {'en': 'Bookmarks', 'ar': 'المفضلة'},
    'history': {'en': 'History', 'ar': 'السجل'},
    'share': {'en': 'Share', 'ar': 'مشاركة'},
    'copyLink': {'en': 'Copy link', 'ar': 'نسخ الرابط'},
    'linkCopied': {'en': 'Link copied', 'ar': 'تم نسخ الرابط'},
    'findInPage': {'en': 'Find in page', 'ar': 'بحث في الصفحة'},
    'find': {'en': 'Find', 'ar': 'ابحث'},
    'notFound': {'en': 'Not found on this page', 'ar': 'غير موجود في الصفحة'},
    'desktopMode': {'en': 'Desktop site', 'ar': 'موقع سطح المكتب'},
    'darkModeSite': {'en': 'Dark mode for site', 'ar': 'الوضع الليلي للموقع'},
    'zapElement': {'en': 'Block an element', 'ar': 'حجب عنصر من الصفحة'},
    'zapHint': {
      'en': 'Tap the element you want to hide',
      'ar': 'اضغط على العنصر المراد إخفاؤه',
    },
    'pinThisSite': {'en': 'Pin this site', 'ar': 'تثبيت هذا الموقع'},
    'pinnedAdded': {'en': 'Site pinned', 'ar': 'تم تثبيت الموقع'},
    'mediaOnPage': {'en': 'Media on this page', 'ar': 'وسائط في هذه الصفحة'},
    'noMedia': {'en': 'No media detected here', 'ar': 'لا وسائط مكتشفة هنا'},
    'downloads': {'en': 'Downloads', 'ar': 'التنزيلات'},
    'downloadStarted': {'en': 'Download started', 'ar': 'بدأ التنزيل'},
    'downloadDone': {'en': 'Download finished', 'ar': 'اكتمل التنزيل'},
    'downloadFailed': {'en': 'Download failed', 'ar': 'فشل التنزيل'},
    'shieldForSite': {'en': 'Shield for this site', 'ar': 'الدرع لهذا الموقع'},
    'blockedOnSite': {
      'en': 'blocked on this site',
      'ar': 'محجوب في هذا الموقع',
    },
    'shieldEnabled': {'en': 'Shield on this site', 'ar': 'الدرع في هذا الموقع'},
    'aggressive': {'en': 'Aggressive blocking', 'ar': 'حجب عدواني'},
    'aggressiveHint': {
      'en': 'Cosmetic filtering + stricter rules; may break some sites',
      'ar': 'فلترة تجميلية وقواعد أشد؛ قد يكسر بعض المواقع',
    },
    'blockCookies': {
      'en': 'Block third-party cookies',
      'ar': 'حجب كوكيز الطرف الثالث',
    },
    'blockScripts': {'en': 'Block scripts', 'ar': 'حجب السكربتات'},
    'clearSiteData': {
      'en': 'Clear this site\'s data',
      'ar': 'مسح بيانات هذا الموقع',
    },
    'siteDataCleared': {
      'en': 'Site data cleared',
      'ar': 'تم مسح بيانات الموقع',
    },
    'confirmClearSite': {
      'en': 'Cookies and storage for this site will be deleted.',
      'ar': 'ستُحذف الكوكيز والتخزين لهذا الموقع.',
    },
    'categories': {'en': 'Blocked by category', 'ar': 'المحجوب حسب الفئة'},
    'catAds': {'en': 'Ads', 'ar': 'إعلانات'},
    'catTrackers': {'en': 'Trackers', 'ar': 'متعقّبات'},
    'catOther': {'en': 'Other', 'ar': 'أخرى'},
    'allTabs': {'en': 'All', 'ar': 'الكل'},
    'private': {'en': 'Private', 'ar': 'خاص'},
    'containers': {'en': 'Containers', 'ar': 'الحاويات'},
    'container': {'en': 'Container', 'ar': 'حاوية'},
    'noContainer': {'en': 'No container', 'ar': 'بدون حاوية'},
    'searchTabs': {'en': 'Search tabs', 'ar': 'ابحث في التبويبات'},
    'recentlyClosed': {'en': 'Recently closed', 'ar': 'أُغلق حديثًا'},
    'restore': {'en': 'Restore', 'ar': 'استعادة'},
    'clearRecentlyClosed': {'en': 'Clear', 'ar': 'مسح'},
    'noTabs': {'en': 'No tabs here', 'ar': 'لا تبويبات هنا'},
    'closeTab': {'en': 'Close tab', 'ar': 'إغلاق التبويب'},
    'closeAllTabs': {
      'en': 'Close all tabs',
      'ar': 'إغلاق جميع علامات التبويب'
    },
    'closeAllTabsNote': {
      'en': 'All normal tabs will close. Private tabs stay open.',
      'ar': 'ستُغلق كل التبويبات العادية، وتبقى التبويبات الخاصة مفتوحة.'
    },
    'cancel': {'en': 'Cancel', 'ar': 'إلغاء'},
    'duplicateTab': {'en': 'Duplicate tab', 'ar': 'تكرار التبويب'},
    'moveToGroup': {'en': 'Move to group…', 'ar': 'نقل إلى مجموعة…'},
    'groupName': {'en': 'Group name', 'ar': 'اسم المجموعة'},
    'ungrouped': {'en': 'Ungrouped', 'ar': 'بدون مجموعة'},
    'moveToContainer': {'en': 'Move to container…', 'ar': 'نقل إلى حاوية…'},
    'privateNote': {
      'en': 'Private tabs leave no history and are not restored.',
      'ar': 'التبويبات الخاصة لا تترك سجلًا ولا تُستعاد.',
    },
    'searchBookmarks': {'en': 'Search bookmarks', 'ar': 'ابحث في المفضلة'},
    'searchHistory': {'en': 'Search history', 'ar': 'ابحث في السجل'},
    'noBookmarks': {'en': 'No bookmarks yet', 'ar': 'لا مفضلة بعد'},
    'noHistory': {'en': 'No history yet', 'ar': 'لا سجل بعد'},
    'clearHistory': {'en': 'Clear history', 'ar': 'مسح السجل'},
    'historyCleared': {'en': 'History cleared', 'ar': 'تم مسح السجل'},
    'addBookmark': {'en': 'Add bookmark', 'ar': 'إضافة للمفضلة'},
    'language': {'en': 'Language', 'ar': 'اللغة'},
    'langAuto': {'en': 'Automatic (device)', 'ar': 'تلقائي (لغة الجهاز)'},
    'appearance': {'en': 'Appearance', 'ar': 'المظهر'},
    'themeMode': {'en': 'Theme', 'ar': 'السمة'},
    'themeSystem': {'en': 'System', 'ar': 'النظام'},
    'themeLight': {'en': 'Light', 'ar': 'فاتح'},
    'themeDark': {'en': 'Dark', 'ar': 'غامق'},
    'glassBlur': {'en': 'Glass blur', 'ar': 'ضبابية الزجاج'},
    'glassBlurHint': {
      'en': 'Turn off on weak GPUs / to save battery',
      'ar': 'أطفئها على الأجهزة الضعيفة أو لتوفير البطارية',
    },
    'searchEngine': {'en': 'Search engine', 'ar': 'محرك البحث'},
    'privacy': {'en': 'Privacy', 'ar': 'الخصوصية'},
    'doh': {'en': 'Encrypted DNS (DoH)', 'ar': 'DNS مشفّر (DoH)'},
    'dohHint': {
      'en': 'Resolve domains over HTTPS, hidden from the network',
      'ar': 'حلّ النطاقات عبر HTTPS بعيدًا عن الشبكة',
    },
    'webrtc': {'en': 'WebRTC IP protection', 'ar': 'حماية IP في WebRTC'},
    'webrtcHint': {
      'en': 'Prevent WebRTC from leaking your real IP',
      'ar': 'منع WebRTC من تسريب عنوان IP الحقيقي',
    },
    'resistFingerprint': {
      'en': 'Strict fingerprint resistance',
      'ar': 'مقاومة بصمة صارمة',
    },
    'resistFingerprintHint': {
      'en': 'Makes your browser look generic; may break some sites',
      'ar': 'يجعل متصفحك يبدو عامًا؛ قد يكسر بعض المواقع',
    },
    'gpc': {
      'en': 'Global Privacy Control',
      'ar': 'التحكم العالمي بالخصوصية (GPC)',
    },
    'gpcHint': {
      'en': 'Tell sites not to sell or share your data',
      'ar': 'إخبار المواقع بعدم بيع بياناتك أو مشاركتها',
    },
    'httpsUpgrade': {'en': 'Always HTTPS', 'ar': 'HTTPS دائمًا'},
    'httpsUpgradeHint': {
      'en': 'Upgrade insecure connections when possible',
      'ar': 'ترقية الاتصالات غير الآمنة متى أمكن',
    },
    'stripQuery': {
      'en': 'Strip tracking parameters',
      'ar': 'حذف أكواد التتبع من الروابط',
    },
    'stripQueryHint': {
      'en': 'Remove utm_*, fbclid and similar from URLs',
      'ar': 'إزالة utm_* وfbclid وما شابه من الروابط',
    },
    'clearAllData': {
      'en': 'Clear all browsing data',
      'ar': 'مسح كل بيانات التصفح',
    },
    'confirmClearAll': {
      'en': 'Cookies, cache and site storage for every site will be deleted.',
      'ar': 'ستُحذف الكوكيز والكاش وتخزين كل المواقع.',
    },
    'allDataCleared': {
      'en': 'All browsing data cleared',
      'ar': 'تم مسح كل بيانات التصفح',
    },
    'defaultBrowser': {'en': 'Default browser', 'ar': 'المتصفح الافتراضي'},
    'isDefault': {
      'en': 'Netline is your default browser',
      'ar': 'Netline هو متصفحك الافتراضي',
    },
    'setDefault': {
      'en': 'Set Netline as default',
      'ar': 'تعيين Netline افتراضيًا',
    },
    'updates': {'en': 'Updates', 'ar': 'التحديثات'},
    'checkUpdate': {'en': 'Check for updates', 'ar': 'فحص التحديثات'},
    'checkingUpdate': {'en': 'Checking…', 'ar': 'جارٍ الفحص…'},
    'upToDate': {
      'en': 'You are on the latest version',
      'ar': 'أنت على أحدث إصدار',
    },
    'updateAvailable': {'en': 'Update available', 'ar': 'يتوفر تحديث'},
    'updateNow': {
      'en': 'Update now (small delta)',
      'ar': 'حدّث الآن (دلتا صغيرة)',
    },
    'updateFullApk': {
      'en': 'Download full APK instead',
      'ar': 'تنزيل APK الكامل بدلًا من ذلك',
    },
    'updateCheckFailed': {
      'en': 'Could not check for updates (no connection?)',
      'ar': 'تعذّر فحص التحديثات (لا اتصال؟)',
    },
    'currentVersion': {'en': 'Version', 'ar': 'الإصدار'},
    'engineVersion': {'en': 'GeckoView', 'ar': 'GeckoView'},
    'about': {'en': 'About', 'ar': 'حول'},
    'aboutText': {
      'en':
          'Netline — a private Android browser on Mozilla GeckoView. '
          'Built-in ad & tracker blocking. No Chromium.',
      'ar':
          'Netline — متصفح أندرويد خاص على Mozilla GeckoView. '
          'حجب إعلانات ومتعقّبات مدمج. بدون Chromium.',
    },
    'mail': {'en': 'Temp mail', 'ar': 'بريد مؤقت'},
    'ai': {'en': 'AI assistant', 'ar': 'مساعد الذكاء الاصطناعي'},
    'passwords': {'en': 'Passwords', 'ar': 'كلمات المرور'},
    'sync': {'en': 'Sync', 'ar': 'المزامنة'},
    'playlist': {'en': 'Offline playlist', 'ar': 'قائمة تشغيل دون اتصال'},
    'addons': {'en': 'Extensions', 'ar': 'الإضافات'},
    'userscripts': {'en': 'Userscripts & CSS', 'ar': 'سكربتات وCSS مخصصة'},
    'savePasswordTitle': {'en': 'Save password?', 'ar': 'حفظ كلمة المرور؟'},
    'savePasswordBody': {
      'en': 'Save the login for this site in your encrypted vault?',
      'ar': 'حفظ بيانات الدخول لهذا الموقع في خزنتك المشفّرة؟',
    },
    'notNow': {'en': 'Not now', 'ar': 'ليس الآن'},
    'loadFailed': {'en': 'Page failed to load', 'ar': 'فشل تحميل الصفحة'},
    'engineFailed': {
      'en': 'Browser engine failed to start',
      'ar': 'فشل تشغيل محرك المتصفح',
    },
    'suggestions': {'en': 'Suggestions', 'ar': 'اقتراحات'},
    'go': {'en': 'Go', 'ar': 'اذهب'},
    'untitled': {'en': 'Untitled', 'ar': 'بدون عنوان'},
    'wallpaper': {'en': 'Home wallpaper', 'ar': 'خلفية الرئيسية'},
    'chooseWallpaper': {'en': 'Choose from device', 'ar': 'اختيار من الجهاز'},
    'resetWallpaper': {
      'en': 'Reset to Netline wallpaper',
      'ar': 'إعادة خلفية Netline الافتراضية',
    },
    'wallpaperSet': {'en': 'Wallpaper updated', 'ar': 'تم تحديث الخلفية'},
    'wallpaperAutoLaunch': {
      'en': 'Change automatically on each launch',
      'ar': 'تغيير تلقائي مع كل فتح'
    },
    'wallpaperDaily': {
      'en': 'Change daily',
      'ar': 'تغيير يومي'
    },
    'general': {'en': 'General', 'ar': 'عام'},
    'data': {'en': 'Data', 'ar': 'البيانات'},
    'pip': {'en': 'Picture-in-picture', 'ar': 'صورة داخل صورة'},
    'scanQr': {'en': 'Scan QR code', 'ar': 'مسح رمز QR'},
    'voiceSearch': {'en': 'Voice search', 'ar': 'بحث صوتي'},
    'saveOffline': {'en': 'Save page offline', 'ar': 'حفظ الصفحة دون اتصال'},
    'offlinePages': {'en': 'Offline pages', 'ar': 'صفحات دون اتصال'},
    'printPage': {'en': 'Print page', 'ar': 'طباعة الصفحة'},
    'savePdf': {'en': 'Save as PDF', 'ar': 'حفظ PDF'},
    'fullScreenshot': {'en': 'Full-page screenshot', 'ar': 'لقطة صفحة كاملة'},
    'addToHome': {'en': 'Add to home screen', 'ar': 'إضافة للشاشة الرئيسية'},
    'sitePermissions': {'en': 'Site permissions', 'ar': 'أذونات المواقع'},
    'allowAutoplay': {
      'en': 'Allow autoplay on this site',
      'ar': 'السماح بالتشغيل التلقائي في هذا الموقع',
    },
    'translatePage': {
      'en': 'Translate page on-device',
      'ar': 'ترجمة الصفحة على الجهاز',
    },
    'downloadMedia': {'en': 'Download media', 'ar': 'تنزيل الوسائط'},
    'dataSaver': {'en': 'Data saver', 'ar': 'توفير البيانات'},
    'textSize': {'en': 'Text size', 'ar': 'حجم الخط'},
    'textReflow': {'en': 'Text reflow', 'ar': 'إعادة تدفق النص'},
    'sendTab': {'en': 'Send / receive tab', 'ar': 'إرسال / استقبال تبويب'},
    'splitScreen': {'en': 'Split screen', 'ar': 'شاشة مقسومة'},
    'verticalTabs': {'en': 'Vertical tabs', 'ar': 'تبويبات عمودية'},
    'gestures': {'en': 'Swipe gestures', 'ar': 'إيماءات السحب'},
    'importData': {
      'en': 'Import bookmarks & passwords',
      'ar': 'استيراد المفضلة وكلمات المرور',
    },
    'autofill': {'en': 'System autofill', 'ar': 'الملء التلقائي للنظام'},
    'tabSleep': {'en': 'Sleep inactive tabs', 'ar': 'تنويم التبويبات الخاملة'},
    'sessionRestore': {'en': 'Restore session', 'ar': 'استعادة الجلسة'},
    'sessionRestored': {
      'en': 'Session restored after an unexpected close',
      'ar': 'تمت استعادة الجلسة بعد إغلاق مفاجئ',
    },
    'sleeping': {'en': 'Sleeping', 'ar': 'نائم'},
    'sleepNow': {'en': 'Sleep tab now', 'ar': 'تنويم التبويب الآن'},
    'wakeTab': {'en': 'Wake tab', 'ar': 'إيقاظ التبويب'},
    'off': {'en': 'Off', 'ar': 'إيقاف'},
    'lite': {'en': 'Lite', 'ar': 'خفيف'},
    'strict': {'en': 'Strict', 'ar': 'صارم'},
    'never': {'en': 'Never', 'ar': 'أبدًا'},
    'minutes': {'en': 'minutes', 'ar': 'دقيقة'},
    'saved': {'en': 'Saved', 'ar': 'تم الحفظ'},
    'failed': {'en': 'Failed', 'ar': 'فشل'},
    'shortcutNote': {
      'en': 'Home-screen shortcut opens in app mode; Android/GeckoView cannot do a full Play-style PWA install.',
      'ar': 'اختصار الشاشة الرئيسية يفتح بوضع التطبيق؛ أندرويد/GeckoView لا يدعمان تثبيت PWA كاملًا مثل متجر Play.',
    },
    'qrNotRecognized': {
      'en': 'QR code not recognized',
      'ar': 'رمز QR غير معروف',
    },
    'listening': {'en': 'Listening…', 'ar': 'جارٍ الاستماع…'},
    'voiceUnavailable': {
      'en': 'Voice search is unavailable on this device',
      'ar': 'البحث الصوتي غير متاح على هذا الجهاز',
    },
    'chooseSplitTab': {'en': 'Choose second tab', 'ar': 'اختر التبويب الثاني'},
    'closeSplit': {'en': 'Close split screen', 'ar': 'إغلاق الشاشة المقسومة'},
    'swapPanes': {'en': 'Swap panes', 'ar': 'تبديل الجزأين'},
    'estimatedSaved': {'en': 'estimated saved', 'ar': 'توفير تقديري'},
    'blockedRequests': {
      'en': 'blocked/deferred requests',
      'ar': 'طلبات محجوبة/مؤجلة',
    },
    'autoplayDefault': {
      'en': 'Allow autoplay by default',
      'ar': 'السماح بالتشغيل التلقائي افتراضيًا',
    },
    'gesturesHint': {
      'en': 'Edge swipe switches tabs; swipe down on address bar reloads',
      'ar':
          'السحب من الحافة يبدّل التبويبات؛ السحب لأسفل على شريط العنوان يحدّث',
    },
    'verticalTabsHint': {
      'en': 'Show a tab rail beside the page',
      'ar': 'إظهار شريط تبويبات بجانب الصفحة',
    },
    'dataSaverHint': {
      'en': 'Lite defers media/images; strict blocks images, media and fonts. Savings are estimates.',
      'ar': 'الخفيف يؤجل الوسائط/الصور؛ الصارم يحجب الصور والوسائط والخطوط. التوفير تقديري.',
    },
    'textReflowHint': {
      'en': 'Wrap long lines and fit tables/images to the screen',
      'ar': 'لفّ الأسطر الطويلة وملاءمة الجداول/الصور للشاشة',
    },
    'sessionRestoreHint': {
      'en': 'Restore tabs and page state after a sudden close',
      'ar': 'استعادة التبويبات وحالة الصفحات بعد إغلاق مفاجئ',
    },
    'tabSleepHint': {
      'en': 'Inactive tabs close their engine session and wake on tap',
      'ar': 'التبويبات الخاملة تغلق جلسة المحرك وتستيقظ عند الضغط',
    },
  };
}
