/// AI assistant: summarize / ask about the current page.
/// User brings their own free key (Groq / Gemini / OpenRouter); keys are
/// stored Keystore-encrypted and sent only to their own provider.
import 'package:flutter/material.dart';

import '../state.dart';
import 'common.dart';
import 'logic.dart';

class _Provider {
  const _Provider(this.id, this.label, this.models, this.keyUrl, this.stepsKey);
  final String id;
  final String label;
  final List<String> models;
  final String keyUrl;
  final String stepsKey;
}

const _providers = [
  _Provider('groq', 'Groq',
      ['llama-3.3-70b-versatile', 'llama-3.1-8b-instant', 'openai/gpt-oss-120b'],
      'https://console.groq.com/keys', 'ai_key_steps_groq'),
  _Provider('gemini', 'Google Gemini',
      ['gemini-2.5-flash', 'gemini-2.5-flash-lite', 'gemini-2.0-flash'],
      'https://aistudio.google.com/apikey', 'ai_key_steps_gemini'),
  _Provider(
      'openrouter',
      'OpenRouter',
      [
        'meta-llama/llama-3.3-70b-instruct:free',
        'google/gemini-2.0-flash-exp:free',
        'deepseek/deepseek-chat-v3-0324:free'
      ],
      'https://openrouter.ai/keys',
      'ai_key_steps_openrouter'),
];

class AiScreen extends StatefulWidget {
  const AiScreen({super.key, required this.state});
  final BrowserState state;
  @override
  State<AiScreen> createState() => _AiScreenState();
}

class _AiScreenState extends State<AiScreen> {
  BrowserState get state => widget.state;
  _Provider _provider = _providers.first;
  String _model = _providers.first.models.first;
  final _keyCtrl = TextEditingController();
  final _askCtrl = TextEditingController();
  bool _hasKey = false;
  bool _busy = false;
  String _answer = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _askCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final pid = await storeGet(state, 'ai_provider');
    final model = await storeGet(state, 'ai_model');
    if (pid != null) {
      _provider = _providers.firstWhere((p) => p.id == pid,
          orElse: () => _providers.first);
      _model = _provider.models.contains(model)
          ? model!
          : _provider.models.first;
    }
    await _refreshKeyState();
    if (mounted) setState(() {});
  }

  Future<void> _refreshKeyState() async {
    final key = await storeGetSecret(state, 'ai_key_${_provider.id}');
    _hasKey = key != null && key.isNotEmpty;
  }

  Future<void> _saveKey() async {
    final key = _keyCtrl.text.trim();
    if (key.isEmpty) return;
    await storeSetSecret(state, 'ai_key_${_provider.id}', key);
    _keyCtrl.clear();
    await _refreshKeyState();
    state.toast(tr(state, 'ai_key_saved'));
    if (mounted) setState(() {});
  }

  Future<void> _removeKey() async {
    await storeSet(state, 'ai_key_${_provider.id}', '');
    await _refreshKeyState();
    if (mounted) setState(() {});
  }

  Future<String> _pageText() async {
    try {
      final raw = await engineEval(state,
          "JSON.stringify({title:document.title,url:location.href,text:(document.body?document.body.innerText:'').slice(0,12000)})");
      if (raw == null || raw.isEmpty) return '';
      // evalActive returns a JSON string; unwrap one level if quoted.
      var s = raw;
      if (s.startsWith('"')) {
        try {
          s = (await Future.value(s)).substring(1, s.length - 1);
        } catch (_) {/* keep */}
      }
      return htmlToText(s.replaceAll(r'\n', '\n'));
    } catch (_) {
      return '';
    }
  }

  Future<void> _ask({required bool summarize}) async {
    final key = await storeGetSecret(state, 'ai_key_${_provider.id}');
    if (key == null || key.isEmpty) {
      setState(() => _error = tr(state, 'ai_no_key'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _answer = '';
    });
    try {
      final page = await _pageText();
      if (summarize && page.trim().length < 40) {
        setState(() => _error = tr(state, 'ai_page_empty'));
        return;
      }
      final langName = state.lang == 'ar' ? 'Arabic' : 'English';
      final question = summarize
          ? 'Summarize this web page in $langName: main points as short bullets, then one-line takeaway.'
          : _askCtrl.text.trim();
      if (question.isEmpty) return;
      final prompt = page.trim().isEmpty
          ? question
          : 'Current page content:\n---\n${page.substring(0, page.length > 10000 ? 10000 : page.length)}\n---\n$question\nAnswer in $langName.';
      _answer = await _callProvider(key, prompt);
    } catch (e) {
      _error = '${tr(state, 'error')}: $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _callProvider(String key, String prompt) async {
    switch (_provider.id) {
      case 'gemini':
        final res = await httpJson(
          'POST',
          'https://generativelanguage.googleapis.com/v1beta/models/$_model:generateContent',
          headers: {'x-goog-api-key': key},
          body: {
            'contents': [
              {
                'parts': [
                  {'text': prompt}
                ]
              }
            ]
          },
        );
        if (res.status != 200) {
          throw StateError('Gemini HTTP ${res.status}');
        }
        final j = res.json as Map;
        final candidates = j['candidates'] as List? ?? [];
        if (candidates.isEmpty) throw StateError('empty response');
        final parts =
            ((candidates.first as Map)['content'] as Map)['parts'] as List;
        return parts.map((p) => (p as Map)['text'] ?? '').join();
      case 'groq':
      case 'openrouter':
      default:
        final base = _provider.id == 'groq'
            ? 'https://api.groq.com/openai/v1/chat/completions'
            : 'https://openrouter.ai/api/v1/chat/completions';
        final res = await httpJson('POST', base,
            headers: {'Authorization': 'Bearer $key'},
            body: {
              'model': _model,
              'messages': [
                {'role': 'user', 'content': prompt}
              ],
            });
        if (res.status != 200) {
          throw StateError('${_provider.label} HTTP ${res.status}');
        }
        final j = res.json as Map;
        final choices = j['choices'] as List? ?? [];
        if (choices.isEmpty) throw StateError('empty response');
        return ((choices.first as Map)['message'] as Map)['content']
                ?.toString() ??
            '';
    }
  }

  @override
  Widget build(BuildContext context) {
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
                Text(tr(state, 'ai_provider'),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final p in _providers)
                      FeatureButton(
                        label: p.label,
                        filled: _provider.id == p.id,
                        onPressed: () async {
                          setState(() {
                            _provider = p;
                            _model = p.models.first;
                          });
                          await storeSet(state, 'ai_provider', p.id);
                          await storeSet(state, 'ai_model', _model);
                          await _refreshKeyState();
                          if (mounted) setState(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(tr(state, 'ai_model'),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                DropdownButton<String>(
                  value: _model,
                  isExpanded: true,
                  items: _provider.models
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (m) async {
                    if (m == null) return;
                    setState(() => _model = m);
                    await storeSet(state, 'ai_model', m);
                  },
                ),
                const SizedBox(height: 8),
                if (!_hasKey) ...[
                  Text(tr(state, 'ai_no_key'),
                      style: const TextStyle(height: 1.5)),
                  const SizedBox(height: 8),
                  Text(tr(state, _provider.stepsKey),
                      style: const TextStyle(height: 1.5)),
                  const SizedBox(height: 8),
                  FeatureButton(
                    label: tr(state, 'ai_get_key'),
                    icon: Icons.open_in_new,
                    filled: false,
                    onPressed: () => state.openTab(_provider.keyUrl),
                  ),
                  const SizedBox(height: 12),
                ] else
                  Row(children: [
                    const Icon(Icons.lock, size: 16),
                    const SizedBox(width: 6),
                    Expanded(child: Text(tr(state, 'ai_key_saved'))),
                    TextButton(
                        onPressed: _removeKey,
                        child: Text(tr(state, 'ai_remove_key'))),
                  ]),
                TextField(
                  controller: _keyCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: tr(state, 'ai_key'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                FeatureButton(
                  label: tr(state, 'save'),
                  icon: Icons.key,
                  onPressed: _saveKey,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FeatureButton(
            label: tr(state, 'ai_summarize'),
            icon: Icons.summarize_outlined,
            onPressed: _busy ? null : () => _ask(summarize: true),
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
            Row(children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 12),
              Text(tr(state, 'ai_thinking')),
            ]),
          if (_error != null)
            FeatureCard(child: Text(_error!)),
          if (_answer.isNotEmpty)
            FeatureCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(_answer,
                      style: const TextStyle(fontSize: 15, height: 1.6)),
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
      ),
    );
  }
}
