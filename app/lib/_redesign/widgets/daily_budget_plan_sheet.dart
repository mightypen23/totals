import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/services/budget_alert_service.dart';
import 'package:totals/services/daily_budget_service.dart';
import 'package:totals/services/notification_settings_service.dart';

Future<bool?> showDailyBudgetPlanSheet(BuildContext context) async {
  await DailyBudgetService.instance.ensureLoaded();
  if (!context.mounted) return null;
  final existing = DailyBudgetService.instance.plan.value;
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _DailyBudgetPlanSheet(existing: existing),
  );
}

class _DailyBudgetPlanSheet extends StatefulWidget {
  final DailyBudgetPlan? existing;

  const _DailyBudgetPlanSheet({required this.existing});

  @override
  State<_DailyBudgetPlanSheet> createState() => _DailyBudgetPlanSheetState();
}

class _DailyBudgetPlanSheetState extends State<_DailyBudgetPlanSheet> {
  static const List<double> _thresholdOptions = [70.0, 80.0, 90.0, 95.0];

  late final TextEditingController _amountController;
  late double _alertThreshold;
  late bool _enabled;
  String? _errorText;
  bool _isSaving = false;
  bool _budgetAlertsDisabled = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _amountController = TextEditingController(
      text: existing != null ? _formatEditableAmount(existing.amount) : '',
    );
    _alertThreshold = existing?.normalizedAlertThreshold ??
        DailyBudgetService.defaultAlertThreshold;
    _enabled = existing?.enabled ?? true;
    _loadNotificationState();
  }

  Future<void> _loadNotificationState() async {
    final budgetAlertsEnabled =
        await NotificationSettingsService.instance.isBudgetAlertsEnabled();
    if (!mounted) return;
    setState(() {
      _budgetAlertsDisabled = !budgetAlertsEnabled;
    });
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  String _formatEditableAmount(double amount) {
    if (amount == amount.roundToDouble()) {
      return amount.toInt().toString();
    }
    return amount.toStringAsFixed(2);
  }

  double? _parseAmount(String raw) {
    final cleaned = raw.replaceAll(',', '').trim();
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  Future<void> _save() async {
    if (_isSaving) return;
    final parsed = _parseAmount(_amountController.text);
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      setState(() {
        _errorText = context.l10nTextRead('Enter a valid daily budget amount');
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorText = null;
    });

    try {
      await DailyBudgetService.instance.savePlan(
        amount: parsed,
        alertThreshold: _alertThreshold,
        enabled: _enabled,
      );
      if (_enabled) {
        await BudgetAlertService().checkAndNotifyDailyBudgetAlert();
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorText = context.l10nTextRead('Could not save daily budget plan');
      });
    }
  }

  Future<void> _remove() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      await DailyBudgetService.instance.clearPlan();
      if (!mounted) return;
      Navigator.of(context).pop(false);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final borderColor = AppColors.borderColor(context);

    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + bottomInset + bottomPadding,
      ),
      decoration: BoxDecoration(
        color: AppColors.cardColor(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 16),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.slate400,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.l10nText('Daily Budget Plan'),
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                ),
                if (widget.existing != null)
                  TextButton(
                    onPressed: _isSaving ? null : _remove,
                    child: Text(
                      context.l10nText('Remove'),
                      style: const TextStyle(
                        color: AppColors.red,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              context.l10nText(
                'Get notified when spending approaches your daily limit and view in-budget days on the calendar.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary(context),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10nText('Daily spending limit'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.textSecondary(context),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _amountController,
              autofocus: widget.existing == null,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              style: TextStyle(
                color: AppColors.textPrimary(context),
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
              onChanged: (_) {
                if (_errorText != null) {
                  setState(() => _errorText = null);
                }
              },
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                prefixText: '${context.l10nText('ETB')} ',
                prefixStyle: TextStyle(
                  color: AppColors.textSecondary(context),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
                hintText: '500',
                hintStyle: TextStyle(color: AppColors.textTertiary(context)),
                errorText: _errorText,
                filled: true,
                fillColor: AppColors.surfaceColor(context),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: borderColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: borderColor),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: AppColors.primaryLight,
                    width: 1.4,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10nText('Notify me when spending reaches'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.textSecondary(context),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _thresholdOptions.map((option) {
                final selected = (_alertThreshold - option).abs() < 0.5;
                return ChoiceChip(
                  label: Text('${option.round()}%'),
                  selected: selected,
                  onSelected: (_) => setState(() => _alertThreshold = option),
                  selectedColor: AppColors.primaryLight.withValues(alpha: 0.16),
                  backgroundColor: AppColors.surfaceColor(context),
                  side: BorderSide(
                    color: selected ? AppColors.primaryLight : borderColor,
                  ),
                  labelStyle: TextStyle(
                    color: selected
                        ? AppColors.primaryLight
                        : AppColors.textPrimary(context),
                    fontWeight: FontWeight.w700,
                  ),
                );
              }).toList(),
            ),
            if (widget.existing != null) ...[
              const SizedBox(height: 14),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceColor(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.l10nText('Enable daily budget plan'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: AppColors.textPrimary(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Switch(
                      value: _enabled,
                      onChanged: (value) => setState(() => _enabled = value),
                      activeColor: AppColors.primaryLight,
                    ),
                  ],
                ),
              ),
            ],
            if (_budgetAlertsDisabled) ...[
              const SizedBox(height: 10),
              Text(
                context.l10nText(
                  'Budget alerts are currently turned off in Notification settings.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.amber,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        _isSaving ? null : () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: borderColor),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: Text(
                      context.l10nText('Cancel'),
                      style: TextStyle(
                        color: AppColors.textSecondary(context),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryDark,
                      foregroundColor: AppColors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.white,
                            ),
                          )
                        : Text(
                            context.l10nText('Save'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
