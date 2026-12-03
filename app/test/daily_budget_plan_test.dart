import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/services/budget_alert_service.dart';
import 'package:totals/services/daily_budget_service.dart';
import 'package:totals/services/notification_settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DailyBudgetService.instance.resetForTesting();
  });

  group('DailyBudgetService', () {
    test('saves, toggles, reloads, and clears a daily budget plan', () async {
      final service = DailyBudgetService.instance;
      await service.ensureLoaded();
      expect(service.activePlan, isNull);

      final saved = await service.savePlan(
        amount: 500,
        alertThreshold: 80,
      );
      expect(saved.amount, 500);
      expect(saved.alertThreshold, 80);
      expect(saved.isActive, isTrue);
      expect(service.activePlan?.amount, 500);

      await service.setEnabled(false);
      expect(service.plan.value?.enabled, isFalse);
      expect(service.activePlan, isNull);

      await service.setEnabled(true);
      expect(service.activePlan?.amount, 500);

      // Simulate fresh isolate / reload
      service.resetForTesting();
      final reloaded = await service.reload();
      expect(reloaded, isNotNull);
      expect(reloaded!.amount, 500);
      expect(reloaded.alertThreshold, 80);
      expect(reloaded.isActive, isTrue);

      await service.clearPlan();
      expect(service.plan.value, isNull);
      expect(service.activePlan, isNull);
    });

    test('rejects non-positive daily budget amounts', () async {
      expect(
        () => DailyBudgetService.instance.savePlan(amount: 0),
        throwsArgumentError,
      );
      expect(
        () => DailyBudgetService.instance.savePlan(amount: -100),
        throwsArgumentError,
      );
    });
  });

  group('DailyBudgetPlan evaluation', () {
    test('marks days within/equal budget green, above budget red, and future/pre-tracking unevaluated', () {
      final now = DateTime(2026, 12, 10, 14, 0);
      final plan = DailyBudgetPlan(
        amount: 500,
        alertThreshold: 80,
        enabled: true,
        updatedAt: now,
        createdAt: now,
      );
      final earliestTxDay = DateTime(2026, 12, 3);

      expect(
        plan.evaluateDayStatus(
          day: DateTime(2026, 12, 2),
          spent: 0,
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        DailyBudgetDayStatus.unevaluated,
      );
      expect(
        plan.evaluateDayStatus(
          day: DateTime(2026, 12, 3),
          spent: 0,
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        DailyBudgetDayStatus.withinBudget,
      );
      expect(
        plan.evaluateDayStatus(
          day: DateTime(2026, 12, 5),
          spent: 500,
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        DailyBudgetDayStatus.withinBudget,
      );
      expect(
        plan.evaluateDayStatus(
          day: DateTime(2026, 12, 6),
          spent: 501,
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        DailyBudgetDayStatus.overBudget,
      );
      expect(
        plan.evaluateDayStatus(
          day: DateTime(2026, 12, 11),
          spent: 0,
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        DailyBudgetDayStatus.unevaluated,
      );
    });

    test('evaluates monthly range against daily budget * tracked days', () {
      final now = DateTime(2026, 12, 10, 14, 0);
      final plan = DailyBudgetPlan(
        amount: 500,
        alertThreshold: 80,
        enabled: true,
        updatedAt: now,
        createdAt: now,
      );
      final earliestTxDay = DateTime(2026, 12, 1);

      expect(
        plan.countEvaluatedDaysInRange(
          startDay: DateTime(2026, 12, 1),
          endDayInclusive: DateTime(2026, 12, 31),
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        10,
      );
      expect(
        plan.evaluateRangeStatus(
          startDay: DateTime(2026, 12, 1),
          endDayInclusive: DateTime(2026, 12, 31),
          spent: 4800,
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        DailyBudgetDayStatus.withinBudget,
      );
      expect(
        plan.evaluateRangeStatus(
          startDay: DateTime(2026, 12, 1),
          endDayInclusive: DateTime(2026, 12, 31),
          spent: 5200,
          earliestTransactionDay: earliestTxDay,
          now: now,
        ),
        DailyBudgetDayStatus.overBudget,
      );
    });
  });

  group('BudgetAlertService daily budget notifications', () {
    test('notifies once when approaching threshold and again when exceeded', () async {
      await DailyBudgetService.instance.savePlan(
        amount: 500,
        alertThreshold: 80,
      );

      double simulatedTodaySpend = 300;
      final sent = <({int id, String title, String body})>[];

      final alertService = BudgetAlertService(
        todaySpendingLoader: (_) async => simulatedTodaySpend,
        showNotification: ({
          required int id,
          required String title,
          required String body,
        }) async {
          sent.add((id: id, title: title, body: body));
        },
      );

      final day = DateTime(2026, 12, 3, 12, 0);

      // Below 80% threshold (300/500 = 60%) -> no alert
      await alertService.checkAndNotifyDailyBudgetAlert(now: day);
      expect(sent, isEmpty);

      // Approaching threshold (420/500 = 84%) -> warning sent
      simulatedTodaySpend = 420;
      await alertService.checkAndNotifyDailyBudgetAlert(now: day);
      expect(sent, hasLength(1));
      expect(sent.last.title, 'Daily Budget Warning');
      expect(sent.last.body, contains('84%'));
      expect(sent.last.body, contains('ETB 80.00 left'));

      // Repeated check on same day & state -> deduplicated
      await alertService.checkAndNotifyDailyBudgetAlert(now: day);
      expect(sent, hasLength(1));

      // Exceeded (550/500) -> exceeded notification sent
      simulatedTodaySpend = 550;
      await alertService.checkAndNotifyDailyBudgetAlert(now: day);
      expect(sent, hasLength(2));
      expect(sent.last.title, 'Daily Budget Exceeded');
      expect(sent.last.body, contains('ETB 50.00 over'));

      // Next day -> notifies again
      await alertService.checkAndNotifyDailyBudgetAlert(
        now: day.add(const Duration(days: 1)),
      );
      expect(sent, hasLength(3));
    });

    test('respects disabled budget alerts setting and paused plan', () async {
      await DailyBudgetService.instance.savePlan(
        amount: 500,
        alertThreshold: 80,
      );
      await NotificationSettingsService.instance.setBudgetAlertsEnabled(false);

      final sent = <String>[];
      final alertService = BudgetAlertService(
        todaySpendingLoader: (_) async => 450,
        showNotification: ({
          required int id,
          required String title,
          required String body,
        }) async {
          sent.add(title);
        },
      );

      final day = DateTime(2026, 12, 3, 12, 0);
      await alertService.checkAndNotifyDailyBudgetAlert(now: day);
      expect(sent, isEmpty);

      await NotificationSettingsService.instance.setBudgetAlertsEnabled(true);
      await DailyBudgetService.instance.setEnabled(false);
      await alertService.checkAndNotifyDailyBudgetAlert(now: day);
      expect(sent, isEmpty);

      await DailyBudgetService.instance.setEnabled(true);
      await alertService.checkAndNotifyDailyBudgetAlert(now: day);
      expect(sent, ['Daily Budget Warning']);
    });
  });
}
