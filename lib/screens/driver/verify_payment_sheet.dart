import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../theme/app_theme.dart';

/// Staff driver verifies the money received at handover — any mix of cash ៛,
/// cash $, bank ៛ and bank $. Shows the live total in ៛ against the COD.
/// Pops the server's response (`collection`, `delivery`) once verified.
class VerifyPaymentSheet extends StatefulWidget {
  final int deliveryId;
  final int expectedKhr;
  final int khrPerUsd;
  const VerifyPaymentSheet({super.key, required this.deliveryId, required this.expectedKhr, required this.khrPerUsd});

  static Future<Map<String, dynamic>?> show(BuildContext context, {
    required int deliveryId, required int expectedKhr, required int khrPerUsd,
  }) =>
      showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        backgroundColor: context.appSurface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        builder: (_) => VerifyPaymentSheet(deliveryId: deliveryId, expectedKhr: expectedKhr, khrPerUsd: khrPerUsd),
      );

  @override
  State<VerifyPaymentSheet> createState() => _VerifyPaymentSheetState();
}

class _VerifyPaymentSheetState extends State<VerifyPaymentSheet> {
  final _cashKhr = TextEditingController();
  final _cashUsd = TextEditingController();
  final _bankKhr = TextEditingController();
  final _bankUsd = TextEditingController();
  final _bankRef = TextEditingController();
  final _note = TextEditingController();
  String? _bank;
  bool _useBank = false;
  bool _saving = false;
  String? _error;

  static const _banks = ['ABA', 'ACLEDA', 'Wing', 'Other'];

  @override
  void initState() {
    super.initState();
    // Most receivers pay the exact COD in riel — prefill it.
    if (widget.expectedKhr > 0) _cashKhr.text = '${widget.expectedKhr}';
    for (final c in [_cashKhr, _cashUsd, _bankKhr, _bankUsd]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_cashKhr, _cashUsd, _bankKhr, _bankUsd, _bankRef, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  int _int(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;
  double _dbl(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  int get _total =>
      _int(_cashKhr) + (_useBank ? _int(_bankKhr) : 0) +
      ((_dbl(_cashUsd) + (_useBank ? _dbl(_bankUsd) : 0)) * widget.khrPerUsd).round();
  int get _diff => _total - widget.expectedKhr;
  bool get _needsNote => _diff.abs() >= 100;

  Future<void> _submit() async {
    final l = AppLocalizations.of(context);
    if (_useBank && (_int(_bankKhr) > 0 || _dbl(_bankUsd) > 0) && _bank == null) {
      setState(() => _error = l.drvChooseBank);
      return;
    }
    if (_needsNote && _note.text.trim().isEmpty) {
      setState(() => _error = l.drvNoteRequired);
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final r = await ApiService.collectDeliveryPayment(widget.deliveryId, {
        'cash_khr': _int(_cashKhr),
        'cash_usd': _dbl(_cashUsd),
        if (_useBank) 'bank_khr': _int(_bankKhr),
        if (_useBank) 'bank_usd': _dbl(_bankUsd),
        if (_useBank && _bank != null) 'bank_name': _bank,
        if (_useBank && _bankRef.text.trim().isNotEmpty) 'bank_ref': _bankRef.text.trim(),
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      });
      if (mounted) Navigator.pop(context, r);
    } on ApiException catch (e) {
      if (mounted) setState(() { _error = e.message; _saving = false; });
    } catch (_) {
      if (mounted) setState(() { _error = l.connectionErrorRetry; _saving = false; });
    }
  }

  InputDecoration _dec(String label, String suffix) => InputDecoration(
        labelText: label,
        suffixText: suffix,
        isDense: true,
        filled: true,
        fillColor: context.appBackground,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
      );

  Widget _num(TextEditingController c, String label, String suffix, {bool decimal = false}) => TextField(
        controller: c,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        inputFormatters: [
          decimal
              ? FilteringTextInputFormatter.allow(RegExp(r'^\d{0,6}(\.\d{0,2})?'))
              : FilteringTextInputFormatter.digitsOnly,
        ],
        decoration: _dec(label, suffix),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ok = !_needsNote;
    final diffColor = _diff == 0 || ok ? AppTheme.success : (_diff < 0 ? AppTheme.danger : AppTheme.warning);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 14, 18, 14 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l.drvVerifyPayment, style: TextStyle(color: context.appTextPrimary, fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(widget.expectedKhr > 0 ? l.drvCollectCod(AppTheme.khr(widget.expectedKhr)) : l.drvNoCodToCollect,
                style: TextStyle(color: context.appTextSecondary, fontSize: 13)),
            Text('1 USD = ${AppTheme.khr(widget.khrPerUsd)}', style: TextStyle(color: context.appTextSecondary, fontSize: 11.5)),
            const SizedBox(height: 14),
            Text(l.drvCash, style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: _num(_cashKhr, l.drvRiel, '៛')),
              const SizedBox(width: 8),
              Expanded(child: _num(_cashUsd, l.drvDollar, '\$', decimal: true)),
            ]),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _useBank,
              activeThumbColor: AppTheme.accent,
              onChanged: (v) => setState(() => _useBank = v),
              title: Text(l.drvPaidByBank, style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w600)),
            ),
            if (_useBank) ...[
              Wrap(spacing: 8, children: [
                for (final b in _banks)
                  ChoiceChip(
                    label: Text(b),
                    selected: _bank == b,
                    onSelected: (_) => setState(() => _bank = b),
                    selectedColor: AppTheme.accent.withValues(alpha: 0.15),
                  ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: _num(_bankKhr, l.drvRiel, '៛')),
                const SizedBox(width: 8),
                Expanded(child: _num(_bankUsd, l.drvDollar, '\$', decimal: true)),
              ]),
              const SizedBox(height: 8),
              TextField(controller: _bankRef, decoration: _dec(l.drvBankRef, '')),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: diffColor.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.drvTotalReceived, style: TextStyle(color: context.appTextSecondary, fontSize: 12)),
                    Text(AppTheme.khr(_total), style: TextStyle(color: context.appTextPrimary, fontSize: 20, fontWeight: FontWeight.w800)),
                  ]),
                ),
                Text(
                  _diff == 0 ? '✓' : '${_diff > 0 ? '+' : '−'}${AppTheme.khr(_diff.abs())}',
                  style: TextStyle(color: diffColor, fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ]),
            ),
            if (_needsNote) ...[
              const SizedBox(height: 8),
              TextField(controller: _note, maxLength: 200, decoration: _dec(l.drvDifferenceNote, '')),
            ],
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!, style: const TextStyle(color: AppTheme.danger, fontSize: 13)),
            ],
            const SizedBox(height: 10),
            Row(children: [
              TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(l.cancel)),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _saving ? null : _submit,
                    style: AppTheme.confirmButtonStyle(),
                    icon: _saving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.verified_rounded, size: 20),
                    label: Text(l.drvVerifyAndComplete),
                  ),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
