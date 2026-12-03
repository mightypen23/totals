import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/services/daily_budget_service.dart';
import 'package:intl/intl.dart';
import '../chart_data_point.dart';

class PnLCalendarChart extends StatelessWidget {
  final List<ChartDataPoint> data;
  final double maxValue;
  final DateTime baseDate;
  final String selectedPeriod;
  final String? selectedCard;
  final List<Transaction> transactions;
  final Set<int?> selectedIncomeCategoryIds;
  final Set<int?> selectedExpenseCategoryIds;
  final DateTime? Function(Transaction)? dateForTransaction;
  final ValueChanged<DateTime>? onDateSelected;

  const PnLCalendarChart({
    super.key,
    required this.data,
    required this.maxValue,
    required this.baseDate,
    required this.selectedPeriod,
    required this.selectedCard,
    required this.transactions,
    this.selectedIncomeCategoryIds = const <int?>{},
    this.selectedExpenseCategoryIds = const <int?>{},
    this.dateForTransaction,
    this.onDateSelected,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DailyBudgetPlan?>(
      valueListenable: DailyBudgetService.instance.plan,
      builder: (context, dailyBudgetPlan, _) {
        final activePlan = (dailyBudgetPlan != null &&
                dailyBudgetPlan.isActive &&
                selectedCard != 'Income')
            ? dailyBudgetPlan
            : null;
        return _buildCalendar(context, activePlan);
      },
    );
  }

  Widget _buildCalendar(BuildContext context, DailyBudgetPlan? dailyBudgetPlan) {
    final now = baseDate;
    final currentTime = DateTime.now();
    final provider = context.read<TransactionProvider>();
    final isBudgetMode = dailyBudgetPlan != null;
    Widget wrapCell(DateTime date, Widget child) {
      if (onDateSelected == null) return child;
      return GestureDetector(
        onTap: () => onDateSelected!(date),
        child: child,
      );
    }

    DateTime? resolveDate(Transaction transaction) {
      if (dateForTransaction != null) {
        return dateForTransaction!(transaction);
      }
      if (transaction.time == null) return null;
      try {
        return DateTime.parse(transaction.time!);
      } catch (_) {
        return null;
      }
    }

    DateTime? earliestTxDay;
    if (isBudgetMode) {
      for (final transaction in transactions) {
        final dt = resolveDate(transaction);
        if (dt == null) continue;
        final day = DateTime(dt.year, dt.month, dt.day);
        if (earliestTxDay == null || day.isBefore(earliestTxDay)) {
          earliestTxDay = day;
        }
      }
    }

    // Determine date range based on selected period
    DateTime startDate;
    DateTime endDate;
    String periodLabel;
    List<DateTime> dates = [];

    if (selectedPeriod == 'Week') {
      int daysSinceMonday = (now.weekday - 1) % 7;
      startDate = DateTime(now.year, now.month, now.day)
          .subtract(Duration(days: daysSinceMonday));
      endDate = startDate.add(const Duration(days: 6));
      periodLabel = 'Week of ${DateFormat('MMM dd').format(startDate)}';
      for (int i = 0; i < 7; i++) {
        dates.add(startDate.add(Duration(days: i)));
      }
    } else if (selectedPeriod == 'Month') {
      startDate = DateTime(now.year, now.month, 1);
      endDate = DateTime(now.year, now.month + 1, 0);
      periodLabel = DateFormat('MMMM yyyy').format(startDate);
      final daysInMonth = endDate.day;
      for (int day = 1; day <= daysInMonth; day++) {
        dates.add(DateTime(now.year, now.month, day));
      }
    } else {
      startDate = DateTime(now.year, 1, 1);
      endDate = DateTime(now.year, 12, 31);
      periodLabel = '${now.year}';
      for (int month = 1; month <= 12; month++) {
        dates.add(DateTime(now.year, month, 1));
      }
    }

    final firstWeekday = (dates.first.weekday - 1) % 7;
    final dailyPnL = {for (final date in dates) date: 0.0};

    void addPnL(DateTime key, Transaction transaction) {
      if (!dailyPnL.containsKey(key)) return;
      if (isBudgetMode && transaction.type != 'DEBIT') return;
      if (selectedCard == 'Income' && transaction.type != 'CREDIT') return;
      if (selectedCard == 'Expense' && transaction.type != 'DEBIT') return;

      double delta = 0.0;
      final selectedCategoryIds = transaction.type == 'CREDIT'
          ? selectedIncomeCategoryIds
          : selectedExpenseCategoryIds;
      final amount = provider.amountForCategorySelection(
        transaction,
        selectedCategoryIds,
      );
      if (isBudgetMode) {
        delta = amount;
      } else if (selectedCard == 'Income') {
        delta = amount;
      } else if (selectedCard == 'Expense') {
        delta = -amount;
      } else {
        if (transaction.type == 'CREDIT') {
          delta = amount;
        } else if (transaction.type == 'DEBIT') {
          delta = -amount;
        } else {
          return;
        }
      }

      dailyPnL[key] = (dailyPnL[key] ?? 0.0) + delta;
    }

    for (final transaction in transactions) {
      final transactionDate = resolveDate(transaction);
      if (transactionDate == null) continue;

      if (selectedPeriod == 'Week') {
        final dayKey = DateTime(
          transactionDate.year,
          transactionDate.month,
          transactionDate.day,
        );
        if (dayKey.isBefore(startDate) || dayKey.isAfter(endDate)) {
          continue;
        }
        addPnL(dayKey, transaction);
      } else if (selectedPeriod == 'Month') {
        if (transactionDate.year != now.year ||
            transactionDate.month != now.month) {
          continue;
        }
        final dayKey = DateTime(
          transactionDate.year,
          transactionDate.month,
          transactionDate.day,
        );
        addPnL(dayKey, transaction);
      } else {
        if (transactionDate.year != now.year) continue;
        final monthKey =
            DateTime(transactionDate.year, transactionDate.month, 1);
        addPnL(monthKey, transaction);
      }
    }

    final maxPnL = dailyPnL.values.isEmpty
        ? 100.0
        : dailyPnL.values.map((v) => v.abs()).reduce((a, b) => a > b ? a : b);

    int weeks;
    int itemsPerRow;
    if (selectedPeriod == 'Week') {
      weeks = 1;
      itemsPerRow = 7;
    } else if (selectedPeriod == 'Month') {
      final daysInMonth = dates.length;
      final totalCells = firstWeekday + daysInMonth;
      weeks = (totalCells / 7).ceil();
      itemsPerRow = 7;
    } else {
      weeks = 3;
      itemsPerRow = 4;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                periodLabel,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              Row(
                children: [
                  _buildLegendItem(
                    context,
                    isBudgetMode ? 'In budget' : 'Income',
                    Colors.green,
                  ),
                  const SizedBox(width: 12),
                  _buildLegendItem(
                    context,
                    isBudgetMode ? 'Over budget' : 'Expense',
                    Theme.of(context).colorScheme.error,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Column(
            children: [
              if (selectedPeriod == 'Year')
                Row(
                  children: ['Q1', 'Q2', 'Q3', 'Q4'].map((quarter) {
                    return Expanded(
                      child: Center(
                        child: Text(
                          quarter,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                )
              else
                Row(
                  children: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
                      .map((day) {
                    return Expanded(
                      child: Center(
                        child: Text(
                          day,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 8),
              ...List.generate(weeks, (weekIndex) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: List.generate(itemsPerRow, (dayIndex) {
                      final cellIndex = selectedPeriod == 'Year'
                          ? dayIndex * weeks + weekIndex
                          : weekIndex * itemsPerRow + dayIndex;

                      if (selectedPeriod == 'Year') {
                        if (cellIndex >= dates.length) {
                          return Expanded(child: Container());
                        }
                        final date = dates[cellIndex];
                        final monthName = DateFormat('MMM').format(date);
                        final pnl = dailyPnL[date] ?? 0.0;
                        final isCurrentMonth =
                            baseDate.year == currentTime.year &&
                                baseDate.month == currentTime.month &&
                                date.year == currentTime.year &&
                                date.month == currentTime.month;
                        final monthEnd = DateTime(date.year, date.month + 1, 0);
                        final budgetStatus = isBudgetMode
                            ? dailyBudgetPlan.evaluateRangeStatus(
                                startDay: date,
                                endDayInclusive: monthEnd,
                                spent: pnl,
                                earliestTransactionDay: earliestTxDay,
                                now: currentTime,
                              )
                            : null;
                        final evaluatedDays = isBudgetMode
                            ? dailyBudgetPlan.countEvaluatedDaysInRange(
                                startDay: date,
                                endDayInclusive: monthEnd,
                                earliestTransactionDay: earliestTxDay,
                                now: currentTime,
                              )
                            : 0;

                        return Expanded(
                          child: wrapCell(
                            date,
                            _buildPeriodCell(
                              context: context,
                              height: 50,
                              label: monthName,
                              value: pnl,
                              maxMagnitude: maxPnL,
                              isHighlighted: isCurrentMonth,
                              budgetStatus: budgetStatus,
                              budgetLimit: isBudgetMode
                                  ? dailyBudgetPlan.amount * evaluatedDays
                                  : null,
                            ),
                          ),
                        );
                      } else {
                        final cellIndexWithOffset =
                            weekIndex * itemsPerRow + dayIndex;
                        final dayNumber =
                            cellIndexWithOffset - firstWeekday + 1;

                        if (selectedPeriod == 'Week') {
                          if (cellIndexWithOffset >= dates.length) {
                            return Expanded(child: Container());
                          }
                          final date = dates[cellIndexWithOffset];
                          final dayLabel = '${date.day}';
                          final pnl = dailyPnL[date] ?? 0.0;
                          final isToday =
                              baseDate.year == currentTime.year &&
                                  baseDate.month == currentTime.month &&
                                  baseDate.day == currentTime.day &&
                                  date.year == currentTime.year &&
                                  date.month == currentTime.month &&
                                  date.day == currentTime.day;
                          final budgetStatus = isBudgetMode
                              ? dailyBudgetPlan.evaluateDayStatus(
                                  day: date,
                                  spent: pnl,
                                  earliestTransactionDay: earliestTxDay,
                                  now: currentTime,
                                )
                              : null;

                          return Expanded(
                            child: wrapCell(
                              date,
                              _buildPeriodCell(
                                context: context,
                                height: 40,
                                label: dayLabel,
                                value: pnl,
                                maxMagnitude: maxPnL,
                                isHighlighted: isToday,
                                budgetStatus: budgetStatus,
                                budgetLimit: dailyBudgetPlan?.amount,
                              ),
                            ),
                          );
                        } else {
                          if (dayNumber < 1 || dayNumber > dates.length) {
                            return Expanded(child: Container());
                          }

                          final date = dates[dayNumber - 1];
                          final pnl = dailyPnL[date] ?? 0.0;
                          final isToday =
                              baseDate.year == currentTime.year &&
                                  baseDate.month == currentTime.month &&
                                  baseDate.day == currentTime.day &&
                                  date.year == currentTime.year &&
                                  date.month == currentTime.month &&
                                  date.day == currentTime.day;
                          final budgetStatus = isBudgetMode
                              ? dailyBudgetPlan.evaluateDayStatus(
                                  day: date,
                                  spent: pnl,
                                  earliestTransactionDay: earliestTxDay,
                                  now: currentTime,
                                )
                              : null;

                          return Expanded(
                            child: wrapCell(
                              date,
                              _buildPeriodCell(
                                context: context,
                                height: 40,
                                label: '$dayNumber',
                                value: pnl,
                                maxMagnitude: maxPnL,
                                isHighlighted: isToday,
                                budgetStatus: budgetStatus,
                                budgetLimit: dailyBudgetPlan?.amount,
                              ),
                            ),
                          );
                        }
                      }
                    }),
                  ),
                );
              }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPeriodCell({
    required BuildContext context,
    required double height,
    required String label,
    required double value,
    required double maxMagnitude,
    required bool isHighlighted,
    DailyBudgetDayStatus? budgetStatus,
    double? budgetLimit,
  }) {
    final isBudgetMode = budgetStatus != null;
    final hasValue = value != 0.0;
    final Color cellBgColor;
    final Color valueTextColor;
    final bool useWhiteText;
    final bool showColored;

    if (isBudgetMode) {
      switch (budgetStatus) {
        case DailyBudgetDayStatus.unevaluated:
          cellBgColor = Colors.grey.withOpacity(0.12);
          valueTextColor = Theme.of(context).colorScheme.onSurface;
          useWhiteText = false;
          showColored = false;
          break;
        case DailyBudgetDayStatus.withinBudget:
          final ratio = (budgetLimit != null && budgetLimit > 0)
              ? (value / budgetLimit).clamp(0.0, 1.0)
              : 0.0;
          final bgOpacity = hasValue ? (0.25 + ratio * 0.35) : 0.2;
          cellBgColor = Colors.green.withOpacity(bgOpacity);
          valueTextColor = Colors.green.shade700;
          useWhiteText = bgOpacity > 0.5;
          showColored = true;
          break;
        case DailyBudgetDayStatus.overBudget:
          final overRatio = (budgetLimit != null && budgetLimit > 0)
              ? ((value - budgetLimit) / budgetLimit).clamp(0.0, 1.0)
              : 1.0;
          final bgOpacity = 0.3 + overRatio * 0.5;
          cellBgColor =
              Theme.of(context).colorScheme.error.withOpacity(bgOpacity);
          valueTextColor = Theme.of(context).colorScheme.error;
          useWhiteText = bgOpacity > 0.5;
          showColored = true;
          break;
      }
    } else {
      final intensity =
          maxMagnitude > 0 ? (value.abs() / maxMagnitude).clamp(0.0, 1.0) : 0.0;
      final isPositive = value >= 0;
      final bgOpacity = hasValue ? (0.2 + intensity * 0.6) : 0.1;
      cellBgColor = !hasValue
          ? Colors.grey.withOpacity(0.2)
          : (isPositive
              ? Colors.green.withOpacity(bgOpacity)
              : Theme.of(context).colorScheme.error.withOpacity(bgOpacity));
      valueTextColor = isPositive
          ? Colors.green.shade700
          : Theme.of(context).colorScheme.error;
      useWhiteText = bgOpacity > 0.5;
      showColored = hasValue;
    }

    final subLabel = isBudgetMode
        ? '${(value / 1000).toStringAsFixed(1)}k'
        : '${value > 0 ? '+' : ''}${(value / 1000).toStringAsFixed(1)}k';

    return Padding(
      padding: const EdgeInsets.all(2),
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: cellBgColor,
          borderRadius: BorderRadius.circular(8),
          border: isHighlighted
              ? Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                )
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isHighlighted ? FontWeight.bold : FontWeight.w500,
                color: useWhiteText
                    ? Colors.white
                    : Theme.of(context).colorScheme.onSurface,
              ),
            ),
            if (hasValue && (!isBudgetMode || showColored))
              Text(
                subLabel,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  color: useWhiteText ? Colors.white : valueTextColor,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegendItem(BuildContext context, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color.withOpacity(0.6),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
