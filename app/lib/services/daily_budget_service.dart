import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum DailyBudgetDayStatus {
  unevaluated,
  withinBudget,
  overBudget,
}

class DailyBudgetPlan {
  final double amount;
  final double alertThreshold;
  final bool enabled;
  final DateTime updatedAt;
  final DateTime? createdAt;

  const DailyBudgetPlan({
    required this.amount,
    this.alertThreshold = 80.0,
    this.enabled = true,
    required this.updatedAt,
    this.createdAt,
  });

  bool get isActive => enabled && amount.isFinite && amount > 0;

  double get normalizedAlertThreshold {
    if (!alertThreshold.isFinite) return 80.0;
    return alertThreshold.clamp(1.0, 100.0).toDouble();
  }

  DateTime _dateOnlyUtc(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  DateTime trackingStartDay({DateTime? earliestTransactionDay}) {
    final planDay = _dateOnlyUtc(createdAt ?? updatedAt);
    if (earliestTransactionDay == null) return planDay;
    final txDay = _dateOnlyUtc(earliestTransactionDay);
    return txDay.isBefore(planDay) ? txDay : planDay;
  }

  DailyBudgetDayStatus evaluateDayStatus({
    required DateTime day,
    required double spent,
    DateTime? earliestTransactionDay,
    DateTime? now,
  }) {
    if (!isActive) return DailyBudgetDayStatus.unevaluated;
    final targetDay = _dateOnlyUtc(day);
    final today = _dateOnlyUtc(now ?? DateTime.now());
    final startDay = trackingStartDay(
      earliestTransactionDay: earliestTransactionDay,
    );
    if (targetDay.isAfter(today) || targetDay.isBefore(startDay)) {
      return DailyBudgetDayStatus.unevaluated;
    }
    return spent <= amount + 0.0001
        ? DailyBudgetDayStatus.withinBudget
        : DailyBudgetDayStatus.overBudget;
  }

  int countEvaluatedDaysInRange({
    required DateTime startDay,
    required DateTime endDayInclusive,
    DateTime? earliestTransactionDay,
    DateTime? now,
  }) {
    if (!isActive) return 0;
    final rangeStart = _dateOnlyUtc(startDay);
    final rangeEnd = _dateOnlyUtc(endDayInclusive);
    final today = _dateOnlyUtc(now ?? DateTime.now());
    final trackStart = trackingStartDay(
      earliestTransactionDay: earliestTransactionDay,
    );

    final effectiveStart =
        rangeStart.isBefore(trackStart) ? trackStart : rangeStart;
    final effectiveEnd = rangeEnd.isAfter(today) ? today : rangeEnd;
    if (effectiveEnd.isBefore(effectiveStart)) return 0;
    return effectiveEnd.difference(effectiveStart).inDays + 1;
  }

  DailyBudgetDayStatus evaluateRangeStatus({
    required DateTime startDay,
    required DateTime endDayInclusive,
    required double spent,
    DateTime? earliestTransactionDay,
    DateTime? now,
  }) {
    final days = countEvaluatedDaysInRange(
      startDay: startDay,
      endDayInclusive: endDayInclusive,
      earliestTransactionDay: earliestTransactionDay,
      now: now,
    );
    if (days <= 0) return DailyBudgetDayStatus.unevaluated;
    final allowance = amount * days;
    return spent <= allowance + 0.0001
        ? DailyBudgetDayStatus.withinBudget
        : DailyBudgetDayStatus.overBudget;
  }

  DailyBudgetPlan copyWith({
    double? amount,
    double? alertThreshold,
    bool? enabled,
    DateTime? updatedAt,
    DateTime? createdAt,
  }) {
    return DailyBudgetPlan(
      amount: amount ?? this.amount,
      alertThreshold: alertThreshold ?? this.alertThreshold,
      enabled: enabled ?? this.enabled,
      updatedAt: updatedAt ?? this.updatedAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DailyBudgetPlan &&
        other.amount == amount &&
        other.alertThreshold == alertThreshold &&
        other.enabled == enabled &&
        other.updatedAt == updatedAt &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode =>
      Object.hash(amount, alertThreshold, enabled, updatedAt, createdAt);
}

class DailyBudgetService {
  DailyBudgetService._();

  static final DailyBudgetService instance = DailyBudgetService._();

  static const String _amountKey = 'daily_budget_plan_amount';
  static const String _alertThresholdKey = 'daily_budget_plan_alert_threshold';
  static const String _enabledKey = 'daily_budget_plan_enabled';
  static const String _updatedAtKey = 'daily_budget_plan_updated_at';
  static const String _createdAtKey = 'daily_budget_plan_created_at';
  static const double defaultAlertThreshold = 80.0;

  final ValueNotifier<DailyBudgetPlan?> plan =
      ValueNotifier<DailyBudgetPlan?>(null);

  bool _loaded = false;

  DailyBudgetPlan? get activePlan {
    final current = plan.value;
    if (current == null || !current.isActive) return null;
    return current;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await reload();
  }

  Future<DailyBudgetPlan?> reload() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final nextPlan = _readFromPrefs(prefs);
    plan.value = nextPlan;
    _loaded = true;
    return nextPlan;
  }

  DailyBudgetPlan? _readFromPrefs(SharedPreferences prefs) {
    final amount = prefs.getDouble(_amountKey);
    if (amount == null || !amount.isFinite || amount <= 0) {
      return null;
    }
    final threshold =
        prefs.getDouble(_alertThresholdKey) ?? defaultAlertThreshold;
    final enabled = prefs.getBool(_enabledKey) ?? true;
    final updatedAtRaw = prefs.getString(_updatedAtKey);
    final createdAtRaw = prefs.getString(_createdAtKey);
    final now = DateTime.now();
    final updatedAt =
        updatedAtRaw != null ? DateTime.tryParse(updatedAtRaw) ?? now : now;
    final createdAt =
        createdAtRaw != null ? DateTime.tryParse(createdAtRaw) : null;

    return DailyBudgetPlan(
      amount: amount,
      alertThreshold: threshold.clamp(1.0, 100.0).toDouble(),
      enabled: enabled,
      updatedAt: updatedAt,
      createdAt: createdAt ?? updatedAt,
    );
  }

  Future<DailyBudgetPlan> savePlan({
    required double amount,
    double alertThreshold = defaultAlertThreshold,
    bool enabled = true,
  }) async {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError.value(
        amount,
        'amount',
        'Daily budget amount must be greater than zero.',
      );
    }

    final normalizedThreshold =
        (alertThreshold.isFinite ? alertThreshold : defaultAlertThreshold)
            .clamp(1.0, 100.0)
            .toDouble();

    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final existingCreatedAtRaw = prefs.getString(_createdAtKey);
    final createdAt = existingCreatedAtRaw != null
        ? (DateTime.tryParse(existingCreatedAtRaw) ?? now)
        : (plan.value?.createdAt ?? now);

    await prefs.setDouble(_amountKey, amount);
    await prefs.setDouble(_alertThresholdKey, normalizedThreshold);
    await prefs.setBool(_enabledKey, enabled);
    await prefs.setString(_updatedAtKey, now.toIso8601String());
    await prefs.setString(_createdAtKey, createdAt.toIso8601String());

    final nextPlan = DailyBudgetPlan(
      amount: amount,
      alertThreshold: normalizedThreshold,
      enabled: enabled,
      updatedAt: now,
      createdAt: createdAt,
    );
    plan.value = nextPlan;
    _loaded = true;
    return nextPlan;
  }

  Future<DailyBudgetPlan?> setEnabled(bool enabled) async {
    await ensureLoaded();
    final current = plan.value;
    if (current == null) return null;
    if (current.enabled == enabled) return current;

    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    await prefs.setBool(_enabledKey, enabled);
    await prefs.setString(_updatedAtKey, now.toIso8601String());

    final nextPlan = current.copyWith(
      enabled: enabled,
      updatedAt: now,
    );
    plan.value = nextPlan;
    return nextPlan;
  }

  Future<void> clearPlan() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_amountKey);
    await prefs.remove(_alertThresholdKey);
    await prefs.remove(_enabledKey);
    await prefs.remove(_updatedAtKey);
    await prefs.remove(_createdAtKey);
    plan.value = null;
    _loaded = true;
  }

  @visibleForTesting
  void resetForTesting() {
    plan.value = null;
    _loaded = false;
  }
}
