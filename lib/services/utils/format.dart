import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

String formatCurrency(num value, BuildContext context) {
  final code = Localizations.localeOf(context).languageCode;
  if (code == 'ar') {
    return NumberFormat.currency(locale: 'ar_IQ', symbol: 'د.ع').format(value);
  }
  return NumberFormat.currency(locale: 'en_US', symbol: 'IQD').format(value);
}



