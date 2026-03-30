// lib/widgets/voice_settings_panel.dart
//
// لوحة إعدادات تعمل مع Singleton VoiceAssistant.I
// - تشغيل المساعد (استماع مستمر) عبر enabled/setEnabled
// - تشغيل/إيقاف جلسة الاستماع الحالية (toggleListening)
// - وضع الصمت TTS
// - اختيار لغة الاستماع (يطبع underscores إلى hyphens)
// - اختبار النطق
// - عرض آخر ما سمعه المساعد
// - ✅ قسم اختبار سريع: "غيّر صورة الملف" و"غيّر الغلاف"

import 'package:flutter/material.dart';
import '../services/voice_assistant.dart';

class VoiceSettingsPanel extends StatefulWidget {
  const VoiceSettingsPanel({super.key});

  @override
  State<VoiceSettingsPanel> createState() => _VoiceSettingsPanelState();
}

class _VoiceSettingsPanelState extends State<VoiceSettingsPanel> {
  static const _localeItems = <Map<String, String>>[
    {'id': 'ar',     'label': 'عربية عامة (ar)'},
    {'id': 'ar-SA',  'label': 'عربية سعودية (ar-SA)'},
    {'id': 'ar-EG',  'label': 'عربية مصرية (ar-EG)'},
    {'id': 'ar-IQ',  'label': 'عربية عراقية (ar-IQ)'},
    {'id': 'en-US',  'label': 'English (en-US)'},
    {'id': 'en-GB',  'label': 'English (en-GB)'},
  ];

  String _selectedLocale = 'ar';
  bool _isListening = false;
  bool _silent = false;
  bool _enabled = false;
  String _lastHeard = '';

  String _normalizeLocale(String? id) {
    final v = (id ?? 'ar').trim();
    final hyphened = v.replaceAll('_', '-'); // en_US -> en-US
    final exists = _localeItems.any((e) => e['id'] == hyphened);
    return exists ? hyphened : 'ar';
  }

  void _pullState() {
    final va = VoiceAssistant.I;
    setState(() {
      _selectedLocale = _normalizeLocale(va.localeId);
      _isListening = va.isListening;
      _silent = va.silentMode;
      _enabled = va.enabled;
      _lastHeard = va.lastHeard;
    });
  }

  @override
  void initState() {
    super.initState();
    _pullState();
  }

  @override
  Widget build(BuildContext context) {
    final canAvatar = VoiceAssistant.I.onChangeAvatar != null;
    final canCover  = VoiceAssistant.I.onChangeCover  != null;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // تشغيل المساعد (استماع مستمر)
          SwitchListTile(
            title: const Text('تشغيل المساعد (استماع مستمر)'),
            subtitle: const Text('يعيد تشغيل الاستماع تلقائيًا بعد كل أمر'),
            value: _enabled,
            onChanged: (v) async {
              await VoiceAssistant.I.setEnabled(v);
              _pullState();
            },
          ),

          // تشغيل/إيقاف جلسة الاستماع الحالية
          ListTile(
            leading: Icon(_isListening ? Icons.mic : Icons.mic_off),
            title: Text(_isListening ? 'المساعد يستمع الآن' : 'المساعد متوقف عن الاستماع'),
            subtitle: const Text('اضغط للتبديل بين الاستماع والإيقاف (مرة واحدة)'),
            onTap: () async {
              await VoiceAssistant.I.toggleListening();
              _pullState();
            },
            trailing: Switch(
              value: _isListening,
              onChanged: (_) async {
                await VoiceAssistant.I.toggleListening();
                _pullState();
              },
            ),
          ),

          const Divider(height: 24),

          // وضع الصمت TTS
          SwitchListTile(
            title: const Text('وضع الصمت'),
            subtitle: const Text('إيقاف الردود الصوتية (TTS)'),
            value: _silent,
            onChanged: (v) {
              VoiceAssistant.I.setSilentMode(v);
              _pullState();
            },
          ),

          const SizedBox(height: 12),
          Text('لغة الاستماع', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),

          DropdownButtonFormField<String>(
            value: _selectedLocale,
            items: _localeItems
                .map((e) => DropdownMenuItem<String>(
                      value: e['id']!,
                      child: Text(e['label']!),
                    ))
                .toList(),
            onChanged: (loc) async {
              final id = _normalizeLocale(loc);
              await VoiceAssistant.I.setLocale(id);
              _selectedLocale = id;
              _pullState();
            },
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),

          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () async {
              await VoiceAssistant.I.say('هذا اختبار للنطق');
            },
            icon: const Icon(Icons.volume_up),
            label: const Text('اختبار النطق'),
          ),

          const SizedBox(height: 24),
          Text('اختبار أوامر الملف', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),

          // ملاحظة في حال عدم تسجيل callbacks (مثلاً لست على صفحة الملف)
          if (!canAvatar || !canCover)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceVariant,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('لفتح أدوات التغيير، افتح صفحة "الملف الشخصي" ليتم ربط الأوامر.'),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.of(context).pushNamed('/profile'),
                    icon: const Icon(Icons.account_circle_outlined),
                    label: const Text('افتح الملف'),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: canAvatar
                    ? () async {
                        await VoiceAssistant.I.onChangeAvatar!.call();
                        await VoiceAssistant.I.say('تم فتح تغيير صورة الملف');
                      }
                    : null,
                icon: const Icon(Icons.person),
                label: const Text('غيّر صورة الملف'),
              ),
              FilledButton.icon(
                onPressed: canCover
                    ? () async {
                        await VoiceAssistant.I.onChangeCover!.call();
                        await VoiceAssistant.I.say('تم فتح تغيير الغلاف');
                      }
                    : null,
                icon: const Icon(Icons.wallpaper),
                label: const Text('غيّر الغلاف'),
              ),
            ],
          ),

          const SizedBox(height: 24),
          Text('آخر ما تم سماعه:', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceVariant,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(_lastHeard.isEmpty ? '—' : _lastHeard),
          ),
        ],
      ),
    );
  }
}
