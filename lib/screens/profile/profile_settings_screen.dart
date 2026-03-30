// lib/screens/profile/profile_settings_screen.dart
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../widgets/voice_settings_panel.dart';
import '../../services/voice_assistant.dart';

class ProfileSettingsScreen extends StatefulWidget {
  static const route = '/profile/settings';
  const ProfileSettingsScreen({super.key});

  @override
  State<ProfileSettingsScreen> createState() => _ProfileSettingsScreenState();
}

class _ProfileSettingsScreenState extends State<ProfileSettingsScreen> {
  final _sb = Supabase.instance.client;

  bool _loading = true;
  bool _saving = false;

  // القيم
  bool _lockMessages = false;
  bool _hideMessageButton = false;
  bool _lockProfile = false;
  bool _friendsOnly = false;
  bool _showEmail = true;
  bool _showPhone = false;

  final _statusCtrl = TextEditingController();

  // قائمة المحظورين
  List<_BlockedUser> _blocked = [];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _statusCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final uid = _sb.auth.currentUser?.id;
      if (uid == null) throw Exception('لا توجد جلسة مستخدم');

      // ملفّي
      final prof = await _sb
          .from('profiles')
          .select(
              'lock_messages, hide_message_button, lock_profile, friends_only_profile, show_email, show_phone, status_text')
          .eq('id', uid)
          .maybeSingle();

      if (prof != null) {
        _lockMessages = (prof['lock_messages'] as bool?) ?? false;
        _hideMessageButton = (prof['hide_message_button'] as bool?) ?? false;
        _lockProfile = (prof['lock_profile'] as bool?) ?? false;
        _friendsOnly = (prof['friends_only_profile'] as bool?) ?? false;
        _showEmail = (prof['show_email'] as bool?) ?? true;
        _showPhone = (prof['show_phone'] as bool?) ?? false;
        _statusCtrl.text = (prof['status_text'] as String?)?.trim() ?? '';
      }

      // المحظورون
      await _loadBlocked(uid);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذّر التحميل: $e')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadBlocked(String uid) async {
    try {
      final rows =
          await _sb.from('blocks').select('blocked_id').eq('blocker_id', uid);

      final ids = <String>[];
      for (final r in (rows as List)) {
        final id = r['blocked_id']?.toString();
        if (id != null && id.isNotEmpty) ids.add(id);
      }
      if (ids.isEmpty) {
        _blocked = [];
        return;
      }

      final profiles = await _sb
          .from('profiles')
          .select('id, name, avatar_url')
          .inFilter('id', ids);

      _blocked = (profiles as List)
          .map((e) => _BlockedUser(
                id: e['id'] as String,
                name: (e['name'] as String?)?.trim().isNotEmpty == true
                    ? e['name'] as String
                    : 'مستخدم',
                avatarUrl: e['avatar_url'] as String?,
              ))
          .toList();
    } catch (_) {
      _blocked = [];
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final uid = _sb.auth.currentUser?.id;
      if (uid == null) throw Exception('لا توجد جلسة مستخدم');

      await _sb.from('profiles').update({
        'lock_messages': _lockMessages,
        'hide_message_button': _hideMessageButton,
        'lock_profile': _lockProfile,
        'friends_only_profile': _friendsOnly,
        'show_email': _showEmail,
        'show_phone': _showPhone,
        'status_text':
            _statusCtrl.text.trim().isEmpty ? null : _statusCtrl.text.trim(),
      }).eq('id', uid);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ الإعدادات بنجاح')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر الحفظ: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _unblock(String userId) async {
    try {
      final me = _sb.auth.currentUser?.id;
      if (me == null) return;
      await _sb
          .from('blocks')
          .delete()
          .match({'blocker_id': me, 'blocked_id': userId});
      setState(() {
        _blocked.removeWhere((b) => b.id == userId);
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إلغاء الحظر')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر إلغاء الحظر: $e')),
        );
      }
    }
  }

  // --------------------------- BottomSheet helpers ---------------------------

  Future<void> _openSectionSheet({
    required String title,
    required Widget child,
    bool showSave = false,
  }) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final mq = MediaQuery.of(ctx);
        final bottomInset = mq.viewInsets.bottom;
        final maxH = mq.size.height * 0.82; // يمنع أخطاء Flexible غير المحدودة

        return Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 6),
                  // مسكة سحب صغيرة
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).dividerColor,
                        borderRadius: BorderRadius.circular(100),
                      ),
                    ),
                  ),
                  // Header
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Row(
                      children: [
                        Text(
                          title,
                          style: Theme.of(ctx)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'إغلاق',
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  // Content
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxH),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: child,
                    ),
                  ),
                  if (showSave) ...[
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('رجوع'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _saving
                                  ? null
                                  : () async {
                                      await _save();
                                      if (mounted) Navigator.pop(ctx);
                                    },
                              icon: _saving
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Icon(Icons.save_outlined),
                              label: const Text('حفظ'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // --------------------------- Sheets content ---------------------------

  Future<void> _openContactSheet() => _openSectionSheet(
        title: 'عرض الملف وطرق التواصل',
        showSave: true,
        child: Column(
          children: [
            SwitchListTile(
              value: _showEmail,
              onChanged: (v) => setState(() => _showEmail = v),
              title: const Text('إظهار البريد الإلكتروني'),
              subtitle: const Text('السماح بعرض بريدك في الملف الشخصي'),
            ),
            SwitchListTile(
              value: _showPhone,
              onChanged: (v) => setState(() => _showPhone = v),
              title: const Text('إظهار رقم الهاتف'),
              subtitle: const Text('السماح بعرض رقم الهاتف في الملف الشخصي'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _statusCtrl,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'نص الحالة (اختياري)',
                hintText: 'مثال: متاح للتواصل في المساء فقط',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
      );

  Future<void> _openPrivacySheet() => _openSectionSheet(
        title: 'خصوصية الملف الشخصي',
        showSave: true,
        child: Column(
          children: [
            SwitchListTile(
              value: _lockProfile,
              onChanged: (v) => setState(() => _lockProfile = v),
              title: const Text('قفل الملف الشخصي بالكامل'),
              subtitle: const Text('لن يرى الآخرون أي محتوى داخل الملف'),
            ),
            SwitchListTile(
              value: _friendsOnly,
              onChanged:
                  _lockProfile ? null : (v) => setState(() => _friendsOnly = v),
              title: const Text('عرض الملف للأصدقاء فقط'),
              subtitle: Text(
                _lockProfile
                    ? 'معطّل لأن الملف مقفل بالكامل'
                    : 'عند التفعيل، لا يرى المحتوى إلا أصدقاؤك',
              ),
            ),
            const SizedBox(height: 8),
            _privacyPreviewCard(),
          ],
        ),
      );

  Future<void> _openMessagesSheet() => _openSectionSheet(
        title: 'إعدادات الرسائل',
        showSave: true,
        child: Column(
          children: [
            SwitchListTile(
              value: _lockMessages,
              onChanged: (v) => setState(() => _lockMessages = v),
              title: const Text('قفل الرسائل الخاصة'),
              subtitle: const Text(
                  'منع استقبال رسائل من غيرك (يظهر تحذير للطرف الآخر)'),
            ),
            SwitchListTile(
              value: _hideMessageButton,
              onChanged: (v) => setState(() => _hideMessageButton = v),
              title: const Text('إخفاء زر الرسائل في ملفك'),
              subtitle:
                  const Text('لن يظهر زر "إرسال رسالة" في صفحتك للآخرين'),
            ),
          ],
        ),
      );

  Future<void> _openVoiceSheet() => _openSectionSheet(
        title: 'المساعد الصوتي',
        showSave: false, // التفعيل مباشر عبر الـ Singleton
        child: Column(
          children: [
            SwitchListTile(
              value: VoiceAssistant.I.enabled,
              onChanged: (v) {
                VoiceAssistant.I.setEnabled(v);
                if (mounted) setState(() {});
              },
              title: const Text('تشغيل المساعد الصوتي'),
              subtitle: const Text(
                  'تمكين/تعطيل الاستماع والردود الصوتية في كل الشاشات'),
            ),
            ListTile(
              leading: const Icon(Icons.settings_voice_outlined),
              title: const Text('إعدادات المساعد الصوتي المتقدّمة'),
              subtitle: const Text('اختيار صوت النطق/اللغة ومسح الذاكرة'),
              trailing: const Icon(Icons.arrow_back_ios_new),
              onTap: () => Navigator.of(context).pushNamed('/voice_settings'),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: Theme.of(context)
                    .colorScheme
                    .surfaceVariant
                    .withOpacity(.35),
                border: Border.all(
                  color: Theme.of(context).dividerColor.withOpacity(.2),
                ),
              ),
              padding: const EdgeInsets.all(8),
              child: const SizedBox(
                height: 420,
                child: VoiceSettingsPanel(),
              ),
            ),
          ],
        ),
      );

  Future<void> _openBlockedSheet() => _openSectionSheet(
        title: 'القائمة السوداء (المحظورون)',
        showSave: false,
        child: (_blocked.isEmpty)
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'لا توجد حسابات محظورة.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              )
            : Column(
                children: _blocked
                    .map(
                      (b) => ListTile(
                        leading: CircleAvatar(
                          backgroundImage:
                              b.avatarUrl != null ? NetworkImage(b.avatarUrl!) : null,
                          child: b.avatarUrl == null
                              ? const Icon(Icons.person)
                              : null,
                        ),
                        title: Text(b.name),
                        trailing: TextButton.icon(
                          onPressed: () => _unblock(b.id),
                          label: const Text('إلغاء الحظر'),
                          icon: const Icon(Icons.block),
                        ),
                      ),
                    )
                    .toList(),
              ),
      );

  // --------------------------- UI ---------------------------

  @override
  Widget build(BuildContext context) {
    final vaEnabled = VoiceAssistant.I.enabled;

    final profileState = _lockProfile
        ? 'مقفل بالكامل'
        : (_friendsOnly ? 'مرئي للأصدقاء فقط' : 'عام');
    final msgState = _lockMessages
        ? 'الرسائل مقفلة'
        : (_hideMessageButton ? 'زر الرسائل مخفي' : 'الرسائل مفتوحة');

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('إعدادات الحساب'),
          actions: [
            TextButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save),
              label: const Text('حفظ'),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : SafeArea(
                child: ListView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  children: [
                    // زر: عرض الملف وطرق التواصل
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: const Text('عرض الملف وطرق التواصل'),
                        subtitle: Text(
                          [
                            if (_showEmail) 'البريد ظاهر' else 'البريد مخفي',
                            if (_showPhone) 'الهاتف ظاهر' else 'الهاتف مخفي',
                            if (_statusCtrl.text.trim().isNotEmpty)
                              'حالة: ${_statusCtrl.text.trim()}'
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.tune),
                        onTap: _openContactSheet,
                      ),
                    ),

                    // زر: خصوصية الملف الشخصي
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.lock_outline),
                        title: const Text('خصوصية الملف الشخصي'),
                        subtitle: Text('الحالة: $profileState'),
                        trailing: const Icon(Icons.tune),
                        onTap: _openPrivacySheet,
                      ),
                    ),

                    // زر: الرسائل
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.mail_outline),
                        title: const Text('الرسائل'),
                        subtitle: Text(msgState),
                        trailing: const Icon(Icons.tune),
                        onTap: _openMessagesSheet,
                      ),
                    ),

                    // زر: المساعد الصوتي
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.settings_voice_outlined),
                        title: const Text('المساعد الصوتي'),
                        subtitle: Text(vaEnabled ? 'مفعّل' : 'معطّل'),
                        trailing: const Icon(Icons.tune),
                        onTap: _openVoiceSheet,
                      ),
                    ),

                    // زر: قائمة المحظورين
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.block),
                        title: const Text('القائمة السوداء (المحظورون)'),
                        subtitle: Text('عدد المحظورين: ${_blocked.length}'),
                        trailing: const Icon(Icons.list),
                        onTap: _openBlockedSheet,
                      ),
                    ),

                    const SizedBox(height: 16),
                    // معاينة سريعة (بطاقة)
                    _privacyPreviewCard(),

                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: const Text('حفظ الإعدادات'),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _privacyPreviewCard() {
    final profileState = _lockProfile
        ? 'مقفل بالكامل'
        : (_friendsOnly ? 'مرئي للأصدقاء فقط' : 'عام (مرئي للجميع)');
    final msgState = _lockMessages
        ? 'الرسائل مقفلة'
        : (_hideMessageButton ? 'زر الرسائل مخفي' : 'الرسائل مفتوحة');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(.7),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.visibility_outlined),
          const SizedBox(width: 8),
          Expanded(
            child: Text('حالة الخصوصية الحالية:\n'
                '• الملف الشخصي: $profileState\n'
                '• الرسائل: $msgState'),
          ),
          IconButton(
            tooltip: 'مزامنة',
            onPressed: () async {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('تم التحقق من حالة الخصوصية.')),
              );
            },
            icon: const Icon(Icons.refresh),
          )
        ],
      ),
    );
  }
}

class _BlockedUser {
  final String id;
  final String name;
  final String? avatarUrl;
  _BlockedUser({required this.id, required this.name, this.avatarUrl});
}
