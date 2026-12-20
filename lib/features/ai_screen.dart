/// AI assistant: summarize / ask about the current page.
///
/// Providers (v1.1):
///  * Pollinations Classic — optional, keyless, free but rate-limited and
///    not guaranteed (see the in-app disclosure; requests are paced).
///  * User-key free tiers: Groq, Google Gemini, OpenRouter,
///    Cloudflare Workers AI, SambaNova. Keys are stored Keystore-encrypted
///    and sent only to their own provider. Keys are never logged.
///
/// Failover: Auto (or Pollinations) tries the keyless provider first, then
/// configured key providers in list order. A specific provider is tried
/// first, then the other key providers (the keyless provider is NOT used
/// as a silent fallback for a specific choice). 429/402 mark a provider
/// exhausted (cooldown) and switch; 401/403 switch when a fallback exists;
/// 408/5xx retry the same provider once. The answering provider is shown.
import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';
import 'v11_logic.dart';

class _Provider {
  const _Provider(
    this.id,
    this.label,
    this.models,
    this.keyUrl,
    this.stepsEn,
    this.stepsAr, {
    this.keyless = false,
  });
  final String id;
  final String label;
  final List<String> models;
  final String keyUrl;
  final String stepsEn;
  final String stepsAr;
  final bool keyless;
}

const _pollinations = _Provider(
  'pollinations',
  'Pollinations (no key)',
  ['openai-fast', 'openai'],
  'https://pollinations.ai',
  'No key needed. Free and rate-limited — see the note above.',
  'لا يحتاج مفتاحًا. مجاني ومحدود المعدل — انظر الملاحظة بالأعلى.',
  keyless: true,
);

/// Key providers in failover order.
const _keyProviders = [
  _Provider(
    'groq',
    'Groq',
    ['llama-3.3-70b-versatile', 'llama-3.1-8b-instant', 'openai/gpt-oss-120b'],
    'https://console.groq.com/keys',
    '1) Open console.groq.com  2) Sign in  3) API Keys → Create  4) Paste it here.',
    '1) افتح console.groq.com  2) سجّل الدخول  3) API Keys ثم Create  4) الصقه هنا.',
  ),
  _Provider(
    'gemini',
    'Google Gemini',
    ['gemini-2.5-flash', 'gemini-2.5-flash-lite', 'gemini-2.0-flash'],
    'https://aistudio.google.com/apikey',
    '1) Open aistudio.google.com  2) Get API key  3) Create key  4) Paste it here.',
    '1) افتح aistudio.google.com  2) Get API key  3) أنشئ مفتاحًا  4) الصقه هنا.',
  ),
  _Provider(
    'openrouter',
    'OpenRouter',
    [
      'meta-llama/llama-3.3-70b-instruct:free',
      'google/gemini-2.0-flash-exp:free',
      'deepseek/deepseek-chat-v3-0324:free',
    ],
    'https://openrouter.ai/keys',
    '1) Open openrouter.ai/keys  2) Sign in  3) Create key  4) Paste it here. Free models end with :free.',
    '1) افتح openrouter.ai/keys  2) سجّل الدخول  3) أنشئ مفتاحًا  4) الصقه هنا. النماذج المجانية تنتهي بـ :free.',
  ),
  _Provider(
    'cloudflare',
    'Cloudflare Workers AI',
    [
      '@cf/meta/llama-3.1-8b-instruct',
      '@cf/meta/llama-3.3-70b-instruct-fp8-fast',
    ],
    'https://developers.cloudflare.com/workers-ai/get-started/rest-api/',
    '1) Open dash.cloudflare.com  2) AI → Workers AI  3) Create an API token with Workers AI permission  4) Paste the token here and enter your Account ID (shown in the dashboard) below.',
    '1) افتح dash.cloudflare.com  2) AI ثم Workers AI  3) أنشئ رمز API بصلاحية Workers AI  4) الصق الرمز هنا وأدخل معرّف الحساب (يظهر في لوحة التحكم) بالأسفل.',
  ),
  _Provider(
    'sambanova',
    'SambaNova',
    ['Meta-Llama-3.3-70B-Instruct', 'Meta-Llama-3.1-8B-Instruct'],
    'https://cloud.sambanova.ai/apis',
    '1) Open cloud.sambanova.ai  2) Sign in  3) APIs → Create key  4) Paste it here.',
    '1) افتح cloud.sambanova.ai  2) سجّل الدخول  3) APIs ثم أنشئ مفتاحًا  4) الصقه هنا.',
  ),
];

const _allProviders = [_pollinations, ..._keyProviders];

/// Minimum gap between keyless Pollinations requests (its free tier is
/// roughly one request per ~45s and ~100/day per IP; not guaranteed).
const _keylessMinGap = Duration(seconds: 45);
const _keylessDailySoftCap = 100;

class _AiHttpError implements Exception {
  _AiHttpError(this.status, this.retryAfterSeconds);
  final int status;
  final int? retryAfterSeconds;
  @override
  String toString() => 'HTTP $status';
}

class _Candidate {
  _Candidate(this.provider, this.model, this.key);
  final _Provider provider;
  final String model;
  final String key; // '' for keyless; never logged
}

class AiScreen extends StatefulWidget {
  const AiScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<AiScreen> createState() => _AiScreenState();
}

class _AiScreenState extends State<AiScreen> {
  BrowserState get state => widget.state;
  bool get _ar => state.lang == 'ar';
  String _t(String en, String ar) => _ar ? ar : en;

  /// 'auto' or a provider id. Default for new installs: auto (keyless
  /// first, then any configured key providers).
  String _selected = 'auto';
  final Map<String, String> _models = {};
  final Map<String, bool> _hasKey = {};
  final Map<String, int> _cooldownUntilMs = {};
  final Set<String> _sessionExhausted = {};
  final _keyCtrl = TextEditingController();
  final _customModelCtrl = TextEditingController();
  final _cfAccountCtrl = TextEditingController();
  final _askCtrl = TextEditingController();
  bool _busy = false;
  String _answer = '';
  String? _answeredBy;
  String? _error;
  final List<String> _notes = [];

  _Provider? get _selectedProvider {
    for (final p in _allProviders) {
      if (p.id == _selected) return p;
    }
    return null; // auto
  }

  String _modelFor(_Provider p) {
    final m = _models[p.id];
    return (m != null && m.isNotEmpty) ? m : p.models.first;
  }

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _customModelCtrl.dispose();
    _cfAccountCtrl.dispose();
    _askCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final pid = await storeGet(state, 'ai_provider');
    if (pid == 'auto' || _allProviders.any((p) => p.id == pid)) {
      _selected = pid!;
    }
    // Legacy single model pref applies to the selected provider.
    final legacyModel = await storeGet(state, 'ai_model');
    for (final p in _allProviders) {
      var m = await storeGet(state, 'ai_model_${p.id}');
      if ((m == null || m.isEmpty) && p.id == _selected) m = legacyModel;
      if (m != null && m.isNotEmpty) _models[p.id] = m;
      if (!p.keyless) {
        final key = await storeGetSecret(state, 'ai_key_${p.id}');
        _hasKey[p.id] = key != null && key.isNotEmpty;
      }
      final cd = int.tryParse(
        await storeGet(state, 'ai_cooldown_until_${p.id}') ?? '',
      );
      if (cd != null && cd > DateTime.now().millisecondsSinceEpoch) {
        _cooldownUntilMs[p.id] = cd;
      }
    }
    _cfAccountCtrl.text = await storeGet(state, 'ai_cf_account') ?? '';
    _syncCustomModelField();
    if (mounted) setState(() {});
  }

  void _syncCustomModelField() {
    final p = _selectedProvider;
    if (p == null) {
      _customModelCtrl.text = '';
      return;
    }
    final m = _modelFor(p);
    _customModelCtrl.text = p.models.contains(m) ? '' : m;
  }

  Future<void> _select(String id) async {
    setState(() => _selected = id);
    _syncCustomModelField();
    await storeSet(state, 'ai_provider', id);
    final p = _selectedProvider;
    if (p != null) await storeSet(state, 'ai_model', _modelFor(p));
  }

  Future<void> _saveKey() async {
    final p = _selectedProvider;
    if (p == null || p.keyless) return;
    final key = _keyCtrl.text.trim();
    if (key.isEmpty) return;
    await storeSetSecret(state, 'ai_key_${p.id}', key);
    _keyCtrl.clear();
    _hasKey[p.id] = true;
    _sessionExhausted.remove(p.id);
    state.toast(tr(state, 'ai_key_saved'));
    if (mounted) setState(() {});
  }

  Future<void> _removeKey() async {
    final p = _selectedProvider;
    if (p == null || p.keyless) return;
    await storeSet(state, 'ai_key_${p.id}', '');
    _hasKey[p.id] = false;
    if (mounted) setState(() {});
  }

  Future<void> _clearCooldowns() async {
    for (final p in _allProviders) {
      await storeSet(state, 'ai_cooldown_until_${p.id}', '');
    }
    _cooldownUntilMs.clear();
    _sessionExhausted.clear();
    if (mounted) setState(() {});
  }

  bool _inCooldown(String id) {
    if (_sessionExhausted.contains(id)) return true;
    final until = _cooldownUntilMs[id];
    return until != null && until > DateTime.now().millisecondsSinceEpoch;
  }

  Future<void> _markCooldown(String id, Duration d) async {
    final until = DateTime.now().add(d).millisecondsSinceEpoch;
    _cooldownUntilMs[id] = until;
    await storeSet(state, 'ai_cooldown_until_$id', '$until');
  }

  Future<String> _pageText() async {
    try {
      final raw = await engineEval(
        state,
        "JSON.stringify({title:document.title,url:location.href,text:(document.body?document.body.innerText:'').slice(0,12000)})",
      );
      if (raw == null || raw.isEmpty) return '';
      var s = raw;
      if (s.startsWith('"')) {
        try {
          s = s.substring(1, s.length - 1);
        } catch (_) {
          /* keep */
        }
      }
      return htmlToText(s.replaceAll(r'\n', '\n'));
    } catch (_) {
      return '';
    }
  }

  /// Ordered candidates for the current selection, filtered to usable
  /// providers (keyless, or key present; not in cooldown). Uses
  /// v11_logic's nextAvailableProvider/markProviderExhausted to order.
  Future<List<_Candidate>> _buildChain() async {
    final List<_Provider> order;
    if (_selected == 'auto' || _selected == _pollinations.id) {
      order = _allProviders;
    } else {
      final first = _selectedProvider!;
      order = [first, ..._keyProviders.where((p) => p.id != first.id)];
    }
    final usable = <_Provider>[];
    final keys = <String, String>{};
    for (final p in order) {
      if (_inCooldown(p.id)) continue;
      if (p.keyless) {
        usable.add(p);
        keys[p.id] = '';
      } else {
        final key = await storeGetSecret(state, 'ai_key_${p.id}');
        if (key != null && key.isNotEmpty) {
          if (p.id == 'cloudflare' &&
              (await storeGet(state, 'ai_cf_account') ?? '').trim().isEmpty) {
            continue; // token without account id cannot call the API
          }
          usable.add(p);
          keys[p.id] = key;
        }
      }
    }
    // Order through v11 failover helpers (quota ok first, list order kept).
    var pool = usable
        .map(
          (p) => AiProvider(
            name: p.id,
            model: _modelFor(p),
            hasKey: true,
            quota: QuotaState.ok,
          ),
        )
        .toList();
    final byId = {for (final p in usable) p.id: p};
    final chain = <_Candidate>[];
    while (true) {
      final next = nextAvailableProvider(pool);
      if (next == null) break;
      final p = byId[next.name]!;
      chain.add(_Candidate(p, _modelFor(p), keys[p.id] ?? ''));
      pool = markProviderExhausted(pool, next.name);
    }
    return chain;
  }

  /// Seconds to wait before the next keyless request (0 = may send now).
  Future<int> _keylessWaitSeconds() async {
    final last = int.tryParse(
      await storeGet(state, 'ai_pollinations_last_ms') ?? '',
    );
    if (last == null) return 0;
    final elapsedMs = DateTime.now().millisecondsSinceEpoch - last;
    final remainMs = _keylessMinGap.inMilliseconds - elapsedMs;
    return remainMs <= 0 ? 0 : (remainMs / 1000).ceil();
  }

  Future<int> _keylessTodayCount() async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (await storeGet(state, 'ai_pollinations_day') != today) return 0;
    return int.tryParse(await storeGet(state, 'ai_pollinations_count') ?? '') ??
        0;
  }

  Future<void> _noteKeylessRequest() async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final count = await _keylessTodayCount() + 1;
    await storeSet(state, 'ai_pollinations_day', today);
    await storeSet(state, 'ai_pollinations_count', '$count');
    await storeSet(
      state,
      'ai_pollinations_last_ms',
      '${DateTime.now().millisecondsSinceEpoch}',
    );
  }

  String _reasonText(String reason, int status) => switch (reason) {
    'rate-limited' => _t(
      'rate-limited (HTTP $status)',
      'تجاوز حد المعدل (HTTP $status)',
    ),
    'quota-exhausted' => _t(
      'quota/credits exhausted (HTTP $status)',
      'نفدت الحصة/الرصيد (HTTP $status)',
    ),
    'auth-error' => _t(
      'key rejected (HTTP $status) — check the key',
      'رُفض المفتاح (HTTP $status) — تحقق من المفتاح',
    ),
    'transient-server-error' => _t(
      'temporary server error (HTTP $status)',
      'خطأ خادم مؤقت (HTTP $status)',
    ),
    'bad-request' => _t(
      'request/model rejected (HTTP $status) — try another model',
      'رُفض الطلب/النموذج (HTTP $status) — جرّب نموذجًا آخر',
    ),
    _ => 'HTTP $status',
  };

  /// Send [prompt] through the failover chain. Returns (text, provider).
  Future<(String, String)> _sendWithFailover(String prompt) async {
    final chain = await _buildChain();
    if (chain.isEmpty) {
      throw StateError(
        _t(
          'No provider available: add a free key below, choose Auto/Pollinations, or clear provider cooldowns.',
          'لا يوجد مزوّد متاح: أضف مفتاحًا مجانيًا بالأسفل، أو اختر تلقائي/Pollinations، أو امسح فترات انتظار المزوّدين.',
        ),
      );
    }
    Object? lastError;
    for (var i = 0; i < chain.length; i++) {
      final c = chain[i];
      final hasFallback = i < chain.length - 1;
      if (c.provider.keyless) {
        final todayCount = await _keylessTodayCount();
        if (todayCount >= _keylessDailySoftCap) {
          _notes.add(
            _t(
              'Pollinations: ~$_keylessDailySoftCap keyless requests already sent from this device today; skipping it.',
              'Pollinations: أُرسل نحو $_keylessDailySoftCap طلب بلا مفتاح من هذا الجهاز اليوم؛ يتم تخطّيه.',
            ),
          );
          if (mounted) setState(() {});
          continue;
        }
        final wait = await _keylessWaitSeconds();
        if (wait > 0) {
          if (hasFallback) {
            _notes.add(
              _t(
                'Pollinations is paced (~45s between free requests; ${wait}s left) — using the next provider instead.',
                'Pollinations مُقيّد الإيقاع (نحو 45 ثانية بين الطلبات المجانية؛ تبقّى $wait ثانية) — يُستخدم المزوّد التالي بدلًا منه.',
              ),
            );
            if (mounted) setState(() {});
            continue;
          }
          // No fallback: wait it out with a visible countdown.
          for (var s = wait; s > 0; s--) {
            if (!mounted) throw StateError('cancelled');
            setState(() => _error = null);
            _notes
              ..removeWhere((n) => n.startsWith('⏳'))
              ..add(
                _t(
                  '⏳ Waiting ${s}s for the free keyless rate limit…',
                  '⏳ انتظار $s ثانية لحد المعدل المجاني بلا مفتاح…',
                ),
              );
            setState(() {});
            await Future<void>.delayed(const Duration(seconds: 1));
          }
          _notes.removeWhere((n) => n.startsWith('⏳'));
        }
        await _noteKeylessRequest();
      }
      var retried = false;
      while (true) {
        try {
          final text = await _callOne(c, prompt);
          return (text, '${c.provider.label} · ${c.model}');
        } on _AiHttpError catch (e) {
          lastError = e;
          final cls = classifyAiHttpError(
            e.status,
            retryAfterSeconds: e.retryAfterSeconds,
            hasFallback: hasFallback,
          );
          if (cls.decision == AiErrorDecision.retrySame && !retried) {
            retried = true;
            await Future<void>.delayed(const Duration(seconds: 2));
            continue;
          }
          if (cls.decision == AiErrorDecision.switchProvider ||
              (cls.decision == AiErrorDecision.retrySame && hasFallback)) {
            // Exhausted for a while: 402 until end of day, 429 for
            // Retry-After (or 15 min), auth for this session only.
            if (e.status == 402) {
              final now = DateTime.now();
              final endOfDay = DateTime(now.year, now.month, now.day + 1);
              await _markCooldown(c.provider.id, endOfDay.difference(now));
            } else if (e.status == 429) {
              final secs = e.retryAfterSeconds ?? 15 * 60;
              await _markCooldown(
                c.provider.id,
                Duration(seconds: secs < 45 ? 45 : secs),
              );
            } else if (e.status == 401 || e.status == 403) {
              _sessionExhausted.add(c.provider.id);
            }
            _notes.add(
              _t(
                '${c.provider.label}: ${_reasonText(cls.reason, e.status)}${e.retryAfterSeconds != null ? ' (Retry-After ${e.retryAfterSeconds}s)' : ''} — switching provider.',
                '${c.provider.label}: ${_reasonText(cls.reason, e.status)}${e.retryAfterSeconds != null ? ' (Retry-After ${e.retryAfterSeconds} ثانية)' : ''} — التبديل لمزوّد آخر.',
              ),
            );
            if (mounted) setState(() {});
            break; // next candidate
          }
          // stop: bad request/model or auth with no fallback.
          throw StateError(
            '${c.provider.label}: ${_reasonText(cls.reason, e.status)}',
          );
        } catch (e) {
          // Network/other failure: one retry, then switch if possible.
          lastError = e;
          if (!retried) {
            retried = true;
            await Future<void>.delayed(const Duration(seconds: 2));
            continue;
          }
          if (hasFallback) {
            _notes.add(
              _t(
                '${c.provider.label}: connection failed — switching provider.',
                '${c.provider.label}: فشل الاتصال — التبديل لمزوّد آخر.',
              ),
            );
            if (mounted) setState(() {});
            break;
          }
          rethrow;
        }
      }
    }
    throw StateError(
      _t(
        'All available providers failed${lastError != null ? ' (last: $lastError)' : ''}. Wait and retry, or add another free key.',
        'فشلت كل المزوّدات المتاحة${lastError != null ? ' (الأخير: $lastError)' : ''}. انتظر وأعد المحاولة، أو أضف مفتاحًا مجانيًا آخر.',
      ),
    );
  }

  String _openAiContent(dynamic j) {
    if (j is! Map) throw StateError('empty response');
    final choices = j['choices'] as List? ?? [];
    if (choices.isEmpty) throw StateError('empty response');
    final content = ((choices.first as Map)['message'] as Map?)?['content'];
    if (content is List) {
      return content
          .map((p) => p is Map ? (p['text'] ?? '') : p)
          .join()
          .toString();
    }
    return content?.toString() ?? '';
  }

  Future<String> _callOne(_Candidate c, String prompt) async {
    final messages = [
      {'role': 'user', 'content': prompt},
    ];
    // maxRetries: 0 — failover above owns retry/switch decisions, so a
    // 429 must surface immediately instead of backing off inside httpJson.
    switch (c.provider.id) {
      case 'pollinations':
        // Documented OpenAI-compatible endpoint, no key.
        final res = await httpJson(
          'POST',
          'https://text.pollinations.ai/openai',
          body: {'model': c.model, 'messages': messages},
          maxRetries: 0,
          timeout: const Duration(seconds: 60),
        );
        if (res.status != 200) {
          throw _AiHttpError(
            res.status,
            int.tryParse(res.headers['retry-after'] ?? ''),
          );
        }
        final j = res.json;
        if (j is Map && j['choices'] != null) return _openAiContent(j);
        // Some responses are plain text.
        if (res.body.trim().isNotEmpty && j == null) return res.body.trim();
        throw StateError('empty response');
      case 'gemini':
        final res = await httpJson(
          'POST',
          'https://generativelanguage.googleapis.com/v1beta/models/${c.model}:generateContent',
          headers: {'x-goog-api-key': c.key},
          body: {
            'contents': [
              {
                'parts': [
                  {'text': prompt},
                ],
              },
            ],
          },
          maxRetries: 0,
          timeout: const Duration(seconds: 60),
        );
        if (res.status != 200) {
          throw _AiHttpError(
            res.status,
            int.tryParse(res.headers['retry-after'] ?? ''),
          );
        }
        final j = res.json as Map;
        final candidates = j['candidates'] as List? ?? [];
        if (candidates.isEmpty) throw StateError('empty response');
        final parts =
            ((candidates.first as Map)['content'] as Map)['parts'] as List;
        return parts.map((p) => (p as Map)['text'] ?? '').join();
      case 'cloudflare':
        final account = (await storeGet(state, 'ai_cf_account') ?? '').trim();
        final res = await httpJson(
          'POST',
          'https://api.cloudflare.com/client/v4/accounts/$account/ai/run/${c.model}',
          headers: {'Authorization': 'Bearer ${c.key}'},
          body: {'messages': messages},
          maxRetries: 0,
          timeout: const Duration(seconds: 60),
        );
        if (res.status != 200) {
          throw _AiHttpError(
            res.status,
            int.tryParse(res.headers['retry-after'] ?? ''),
          );
        }
        final j = res.json;
        if (j is Map) {
          final result = j['result'];
          if (result is Map) {
            if (result['response'] != null) {
              return result['response'].toString();
            }
            if (result['choices'] != null) return _openAiContent(result);
          }
        }
        throw StateError('empty response');
      default: // groq, openrouter, sambanova — OpenAI-compatible
        final base = switch (c.provider.id) {
          'groq' => 'https://api.groq.com/openai/v1/chat/completions',
          'sambanova' => 'https://api.sambanova.ai/v1/chat/completions',
          _ => 'https://openrouter.ai/api/v1/chat/completions',
        };
        final res = await httpJson(
          'POST',
          base,
          headers: {'Authorization': 'Bearer ${c.key}'},
          body: {'model': c.model, 'messages': messages},
          maxRetries: 0,
          timeout: const Duration(seconds: 60),
        );
        if (res.status != 200) {
          throw _AiHttpError(
            res.status,
            int.tryParse(res.headers['retry-after'] ?? ''),
          );
        }
        return _openAiContent(res.json);
    }
  }

  Future<void> _ask({required bool summarize}) async {
    setState(() {
      _busy = true;
      _error = null;
      _answer = '';
      _answeredBy = null;
      _notes.clear();
    });
    try {
      final page = await _pageText();
      if (summarize && page.trim().length < 40) {
        setState(() => _error = tr(state, 'ai_page_empty'));
        return;
      }
      final langName = _ar ? 'Arabic' : 'English';
      final question = summarize
          ? 'Summarize this web page in $langName: main points as short bullets, then one-line takeaway.'
          : _askCtrl.text.trim();
      if (question.isEmpty) return;
      final prompt = page.trim().isEmpty
          ? question
          : 'Current page content:\n---\n${page.substring(0, page.length > 10000 ? 10000 : page.length)}\n---\n$question\nAnswer in $langName.';
      final (text, by) = await _sendWithFailover(prompt);
      _answer = text;
      _answeredBy = by;
    } catch (e) {
      _error = e is StateError ? e.message : '${tr(state, 'error')}: $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _error = null;
      _notes.clear();
    });
    try {
      final (text, by) = await _sendWithFailover('Reply with exactly: OK');
      _answer = text;
      _answeredBy = by;
      state.toast(_t('Provider works: $by', 'المزوّد يعمل: $by'));
    } catch (e) {
      _error = e is StateError ? e.message : '${tr(state, 'error')}: $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _disclosureCard() => FeatureCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.info_outline, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _t(
                  'Free keyless AI (Pollinations Classic)',
                  'ذكاء مجاني بلا مفتاح (Pollinations Classic)',
                ),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _t(
            'Optional and free, no key or account. It is rate-limited: roughly one request every ~45 seconds and ~100 requests/day per IP address, and it may slow down, stop, or change at any time — it is not guaranteed. Netline paces keyless requests for you and switches to your key providers when it is limited. Your question and the page text you ask about are sent to Pollinations; never send passwords, codes, or other sensitive data to any AI provider.',
            'اختياري ومجاني، بلا مفتاح أو حساب. وهو محدود المعدل: نحو طلب واحد كل 45 ثانية تقريبًا و100 طلب/يوم لكل عنوان IP، وقد يبطأ أو يتوقف أو يتغيّر في أي وقت — ليس مضمونًا. يقيّد Netline إيقاع الطلبات بلا مفتاح نيابة عنك ويبدّل لمزوّدي مفاتيحك عند التقييد. يُرسل سؤالك ونص الصفحة التي تسأل عنها إلى Pollinations؛ لا ترسل أبدًا كلمات مرور أو رموزًا أو بيانات حساسة لأي مزوّد ذكاء اصطناعي.',
          ),
          style: const TextStyle(height: 1.5),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = _selectedProvider;
    final anyCooldown =
        _cooldownUntilMs.isNotEmpty || _sessionExhausted.isNotEmpty;
    return FeatureScaffold(
      state: state,
      titleKey: 'ai_title',
      child: ListView(
        physics: listPhysics,
        padding: const EdgeInsets.all(16),
        children: [
          FeatureCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(state, 'ai_provider'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FeatureButton(
                      label: _t('Auto', 'تلقائي'),
                      filled: _selected == 'auto',
                      onPressed: () => _select('auto'),
                    ),
                    for (final prov in _allProviders)
                      FeatureButton(
                        label: prov.label,
                        filled: _selected == prov.id,
                        onPressed: () => _select(prov.id),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _selected == 'auto'
                      ? _t(
                          'Auto: Pollinations (no key) first, then your configured key providers in order (Groq → Gemini → OpenRouter → Cloudflare → SambaNova) when one is limited.',
                          'تلقائي: Pollinations (بلا مفتاح) أولًا، ثم مزوّدو مفاتيحك المهيّأة بالترتيب (Groq ← Gemini ← OpenRouter ← Cloudflare ← SambaNova) عند تقييد أحدهم.',
                        )
                      : _selected == _pollinations.id
                      ? _t(
                          'Pollinations first, then your configured key providers if it is limited.',
                          'Pollinations أولًا، ثم مزوّدو مفاتيحك المهيّأة إن قُيّد.',
                        )
                      : _t(
                          '${p!.label} first, then your other key providers if it is limited. The keyless provider is not used for this choice.',
                          '${p.label} أولًا، ثم مزوّدو مفاتيحك الآخرون إن قُيّد. لا يُستخدم المزوّد بلا مفتاح مع هذا الاختيار.',
                        ),
                  style: const TextStyle(height: 1.5, fontSize: 13),
                ),
                if (anyCooldown) ...[
                  const SizedBox(height: 8),
                  Text(
                    _t(
                      'Some providers are in cooldown after a quota/rate/auth error and are skipped until it ends.',
                      'بعض المزوّدات في فترة انتظار بعد خطأ حصة/معدل/مفتاح وتُتخطّى حتى تنتهي.',
                    ),
                    style: const TextStyle(height: 1.5, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  FeatureButton(
                    label: _t(
                      'Clear provider cooldowns',
                      'مسح فترات انتظار المزوّدين',
                    ),
                    icon: Icons.restart_alt,
                    filled: false,
                    onPressed: _busy ? null : _clearCooldowns,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_selected == 'auto' || _selected == _pollinations.id) ...[
            _disclosureCard(),
            const SizedBox(height: 16),
          ],
          if (p == null)
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t('Your key providers', 'مزوّدو مفاتيحك'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  for (final prov in _keyProviders)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Icon(
                            _hasKey[prov.id] == true
                                ? Icons.check_circle_outline
                                : Icons.circle_outlined,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(prov.label)),
                          Text(
                            _hasKey[prov.id] == true
                                ? _t('key saved', 'المفتاح محفوظ')
                                : _t('no key', 'لا مفتاح'),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    _t(
                      'Tap a provider above to add its free key. Keys stay encrypted on this device and go only to their provider.',
                      'اضغط مزوّدًا بالأعلى لإضافة مفتاحه المجاني. تبقى المفاتيح مشفّرة على هذا الجهاز وتذهب لمزوّدها فقط.',
                    ),
                    style: const TextStyle(height: 1.5, fontSize: 13),
                  ),
                ],
              ),
            )
          else
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(state, 'ai_model'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  DropdownButton<String>(
                    value: p.models.contains(_modelFor(p))
                        ? _modelFor(p)
                        : null,
                    hint: Text(_modelFor(p)),
                    isExpanded: true,
                    items: p.models
                        .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                        .toList(),
                    onChanged: (m) async {
                      if (m == null) return;
                      setState(() => _models[p.id] = m);
                      _syncCustomModelField();
                      await storeSet(state, 'ai_model_${p.id}', m);
                      await storeSet(state, 'ai_model', m);
                    },
                  ),
                  TextField(
                    controller: _customModelCtrl,
                    decoration: InputDecoration(
                      labelText: _t(
                        'Custom model (optional)',
                        'نموذج مخصص (اختياري)',
                      ),
                      hintText: _t(
                        'Overrides the list above when saved',
                        'يتجاوز القائمة بالأعلى عند الحفظ',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FeatureButton(
                    label: _t('Save custom model', 'حفظ النموذج المخصص'),
                    icon: Icons.tune,
                    filled: false,
                    onPressed: () async {
                      final m = _customModelCtrl.text.trim();
                      if (m.isEmpty) return;
                      setState(() => _models[p.id] = m);
                      await storeSet(state, 'ai_model_${p.id}', m);
                      await storeSet(state, 'ai_model', m);
                      state.toast(tr(state, 'ai_key_saved'));
                    },
                  ),
                  const SizedBox(height: 12),
                  if (p.keyless)
                    Text(
                      _t(p.stepsEn, p.stepsAr),
                      style: const TextStyle(height: 1.5),
                    )
                  else ...[
                    if (_hasKey[p.id] != true) ...[
                      Text(
                        tr(state, 'ai_no_key'),
                        style: const TextStyle(height: 1.5),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _t(p.stepsEn, p.stepsAr),
                        style: const TextStyle(height: 1.5),
                      ),
                      const SizedBox(height: 8),
                      FeatureButton(
                        label: tr(state, 'ai_get_key'),
                        icon: Icons.open_in_new,
                        filled: false,
                        onPressed: () => state.openTab(p.keyUrl),
                      ),
                      const SizedBox(height: 12),
                    ] else
                      Row(
                        children: [
                          const Icon(Icons.lock, size: 16),
                          const SizedBox(width: 6),
                          Expanded(child: Text(tr(state, 'ai_key_saved'))),
                          TextButton(
                            onPressed: _removeKey,
                            child: Text(tr(state, 'ai_remove_key')),
                          ),
                        ],
                      ),
                    TextField(
                      controller: _keyCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: tr(state, 'ai_key'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (p.id == 'cloudflare') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _cfAccountCtrl,
                        decoration: InputDecoration(
                          labelText: _t(
                            'Cloudflare Account ID',
                            'معرّف حساب Cloudflare',
                          ),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    FeatureButton(
                      label: tr(state, 'save'),
                      icon: Icons.key,
                      onPressed: () async {
                        final hadKeyText = _keyCtrl.text.trim().isNotEmpty;
                        if (p.id == 'cloudflare') {
                          await storeSet(
                            state,
                            'ai_cf_account',
                            _cfAccountCtrl.text.trim(),
                          );
                        }
                        await _saveKey();
                        if (!hadKeyText && p.id == 'cloudflare') {
                          state.toast(
                            _t('Account ID saved', 'حُفظ معرّف الحساب'),
                          );
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FeatureButton(
                label: tr(state, 'ai_summarize'),
                icon: Icons.summarize_outlined,
                onPressed: _busy ? null : () => _ask(summarize: true),
              ),
              FeatureButton(
                label: _t('Test provider', 'اختبار المزوّد'),
                icon: Icons.network_check,
                filled: false,
                onPressed: _busy ? null : _test,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _askCtrl,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText: tr(state, 'ai_ask_hint'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FeatureButton(
                label: tr(state, 'ai_send'),
                icon: Icons.send,
                onPressed: _busy ? null : () => _ask(summarize: false),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_busy)
            Row(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(width: 12),
                Text(tr(state, 'ai_thinking')),
              ],
            ),
          for (final note in _notes) ...[
            const SizedBox(height: 8),
            FeatureCard(child: Text(note, style: const TextStyle(height: 1.5))),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            FeatureCard(child: Text(_error!)),
          ],
          if (_answer.isNotEmpty) ...[
            const SizedBox(height: 8),
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_answeredBy != null) ...[
                    Text(
                      _t(
                        'Answered by $_answeredBy',
                        'أجاب بواسطة $_answeredBy',
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  SelectableText(
                    _answer,
                    style: const TextStyle(fontSize: 15, height: 1.6),
                  ),
                  const SizedBox(height: 8),
                  FeatureButton(
                    label: tr(state, 'copy'),
                    icon: Icons.copy,
                    filled: false,
                    onPressed: () => copyText(state, _answer),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
