/// Unit tests for Netline v1.1 pure logic (dummy data only, no network).
import 'package:flutter_test/flutter_test.dart';
import 'package:netline/features/v11_logic.dart';

void main() {
  // ---------------------------------------------------------- bookmarks --
  group('parseNetscapeBookmarks', () {
    const chromeExport = '''
<!DOCTYPE NETSCAPE-Bookmark-file-1>
<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
<TITLE>Bookmarks</TITLE>
<H1>Bookmarks</H1>
<DL><p>
    <DT><H3 ADD_DATE="1700000000">Bookmarks Bar</H3>
    <DL><p>
        <DT><A HREF="https://example.com/?a=1&amp;b=2" ADD_DATE="1700000001">Tom &amp; Jerry &lt;3</A>
        <DT><H3>News &amp; Tech</H3>
        <DL><p>
            <DT><A HREF="https://news.example.org/story">Daily &#8212; News</A>
        </DL><p>
        <DT><A HREF="javascript:alert(1)">Bookmarklet</A>
        <DT><A HREF="">Empty</A>
    </DL><p>
    <DT><A HREF='https://root.example.net/'>Root &quot;Site&quot;</A>
    <DT><A HREF="place:folder=BOOKMARKS_MENU">Firefox place</A>
</DL><p>
''';

    test('extracts title/url/folder, decodes entities, skips junk', () {
      final marks = parseNetscapeBookmarks(chromeExport);
      expect(marks, hasLength(3));
      expect(marks[0].title, 'Tom & Jerry <3');
      expect(marks[0].url, 'https://example.com/?a=1&b=2');
      expect(marks[0].folder, 'Bookmarks Bar');
      expect(marks[0].addedDate, 1700000001);
      expect(marks[1].title, 'Daily — News');
      expect(marks[1].folder, 'Bookmarks Bar/News & Tech');
      expect(marks[2].title, 'Root "Site"');
      expect(marks[2].folder, '');
    });

    test('empty title falls back to url; dedupe optional', () {
      const html =
          '<DL><p>'
          '<DT><A HREF="https://a.example.com/"></A>'
          '<DT><A HREF="https://a.example.com/">Again</A>'
          '</DL>';
      expect(parseNetscapeBookmarks(html), hasLength(2));
      final deduped = parseNetscapeBookmarks(html, dedupe: true);
      expect(deduped, hasLength(1));
      expect(deduped.single.title, 'https://a.example.com/');
    });

    test('garbage input yields empty list', () {
      expect(parseNetscapeBookmarks('not html at all'), isEmpty);
      expect(parseNetscapeBookmarks(''), isEmpty);
    });
  });

  // ---------------------------------------------------------- passwords --
  group('parsePasswordImport', () {
    test('chrome CSV with quoted commas, quotes and newlines', () {
      const csv =
          'name,url,username,password,note\r\n'
          '"Example, Inc.",https://example.com/login,alice@example.com,"p@ss,word","line one\nline two"\r\n'
          'Bank,https://bank.example.org,bob,"say ""hi""",\r\n';
      final result = parsePasswordImport(csv);
      expect(result.format, PasswordImportFormat.chromeCsv);
      expect(result.credentials, hasLength(2));
      expect(result.credentials[0].name, 'Example, Inc.');
      expect(result.credentials[0].username, 'alice@example.com');
      expect(result.credentials[0].password, 'p@ss,word');
      expect(result.credentials[0].note, 'line one\nline two');
      expect(result.credentials[1].password, 'say "hi"');
    });

    test('firefox CSV detected; name derived from host', () {
      const csv =
          'url,username,password,httpRealm,formActionOrigin,guid,'
          'timeCreated,timeLastUsed,timePasswordChanged\n'
          'https://mail.example.com,carol,hunter2-dummy,,https://mail.example.com,'
          '{00000000-0000-0000-0000-000000000000},1700000000000,1700000000000,1700000000000\n';
      final result = parsePasswordImport(csv);
      expect(result.format, PasswordImportFormat.firefoxCsv);
      expect(result.credentials.single.name, 'mail.example.com');
      expect(result.credentials.single.username, 'carol');
    });

    test('JSON list and wrapped JSON with alias fields', () {
      const json =
          '[{"url":"https://a.example.com","username":"u1",'
          '"password":"dummy1","name":"A"},'
          '{"uri":"https://b.example.com","login":"u2","pass":"dummy2"},'
          '{"username":"no-url","password":"x"}]';
      final result = parsePasswordImport(json);
      expect(result.format, PasswordImportFormat.json);
      expect(result.credentials, hasLength(2));
      expect(result.credentials[1].url, 'https://b.example.com');
      expect(result.credentials[1].username, 'u2');
      expect(result.skipped, 1);

      final wrapped = parsePasswordImport(
        '{"items":[{"url":"https://c.example.com","username":"u3","password":"dummy3"}]}',
      );
      expect(wrapped.credentials.single.username, 'u3');
    });

    test('headerless rows and skipped incomplete rows', () {
      const csv =
          'https://a.example.com,u1,dummy1\n'
          ',,\n'
          'https://b.example.com,,\n';
      final result = parsePasswordImport(csv);
      expect(result.format, PasswordImportFormat.genericCsv);
      expect(result.credentials, hasLength(1));
      expect(result.skipped, 2);
    });

    test('BOM tolerated; empty and bad input handled', () {
      final result = parsePasswordImport(
        '\uFEFFname,url,username,password,note\nX,https://x.example.com,u,dummy,\n',
      );
      expect(result.credentials.single.name, 'X');
      expect(parsePasswordImport('  ').credentials, isEmpty);
      expect(
        () => parsePasswordImport('[{broken'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parsePasswordImport('foo,bar\n1,2'),
        throwsA(isA<FormatException>()),
      );
    });

    test('parseCsv edge cases', () {
      expect(parseCsv('a,b\n"c\nd",e'), [
        ['a', 'b'],
        ['c\nd', 'e'],
      ]);
      expect(parseCsv('a,b\n'), [
        ['a', 'b'],
      ]);
      expect(parseCsv(''), isEmpty);
    });
  });

  // -------------------------------------------------------------- media --
  group('media detection', () {
    test('classifies direct files, ignores query strings and case', () {
      final mp4 = classifyMediaUrl(
        'https://cdn.example.com/v/Clip.MP4?token=abc#t=3',
      );
      expect(mp4?.kind, MediaKind.video);
      expect(mp4?.extension, 'mp4');
      expect(mp4?.downloadable, isTrue);
      expect(
        classifyMediaUrl('https://x.example.com/a.webm')?.kind,
        MediaKind.video,
      );
      expect(
        classifyMediaUrl('https://x.example.com/a.mov')?.kind,
        MediaKind.video,
      );
      expect(
        classifyMediaUrl('https://x.example.com/a.m4a')?.kind,
        MediaKind.audio,
      );
      expect(
        classifyMediaUrl('https://x.example.com/a.mp3')?.kind,
        MediaKind.audio,
      );
      expect(
        classifyMediaUrl('https://x.example.com/a.ogg')?.kind,
        MediaKind.audio,
      );
    });

    test('blob/data and non-media excluded; manifests flagged', () {
      expect(classifyMediaUrl('blob:https://example.com/1234'), isNull);
      expect(classifyMediaUrl('data:video/mp4;base64,AAAA'), isNull);
      expect(classifyMediaUrl('https://example.com/page.html'), isNull);
      expect(classifyMediaUrl('https://example.com/noext'), isNull);
      final hls = classifyMediaUrl('https://cdn.example.com/live/index.m3u8');
      expect(hls?.kind, MediaKind.streamManifest);
      expect(hls?.downloadable, isFalse);
      expect(hls?.reason, 'stream-manifest');
      final dash = classifyMediaUrl('https://cdn.example.com/manifest.mpd?x=1');
      expect(dash?.downloadable, isFalse);
    });

    test('list detection dedupes and can drop manifests', () {
      final urls = [
        'https://a.example.com/v.mp4',
        'https://a.example.com/v.mp4',
        'blob:https://a.example.com/x',
        'https://a.example.com/live.m3u8',
        'https://a.example.com/song.mp3',
      ];
      expect(detectDownloadableMedia(urls), hasLength(3));
      final direct = detectDownloadableMedia(urls, includeManifests: false);
      expect(direct.map((c) => c.extension), ['mp4', 'mp3']);
      expect(
        detectDownloadableMediaFromMaps([
          {'url': 'https://a.example.com/v.webm'},
          {'src': 'https://a.example.com/a.m4a'},
          {'other': 'x'},
        ]).map((c) => c.extension),
        ['webm', 'm4a'],
      );
    });
  });

  // --------------------------------------------------------- data saver --
  group('dataSaverDecision', () {
    test('off, user-initiated and unmetered always allow', () {
      expect(
        dataSaverDecision(
          mode: DataSaverMode.off,
          kind: ResourceKind.video,
          approxBytes: 99999999,
        ).action,
        DataSaverAction.allow,
      );
      expect(
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.video,
          userInitiated: true,
        ).action,
        DataSaverAction.allow,
      );
      expect(
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.image,
          metered: false,
        ).reason,
        'unmetered-connection',
      );
    });

    test('lite defers large images and autoplay media only', () {
      final big = dataSaverDecision(
        mode: DataSaverMode.lite,
        kind: ResourceKind.image,
        approxBytes: 800 * 1024,
      );
      expect(big.action, DataSaverAction.defer);
      expect(big.estimatedSavedBytes, 800 * 1024);
      expect(
        dataSaverDecision(
          mode: DataSaverMode.lite,
          kind: ResourceKind.image,
          approxBytes: 40 * 1024,
        ).action,
        DataSaverAction.allow,
      );
      expect(
        dataSaverDecision(
              mode: DataSaverMode.lite,
              kind: ResourceKind.image,
            ) // unknown size
            .action,
        DataSaverAction.allow,
      );
      final video = dataSaverDecision(
        mode: DataSaverMode.lite,
        kind: ResourceKind.video,
      );
      expect(video.action, DataSaverAction.defer);
      expect(
        video.estimatedSavedBytes,
        kDefaultResourceBytes[ResourceKind.video],
      );
      expect(
        dataSaverDecision(
          mode: DataSaverMode.lite,
          kind: ResourceKind.script,
        ).action,
        DataSaverAction.allow,
      );
    });

    test('strict defers images, blocks media and big fonts', () {
      expect(
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.image,
          approxBytes: 10 * 1024,
        ).action,
        DataSaverAction.defer,
      );
      expect(
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.audio,
        ).action,
        DataSaverAction.block,
      );
      expect(
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.font,
          approxBytes: 200 * 1024,
        ).action,
        DataSaverAction.block,
      );
      expect(
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.font,
          approxBytes: 10 * 1024,
        ).action,
        DataSaverAction.allow,
      );
      expect(
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.style,
        ).action,
        DataSaverAction.allow,
      );
    });

    test('estimateSavedBytes sums; mode parsing', () {
      final decisions = [
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.image,
          approxBytes: 1000,
        ),
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.video,
          approxBytes: 2000,
        ),
        dataSaverDecision(
          mode: DataSaverMode.strict,
          kind: ResourceKind.script,
        ),
      ];
      expect(estimateSavedBytes(decisions), 3000);
      expect(dataSaverModeFromString('lite'), DataSaverMode.lite);
      expect(dataSaverModeFromString('STRICT'), DataSaverMode.strict);
      expect(dataSaverModeFromString(null), DataSaverMode.off);
      expect(dataSaverModeFromString('banana'), DataSaverMode.off);
    });
  });

  // ------------------------------------------------------------ session --
  group('session snapshot', () {
    final tabs = [
      const SessionTab(url: 'https://a.example.com', title: 'A'),
      const SessionTab(
        url: 'https://secret.example.com',
        title: 'S',
        private: true,
      ),
      const SessionTab(
        url: 'https://c.example.com',
        title: 'C',
        container: 'Work',
        group: 'Research',
      ),
    ];

    test('round-trip drops private tabs and remaps active index', () {
      final encoded = encodeSessionSnapshot(tabs, 2, savedAtMs: 1700000000000);
      final snap = decodeSessionSnapshot(encoded);
      expect(snap.version, kSessionSnapshotVersion);
      expect(snap.savedAtMs, 1700000000000);
      expect(snap.tabs.map((t) => t.title), ['A', 'C']);
      expect(snap.activeIndex, 1);
      expect(snap.tabs[1].container, 'Work');
      expect(snap.tabs[1].group, 'Research');
    });

    test('includePrivate keeps everything; active private remaps back', () {
      final encoded = encodeSessionSnapshot(tabs, 1);
      final withPrivate = decodeSessionSnapshot(encoded, includePrivate: true);
      expect(withPrivate.tabs, hasLength(3));
      expect(withPrivate.activeIndex, 1);
      final without = decodeSessionSnapshot(encoded);
      expect(without.tabs, hasLength(2));
      expect(without.activeIndex, 0); // nearest surviving before private tab
    });

    test('blank tabs dropped on encode; empty session has active -1', () {
      final encoded = encodeSessionSnapshot([
        const SessionTab(url: ''),
        const SessionTab(url: 'about:blank'),
      ], 0);
      final snap = decodeSessionSnapshot(encoded);
      expect(snap.tabs, isEmpty);
      expect(snap.activeIndex, -1);
    });

    test('bad input and future version throw', () {
      expect(
        () => decodeSessionSnapshot('nope'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeSessionSnapshot('{"tabs":"x"}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeSessionSnapshot('{"version":99,"activeIndex":0,"tabs":[]}'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  // -------------------------------------------------------- tab payload --
  group('tab payload', () {
    test('round-trip with pairing code (normalised)', () {
      final payload = encodeTabPayload(
        url: 'https://example.com/article',
        title: 'An Article',
        pairingCode: 'ab12-cd',
        tsMs: 1700000000000,
        iterations: 1000, // fast for tests; production default is higher
      );
      expect(payload, startsWith(kTabPayloadPrefix));
      final decoded = decodeTabPayload(payload, 'AB12 CD');
      expect(
        decoded,
        const TabPayload(
          url: 'https://example.com/article',
          title: 'An Article',
          ts: 1700000000000,
        ),
      );
    });

    test('default-iteration round-trip works', () {
      final payload = encodeTabPayload(
        url: 'https://example.com',
        title: 'T',
        pairingCode: '9876',
      );
      expect(decodeTabPayload(payload, '9876').url, 'https://example.com');
    });

    test('wrong pairing code gives a clear error', () {
      final payload = encodeTabPayload(
        url: 'https://example.com',
        title: 'T',
        pairingCode: 'right-code',
        iterations: 1000,
      );
      expect(
        () => decodeTabPayload(payload, 'wrong-code'),
        throwsA(
          predicate(
            (e) =>
                e is FormatException &&
                e.message.toString().contains('wrong pairing code'),
          ),
        ),
      );
    });

    test('tampered / malformed payloads throw; empty inputs rejected', () {
      final payload = encodeTabPayload(
        url: 'https://example.com',
        title: 'T',
        pairingCode: 'code1',
        iterations: 1000,
      );
      final tampered = '${payload.substring(0, payload.length - 4)}AAAA';
      expect(
        () => decodeTabPayload(tampered, 'code1'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeTabPayload('https://example.com', 'code1'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeTabPayload('netline-tab:!!!', 'code1'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => encodeTabPayload(url: '', title: 'T', pairingCode: 'x'),
        throwsArgumentError,
      );
      expect(
        () => encodeTabPayload(
          url: 'https://example.com',
          title: 'T',
          pairingCode: ' - ',
        ),
        throwsArgumentError,
      );
    });
  });

  // ---------------------------------------------------------- AI failover -
  group('AI provider failover', () {
    final providers = [
      const AiProvider(
        name: 'groq',
        model: 'm1',
        hasKey: true,
        quota: QuotaState.exhausted,
      ),
      const AiProvider(name: 'gemini', model: 'm2', hasKey: false),
      const AiProvider(
        name: 'openrouter',
        model: 'm3',
        hasKey: true,
        quota: QuotaState.low,
      ),
      const AiProvider(
        name: 'mistral',
        model: 'm4',
        hasKey: true,
        quota: QuotaState.ok,
      ),
    ];

    test('nextAvailable skips exhausted/keyless, prefers ok over low', () {
      expect(nextAvailableProvider(providers)?.name, 'mistral');
      expect(
        nextAvailableProvider(providers, excludeName: 'mistral')?.name,
        'openrouter',
      );
      expect(nextAvailableProvider(const []), isNull);
      expect(
        nextAvailableProvider([
          const AiProvider(name: 'x', model: 'm', hasKey: false),
        ]),
        isNull,
      );
    });

    test('markProviderExhausted returns updated copy', () {
      final updated = markProviderExhausted(providers, 'mistral');
      expect(updated.last.quota, QuotaState.exhausted);
      expect(providers.last.quota, QuotaState.ok); // original untouched
      expect(nextAvailableProvider(updated)?.name, 'openrouter');
    });

    test('HTTP error classification', () {
      expect(classifyAiHttpError(429).decision, AiErrorDecision.switchProvider);
      expect(
        classifyAiHttpError(429, retryAfterSeconds: 30).retryAfterSeconds,
        30,
      );
      expect(classifyAiHttpError(402).decision, AiErrorDecision.switchProvider);
      expect(classifyAiHttpError(401).decision, AiErrorDecision.stop);
      expect(
        classifyAiHttpError(401, hasFallback: true).decision,
        AiErrorDecision.switchProvider,
      );
      expect(classifyAiHttpError(403).reason, 'auth-error');
      expect(classifyAiHttpError(500).decision, AiErrorDecision.retrySame);
      expect(classifyAiHttpError(503).decision, AiErrorDecision.retrySame);
      expect(classifyAiHttpError(408).decision, AiErrorDecision.retrySame);
      expect(classifyAiHttpError(400).decision, AiErrorDecision.stop);
      expect(classifyAiHttpError(404).decision, AiErrorDecision.stop);
      expect(classifyAiHttpError(200).reason, 'unexpected-status');
    });
  });

  // ----------------------------------------------------------------- QR --
  group('classifyQrPayload', () {
    test('urls, bare domains, vpn links, tab payloads, text', () {
      expect(
        classifyQrPayload('https://example.com/x').kind,
        QrPayloadKind.url,
      );
      final bare = classifyQrPayload('www.example.com/path');
      expect(bare.kind, QrPayloadKind.url);
      expect(bare.value, 'https://www.example.com/path');
      expect(classifyQrPayload('example.com').value, 'https://example.com');

      for (final link in [
        'vmess://eyJkdW1teSI6dHJ1ZX0=',
        'vless://00000000-0000-0000-0000-000000000000@example.com:443',
        'trojan://dummy@example.com:443',
        'ss://ZHVtbXk=@example.com:8388',
      ]) {
        final p = classifyQrPayload(link);
        expect(p.kind, QrPayloadKind.vpnConfig, reason: link);
        expect(p.vpnScheme, isNotNull);
      }
      expect(classifyQrPayload('ss://x').vpnScheme, 'ss');

      expect(
        classifyQrPayload('netline-tab:abcDEF123').kind,
        QrPayloadKind.tabPayload,
      );
      expect(
        classifyQrPayload('hello world, plain text').kind,
        QrPayloadKind.text,
      );
      expect(classifyQrPayload('  ').kind, QrPayloadKind.text);
      expect(
        classifyQrPayload('mailto:someone@example.com').kind,
        QrPayloadKind.text,
      );
    });
  });

  // ------------------------------------------------------------ autoplay --
  group('autoplay rules', () {
    test('site rule beats global; parent domain applies to subdomains', () {
      expect(
        autoplayAllowed(
          urlOrHost: 'https://video.example.com/watch',
          globalDefault: false,
          siteRules: {'example.com': true},
        ),
        isTrue,
      );
      final parent = autoplayDecision(
        urlOrHost: 'm.video.example.com',
        globalDefault: true,
        siteRules: {'example.com': false},
      );
      expect(parent.allowed, isFalse);
      expect(parent.source, 'parent-site');

      final exact = autoplayDecision(
        urlOrHost: 'video.example.com:8443',
        globalDefault: false,
        siteRules: {'example.com': false, 'video.example.com': true},
      );
      expect(exact.allowed, isTrue);
      expect(exact.source, 'site');

      final global = autoplayDecision(
        urlOrHost: 'https://other.example.org',
        globalDefault: true,
      );
      expect(global.allowed, isTrue);
      expect(global.source, 'global');
    });
  });

  // -------------------------------------------------------- offline pages -
  group('offline pages', () {
    final pages = [
      const OfflinePage(
        url: 'https://a.example.com',
        title: 'A',
        path: '/data/offline/a.html',
        sizeBytes: 12345,
        savedAtMs: 1700000000000,
      ),
      const OfflinePage(
        url: 'https://b.example.com',
        title: 'B',
        path: '/data/offline/b.html',
        sizeBytes: 678,
        savedAtMs: 1700000001000,
      ),
    ];

    test('encode/decode round-trip and total size', () {
      final decoded = decodeOfflinePages(encodeOfflinePages(pages));
      expect(decoded, pages);
      expect(totalOfflineBytes(decoded), 12345 + 678);
    });

    test('bare list accepted; malformed entries skipped; empty ok', () {
      final decoded = decodeOfflinePages(
        '[{"url":"https://a.example.com","title":"A","path":"/x","sizeBytes":5,"savedAt":1},'
        '{"url":"","path":"/y"},{"nope":true}]',
      );
      expect(decoded, hasLength(1));
      expect(decodeOfflinePages(''), isEmpty);
      expect(
        () => decodeOfflinePages('not json'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
