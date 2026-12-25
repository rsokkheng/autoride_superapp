import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';

/// Report and block another user (App Store Guideline 1.2). Used from trip
/// chat, conversations and the rating screens.

/// Where the report comes from: ride_chat | chat | ride | delivery | rating.
typedef ReportContext = String;

/// Asks "Block this person?" and blocks them. Returns true once blocked.
Future<bool> confirmBlockUser(BuildContext context, {required int userId}) async {
  final l = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(l.blockConfirmTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
      content: Text(l.blockConfirmBody),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: AppTheme.confirmButtonStyle(background: AppTheme.danger),
          child: Text(l.blockAction),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;

  try {
    await ApiService.blockUser(userId);
  } catch (e) {
    if (context.mounted) _showError(context, e);
    return false;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.blockedDone)));
  }
  return true;
}

/// Opens the report sheet: reason, details, "also block". Returns true when
/// the person ended up blocked, false/null otherwise.
Future<bool?> showReportUserSheet(
  BuildContext context, {
  int? userId,
  required ReportContext reportContext,
  String? contextId,
  String? messageText,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.appSurface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _ReportSheet(
      userId: userId,
      reportContext: reportContext,
      contextId: contextId,
      messageText: messageText,
    ),
  );
}

/// The "Report / Block" ⋮ menu for an app bar.
class ReportBlockMenu extends StatelessWidget {
  final int userId;
  final ReportContext reportContext;
  final String? contextId;
  final bool blocked;
  /// Called after the person is blocked (true) or unblocked (false).
  final ValueChanged<bool> onBlockedChanged;

  const ReportBlockMenu({
    super.key,
    required this.userId,
    required this.reportContext,
    this.contextId,
    required this.blocked,
    required this.onBlockedChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, color: context.appTextSecondary),
      onSelected: (v) async {
        switch (v) {
          case 'report':
            final nowBlocked = await showReportUserSheet(context,
                userId: userId, reportContext: reportContext, contextId: contextId);
            if (nowBlocked == true) onBlockedChanged(true);
          case 'block':
            if (await confirmBlockUser(context, userId: userId)) onBlockedChanged(true);
          case 'unblock':
            try {
              await ApiService.unblockUser(userId);
              onBlockedChanged(false);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.unblockedDone)));
              }
            } catch (e) {
              if (context.mounted) _showError(context, e);
            }
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: 'report', child: _item(Icons.flag_outlined, l.reportAction, AppTheme.danger)),
        blocked
            ? PopupMenuItem(value: 'unblock', child: _item(Icons.lock_open_rounded, l.unblockAction, null))
            : PopupMenuItem(value: 'block', child: _item(Icons.block_rounded, l.blockAction, AppTheme.danger)),
      ],
    );
  }

  Widget _item(IconData icon, String label, Color? color) => Row(children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(color: color)),
      ]);
}

class _ReportSheet extends StatefulWidget {
  final int? userId;
  final ReportContext reportContext;
  final String? contextId;
  final String? messageText;

  const _ReportSheet({this.userId, required this.reportContext, this.contextId, this.messageText});

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  final _details = TextEditingController();
  String? _reason;
  bool _block = true;
  bool _sending = false;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_reason == null || _sending) return;
    setState(() => _sending = true);
    final l = AppLocalizations.of(context);
    try {
      await ApiService.reportUser(
        userId: widget.userId,
        context: widget.reportContext,
        contextId: widget.contextId,
        reason: _reason!,
        details: _details.text,
        messageText: widget.messageText,
        block: _block,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      _showError(context, e);
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.reportSent)));
    Navigator.pop(context, _block);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final reasons = [
      ('harassment', l.reportReasonHarassment),
      ('inappropriate', l.reportReasonInappropriate),
      ('spam', l.reportReasonSpam),
      ('safety', l.reportReasonSafety),
      ('fraud', l.reportReasonFraud),
      ('other', l.reportReasonOther),
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Center(child: Container(width: 40, height: 4,
                decoration: BoxDecoration(color: context.appTextSecondary.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 16),
            Text(widget.messageText != null ? l.reportMessageAction : l.reportPersonTitle,
                style: TextStyle(color: context.appTextPrimary, fontSize: 18, fontWeight: FontWeight.w800)),
            if (widget.messageText != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: context.appCardBg, borderRadius: BorderRadius.circular(10)),
                child: Text(widget.messageText!, maxLines: 4, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.appTextSecondary, fontStyle: FontStyle.italic)),
              ),
            ],
            const SizedBox(height: 14),
            Text(l.reportWhatHappened, style: TextStyle(color: context.appTextSecondary, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            RadioGroup<String>(
              groupValue: _reason,
              onChanged: (v) => setState(() => _reason = v),
              child: Column(children: [
                for (final (value, label) in reasons)
                  RadioListTile<String>(
                    value: value,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppTheme.accent,
                    title: Text(label, style: TextStyle(color: context.appTextPrimary)),
                  ),
              ]),
            ),
            TextField(
              controller: _details,
              maxLines: 3,
              maxLength: 2000,
              decoration: InputDecoration(
                hintText: l.reportDetailsHint,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            CheckboxListTile(
              value: _block,
              onChanged: (v) => setState(() => _block = v ?? false),
              contentPadding: EdgeInsets.zero,
              activeColor: AppTheme.danger,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l.reportAlsoBlock, style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w600)),
              subtitle: Text(l.reportAlsoBlockSub, style: TextStyle(color: context.appTextSecondary, fontSize: 12)),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity, height: 50,
              child: ElevatedButton(
                onPressed: _reason == null || _sending ? null : _send,
                style: AppTheme.confirmButtonStyle(background: AppTheme.danger),
                child: _sending
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : Text(l.reportSend),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

void _showError(BuildContext context, Object e) {
  final l = AppLocalizations.of(context);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(e is ApiException ? e.message : l.connectionErrorRetry),
    backgroundColor: AppTheme.danger,
  ));
}

/// Replaces a chat's input bar after the user blocked the other person.
class BlockedChatBar extends StatelessWidget {
  final VoidCallback onUnblock;
  const BlockedChatBar({super.key, required this.onUnblock});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      color: context.appSurface,
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: SafeArea(
        top: false,
        child: Row(children: [
          const Icon(Icons.block_rounded, color: AppTheme.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(l.blockedChatNotice,
              style: TextStyle(color: context.appTextSecondary, fontSize: 13))),
          TextButton(onPressed: onUnblock, child: Text(l.unblockAction)),
        ]),
      ),
    );
  }
}

/// Settings → Blocked people: everyone this user blocked, with Unblock.
class BlockedPeopleScreen extends StatefulWidget {
  const BlockedPeopleScreen({super.key});

  @override
  State<BlockedPeopleScreen> createState() => _BlockedPeopleScreenState();
}

class _BlockedPeopleScreenState extends State<BlockedPeopleScreen> {
  List<BlockedUser>? _blocks;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await ApiService.getBlockedUsers();
      if (mounted) setState(() { _blocks = list; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _unblock(BlockedUser b) async {
    try {
      await ApiService.unblockUser(b.userId);
      if (!mounted) return;
      setState(() => _blocks?.removeWhere((x) => x.userId == b.userId));
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).unblockedDone)));
    } catch (e) {
      if (mounted) _showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final blocks = _blocks;
    return Scaffold(
      appBar: AppBar(title: Text(l.blockedPeople)),
      body: _error != null
          ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(_error is ApiException ? (_error as ApiException).message : l.connectionErrorRetry,
                  style: TextStyle(color: context.appTextSecondary), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _load, child: Text(l.retry)),
            ]))
          : blocks == null
              ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
              : blocks.isEmpty
                  ? Center(child: Text(l.noBlockedPeople, style: TextStyle(color: context.appTextSecondary)))
                  : ListView.separated(
                      itemCount: blocks.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final b = blocks[i];
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppTheme.accent.withValues(alpha: 0.15),
                            child: Text(b.name.isNotEmpty ? b.name[0].toUpperCase() : '?',
                                style: const TextStyle(color: AppTheme.accent, fontWeight: FontWeight.w800)),
                          ),
                          title: Text(b.name, style: TextStyle(color: context.appTextPrimary)),
                          subtitle: b.role == null ? null : Text(b.role == 'driver' ? l.driver : l.passenger,
                              style: TextStyle(color: context.appTextSecondary)),
                          trailing: TextButton(onPressed: () => _unblock(b), child: Text(l.unblockAction)),
                        );
                      },
                    ),
    );
  }
}
