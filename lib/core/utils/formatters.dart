import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class Formatters {
  static const Map<String, String> _symbols = {
    'BDT': '৳',
    'USD': '\$',
    'EUR': '€',
    'GBP': '£',
    'INR': '₹',
  };

  static String currencySymbol(String code) =>
      _symbols[code.toUpperCase()] ?? '${code.toUpperCase()} ';

  static String money(
    num value, {
    String currency = 'BDT',
    bool compact = false,
    bool showSign = false,
  }) {
    final sym = currencySymbol(currency);
    final absVal = value.abs().toDouble();
    String formatted;
    if (compact && absVal >= 100000) {
      formatted = NumberFormat.compact().format(absVal);
    } else if (absVal == absVal.roundToDouble()) {
      formatted = NumberFormat('#,##0').format(absVal);
    } else {
      formatted = NumberFormat('#,##0.00').format(absVal);
    }
    final sign = value < 0
        ? '-'
        : (showSign && value > 0)
            ? '+'
            : '';
    return '$sign$sym$formatted';
  }

  /// Normalizes any ISO string or YYYY-MM-DD string into YYYY-MM-DD.
  static String dateOnly(String? raw) {
    if (raw == null || raw.isEmpty) return todayIso();
    if (raw.length >= 10) return raw.substring(0, 10);
    return raw;
  }

  static String todayIso() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  static String currentMonthIso([DateTime? dt]) {
    final d = dt ?? DateTime.now();
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
  }

  static String friendlyDate(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final d = DateTime.tryParse(dateOnly(raw));
    if (d == null) return raw;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(d.year, d.month, d.day);
    final diff = today.difference(target).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    if (diff == -1) return 'Tomorrow';
    return DateFormat('d MMM yyyy').format(d);
  }

  static String shortMonth(String ym) {
    final parts = ym.split('-');
    if (parts.length < 2) return ym;
    final y = int.tryParse(parts[0]) ?? 2026;
    final m = int.tryParse(parts[1]) ?? 1;
    return DateFormat('MMM').format(DateTime(y, m, 1));
  }

  static String monthLabel(String ym) {
    final parts = ym.split('-');
    if (parts.length < 2) return ym;
    final y = int.tryParse(parts[0]) ?? 2026;
    final m = int.tryParse(parts[1]) ?? 1;
    return DateFormat('MMMM yyyy').format(DateTime(y, m, 1));
  }

  static String timeAgo(DateTime? dt) {
    if (dt == null) return 'Never synced';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 15) return 'Just now';
    if (diff.inMinutes < 1) return '${diff.inSeconds}s ago';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return DateFormat('d MMM, h:mm a').format(dt.toLocal());
  }

  static Color parseColor(String? hex, {Color fallback = const Color(0xFF4F46E5)}) {
    if (hex == null || hex.trim().isEmpty) return fallback;
    final clean = hex.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final parsed = int.tryParse('FF$clean', radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return fallback;
  }

  static const List<String> colorSwatches = [
    '#4F46E5', // Indigo
    '#0EA5E9', // Sky
    '#10B981', // Emerald
    '#F59E0B', // Amber
    '#EF4444', // Red
    '#EC4899', // Pink
    '#8B5CF6', // Violet
    '#14B8A6', // Teal
    '#64748B', // Slate
  ];
}

