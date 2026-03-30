// lib/widgets/profile_search_bar.dart
//
// شريط بحث مُعاد الاستخدام لصفحة الملف الشخصي أو أي صفحة قائمة.
// - يدعم RTL افتراضيًا.
// - استدعاء onChanged مع "debounce" لتقليل الاستعلامات المتكررة.
// - زر مسح، وحالة "جارٍ البحث"، وزر فلاتر اختياري.
// - يقبل TextEditingController خارجي أو ينشئ واحدًا داخليًا.
// - يدعم عرض اقتراحات/عمليات بحث حديثة كشرائح Chips اختيارية.

import 'dart:async';
import 'package:flutter/material.dart';

typedef QueryCallback = void Function(String query);

class ProfileSearchBar extends StatefulWidget {
  /// نص التلميح داخل مربع البحث.
  final String hintText;

  /// يُستدعى بعد مهلة [debounce] عند تغيّر النص.
  final QueryCallback? onChanged;

  /// يُستدعى عند ضغط زر الإدخال على لوحة المفاتيح.
  final QueryCallback? onSubmitted;

  /// يُستدعى عند الضغط على زر "مسح".
  final VoidCallback? onClear;

  /// يُستدعى عند الضغط على زر "الفلاتر" (إن وُجد).
  final VoidCallback? onFilterTap;

  /// متحكّم نص خارجي (اختياري). إن لم يُمرّر سيتم إنشاء واحد داخليًا.
  final TextEditingController? controller;

  /// تمكين/تعطيل الإدخال.
  final bool enabled;

  /// تركيز تلقائي.
  final bool autofocus;

  /// إظهار حالة "جاري البحث" (دوّار صغير في اليمين).
  final bool isSearching;

  /// مهلة إزالة الاهتزاز (debounce) قبل استدعاء onChanged.
  final Duration debounce;

  /// اتجاه النص. افتراضي RTL.
  final TextDirection? textDirection;

  /// اقتراحات/عمليات بحث حديثة تُعرض أسفل مربع البحث على هيئة Chips.
  final List<String> suggestions;

  /// يُستدعى عند الضغط على اقتراح.
  final QueryCallback? onSuggestionTap;

  const ProfileSearchBar({
    super.key,
    this.hintText = 'ابحث…',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onFilterTap,
    this.controller,
    this.enabled = true,
    this.autofocus = false,
    this.isSearching = false,
    this.debounce = const Duration(milliseconds: 300),
    this.textDirection,
    this.suggestions = const [],
    this.onSuggestionTap,
  });

  @override
  State<ProfileSearchBar> createState() => _ProfileSearchBarState();
}

class _ProfileSearchBarState extends State<ProfileSearchBar> {
  late final TextEditingController _ctrl =
      widget.controller ?? TextEditingController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_handleTextChanged);
  }

  @override
  void didUpdateWidget(covariant ProfileSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // لو تغيّر المتحكّم الخارجي أثناء حياة الودجت
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_handleTextChanged);
      if (widget.controller != null) {
        _ctrl.removeListener(_handleTextChanged);
      }
      if (widget.controller != null) {
        widget.controller!.addListener(_handleTextChanged);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (widget.controller == null) {
      _ctrl.dispose();
    } else {
      _ctrl.removeListener(_handleTextChanged);
    }
    super.dispose();
  }

  void _handleTextChanged() {
    if (widget.onChanged == null) return;
    _debounce?.cancel();
    _debounce = Timer(widget.debounce, () {
      widget.onChanged!.call(_ctrl.text.trim());
    });
    setState(() {}); // لتحديث ظهور زر المسح
  }

  void _clear() {
    if (!widget.enabled) return;
    _ctrl.clear();
    widget.onClear?.call();
    // أبلغ المستمعين مباشرة بقيمة فارغة
    widget.onChanged?.call('');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final dir = widget.textDirection ?? TextDirection.rtl;
    final hasText = _ctrl.text.trim().isNotEmpty;

    return Directionality(
      textDirection: dir,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSearchField(context, hasText),
          if (widget.suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            _SuggestionsChips(
              items: widget.suggestions,
              onTap: (q) {
                _ctrl.text = q;
                _ctrl.selection = TextSelection.collapsed(offset: q.length);
                widget.onSuggestionTap?.call(q);
                // استدعِ onChanged مباشرة عند اختيار اقتراح
                widget.onChanged?.call(q);
              },
              direction: dir,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearchField(BuildContext context, bool hasText) {
    final theme = Theme.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
    );

    Widget? suffix;
    if (widget.isSearching) {
      suffix = const SizedBox(
        width: 20,
        height: 20,
        child: Padding(
          padding: EdgeInsets.all(8.0),
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    } else if (hasText) {
      suffix = IconButton(
        tooltip: 'مسح',
        onPressed: _clear,
        icon: const Icon(Icons.clear),
      );
    } else if (widget.onFilterTap != null) {
      suffix = IconButton(
        tooltip: 'فلاتر',
        onPressed: widget.onFilterTap,
        icon: const Icon(Icons.tune),
      );
    }

    return TextField(
      controller: _ctrl,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      textInputAction: TextInputAction.search,
      onSubmitted: (v) => widget.onSubmitted?.call(v.trim()),
      decoration: InputDecoration(
        hintText: widget.hintText,
        isDense: true,
        prefixIcon: const Icon(Icons.search),
        suffixIcon: suffix,
        filled: true,
        fillColor: theme.colorScheme.surface,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.4),
        ),
        contentPadding:
            const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 12),
      ),
    );
  }
}

class _SuggestionsChips extends StatelessWidget {
  final List<String> items;
  final ValueChanged<String> onTap;
  final TextDirection direction;

  const _SuggestionsChips({
    required this.items,
    required this.onTap,
    required this.direction,
  });

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: direction,
      child: Wrap(
        spacing: 8,
        runSpacing: -4,
        children: items
            .map(
              (e) => ActionChip(
                label: Text(e),
                onPressed: () => onTap(e),
                visualDensity: VisualDensity.compact,
              ),
            )
            .toList(),
      ),
    );
  }
}
