import 'package:totals/models/budget.dart';
import 'package:totals/services/budget_service.dart';
import 'package:totals/services/daily_budget_service.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/services/notification_settings_service.dart';
import 'package:totals/services/widget_data_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef TodaySpendingLoader = Future<double> Function(DateTime now);
typedef BudgetAlertNotificationSender = Future<void> Function({
  required int id,
  required String title,
  required String body,
});

class BudgetAlertService {
  final BudgetService _budgetService;
  final DailyBudgetService _dailyBudgetService;
  final TodaySpendingLoader _todaySpendingLoader;
  final BudgetAlertNotificationSender _showNotification;

  BudgetAlertService({
    BudgetService? budgetService,
    DailyBudgetService? dailyBudgetService,
    TodaySpendingLoader? todaySpendingLoader,
    BudgetAlertNotificationSender? showNotification,
  })  : _budgetService = budgetService ?? BudgetService(),
        _dailyBudgetService = dailyBudgetService ?? DailyBudgetService.instance,
        _todaySpendingLoader = todaySpendingLoader ?? _defaultTodaySpendingLoader,
        _showNotification = showNotification ??
            NotificationService.instance.showBudgetAlertNotification;

  static Future<double> _defaultTodaySpendingLoader(DateTime now) {
    final startOfDay = DateTime(now.year, now.month, now.day);
    final endOfDay = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
    return WidgetDataProvider().getSpendingForRange(startOfDay, endOfDay);
  }

  static const int _budgetNotificationIdBase = 10000;
  static const int _dailyBudgetApproachingNotificationId = 19901;
  static const int _dailyBudgetExceededNotificationId = 19902;
  static const String _alertSentPrefix = 'budget_alert_sent';
  static const String _dailyAlertSentPrefix = 'daily_budget_alert_sent';

  // Check budgets against current spending and generate alerts
  Future<List<BudgetAlert>> checkBudgetAlerts() async {
    final statuses = await _budgetService.getAllBudgetStatuses();
    final alerts = <BudgetAlert>[];

    for (final status in statuses) {
      if (status.isExceeded) {
        alerts.add(BudgetAlert(
          budget: status.budget,
          status: status,
          alertType: BudgetAlertType.exceeded,
          message: _getExceededMessage(status),
        ));
      } else if (status.isApproachingLimit) {
        alerts.add(BudgetAlert(
          budget: status.budget,
          status: status,
          alertType: BudgetAlertType.approaching,
          message: _getApproachingMessage(status),
        ));
      }
    }

    return alerts;
  }

  String _getExceededMessage(BudgetStatus status) {
    final overAmount = status.spent - status.budget.amount;
    return '${status.budget.name} budget exceeded by ${_formatCurrency(overAmount)}';
  }

  String _getApproachingMessage(BudgetStatus status) {
    final percentage = status.percentageUsed.toStringAsFixed(1);
    return '${status.budget.name} budget is ${percentage}% used';
  }

  String _formatCurrency(double amount) {
    return 'ETB ${amount.toStringAsFixed(2)}';
  }

  // Send notification for budget alerts
  Future<void> sendBudgetAlertNotification(BudgetAlert alert) async {
    final enabled =
        await NotificationSettingsService.instance.isBudgetAlertsEnabled();
    if (!enabled) return;

    final alreadySent = await _hasSentAlert(alert);
    if (alreadySent) return;

    final title = alert.alertType == BudgetAlertType.exceeded
        ? 'Budget Exceeded'
        : 'Budget Warning';

    final id = _budgetNotificationIdBase + (alert.budget.id ?? 0);

    await _showNotification(
      id: id,
      title: title,
      body: alert.message,
    );

    await _markAlertSent(alert);
  }

  Future<bool> _hasSentAlert(BudgetAlert alert) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_alertKey(alert)) ?? false;
  }

  Future<void> _markAlertSent(BudgetAlert alert) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_alertKey(alert), true);
  }

  String _alertKey(BudgetAlert alert) {
    final budgetId = alert.budget.id ?? 0;
    final periodStart = alert.status.periodStart.millisecondsSinceEpoch;
    final type = _alertTypeKey(alert.alertType);
    return '$_alertSentPrefix:$budgetId:$type:$periodStart';
  }

  String _alertTypeKey(BudgetAlertType type) {
    switch (type) {
      case BudgetAlertType.approaching:
        return 'approaching';
      case BudgetAlertType.exceeded:
        return 'exceeded';
    }
  }

  // Check and send notifications for all budget alerts
  Future<void> checkAndNotifyBudgetAlerts({DateTime? now}) async {
    final alerts = await checkBudgetAlerts();
    for (final alert in alerts) {
      await sendBudgetAlertNotification(alert);
    }
    await checkAndNotifyDailyBudgetAlert(now: now);
  }

  /// Evaluates today's spending against the user's configured daily budget
  /// plan and sends an approaching/exceeded notification once per threshold
  /// state per day.
  Future<void> checkAndNotifyDailyBudgetAlert({DateTime? now}) async {
    try {
      final plan = await _dailyBudgetService.reload();
      if (plan == null || !plan.isActive) return;

      final enabled =
          await NotificationSettingsService.instance.isBudgetAlertsEnabled();
      if (!enabled) return;

      final current = now ?? DateTime.now();
      final spent = await _todaySpendingLoader(current);
      if (!spent.isFinite || spent <= 0) return;

      final percentageUsed = (spent / plan.amount) * 100.0;
      final BudgetAlertType alertType;
      if (spent > plan.amount + 0.0001) {
        alertType = BudgetAlertType.exceeded;
      } else if (percentageUsed >= plan.normalizedAlertThreshold) {
        alertType = BudgetAlertType.approaching;
      } else {
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final sentKey = _dailyAlertKey(
        date: current,
        alertType: alertType,
        plan: plan,
      );
      if (prefs.getBool(sentKey) ?? false) return;

      final String title;
      final String body;
      final int id;
      if (alertType == BudgetAlertType.exceeded) {
        final overAmount = spent - plan.amount;
        title = 'Daily Budget Exceeded';
        body =
            'Today\'s spending (${_formatCurrency(spent)}) is ${_formatCurrency(overAmount)} over your ${_formatCurrency(plan.amount)} daily budget';
        id = _dailyBudgetExceededNotificationId;
      } else {
        final remaining = (plan.amount - spent).clamp(0.0, plan.amount);
        title = 'Daily Budget Warning';
        body =
            'You\'ve used ${percentageUsed.toStringAsFixed(0)}% (${_formatCurrency(spent)} of ${_formatCurrency(plan.amount)}) of today\'s budget — ${_formatCurrency(remaining)} left';
        id = _dailyBudgetApproachingNotificationId;
      }

      await _showNotification(id: id, title: title, body: body);
      await prefs.setBool(sentKey, true);
    } catch (e) {
      print('debug: Failed to check daily budget alert: $e');
    }
  }

  String _dailyAlertKey({
    required DateTime date,
    required BudgetAlertType alertType,
    required DailyBudgetPlan plan,
  }) {
    final dateKey = '${date.year}-${date.month}-${date.day}';
    return '$_dailyAlertSentPrefix:$dateKey:${_alertTypeKey(alertType)}:${plan.amount.toStringAsFixed(2)}:${plan.normalizedAlertThreshold.toStringAsFixed(1)}';
  }

  // Check and send notification for a specific budget
  Future<void> checkAndNotifyBudgetAlert(Budget budget) async {
    try {
      final status = await _budgetService.getCurrentBudgetStatus(budget);
      if (status == null) return;

      if (status.isExceeded) {
        final alert = BudgetAlert(
          budget: budget,
          status: status,
          alertType: BudgetAlertType.exceeded,
          message: _getExceededMessage(status),
        );
        await sendBudgetAlertNotification(alert);
      } else if (status.isApproachingLimit) {
        final alert = BudgetAlert(
          budget: budget,
          status: status,
          alertType: BudgetAlertType.approaching,
          message: _getApproachingMessage(status),
        );
        await sendBudgetAlertNotification(alert);
      }
    } catch (e) {
      print('debug: Failed to check budget alert for budget ${budget.id}: $e');
    }
  }

  // Check and send notifications for budgets of a specific category
  Future<void> checkAndNotifyBudgetAlertsForCategory(int categoryId) async {
    try {
      final budgets = await _budgetService.getBudgetsByCategory(categoryId);
      for (final budget in budgets) {
        await checkAndNotifyBudgetAlert(budget);
      }
    } catch (e) {
      print('debug: Failed to check budget alerts for category $categoryId: $e');
    }
  }
}

class BudgetAlert {
  final Budget budget;
  final BudgetStatus status;
  final BudgetAlertType alertType;
  final String message;

  BudgetAlert({
    required this.budget,
    required this.status,
    required this.alertType,
    required this.message,
  });
}

enum BudgetAlertType {
  approaching,
  exceeded,
}
