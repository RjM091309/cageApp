import 'dart:convert';

import 'api_client.dart';

import '../constants/api_config.dart';
import '../models/expense_breakdown.dart';
import '../models/realtime_data.dart';

class RealtimeService {
  RealtimeService._();
  static final RealtimeService instance = RealtimeService._();

  Future<RealtimeData> fetchRealtime() async {
    try {
      final res = await ApiClient.get(realtimeApiUrl);
      if (res.statusCode != 200) return const RealtimeData.empty();
      final json = _parseJson(res.body);
      if (json == null) return const RealtimeData.empty();
      return RealtimeData.fromJson(json);
    } catch (_) {
      return const RealtimeData.empty();
    }
  }

  Future<ExpenseBreakdown> fetchExpenseBreakdown() async {
    try {
      final res = await ApiClient.get(expenseBreakdownApiUrl);
      if (res.statusCode != 200) return const ExpenseBreakdown.empty();
      final json = _parseJson(res.body);
      if (json == null) return const ExpenseBreakdown.empty();
      return ExpenseBreakdown.fromJson(json);
    } catch (_) {
      return const ExpenseBreakdown.empty();
    }
  }

  Map<String, dynamic>? _parseJson(String body) {
    try {
      if (body.isEmpty) return null;
      return Map<String, dynamic>.from(jsonDecode(body) as Map);
    } catch (_) {
      return null;
    }
  }
}
