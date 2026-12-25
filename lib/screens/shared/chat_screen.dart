import 'dart:async';
import 'package:flutter/material.dart';
import 'package:autoride_superapp/l10n/app_localizations.dart';
import 'package:autoride_superapp/theme/app_theme.dart';
import 'package:autoride_superapp/services/api_service.dart';
import 'package:autoride_superapp/services/realtime_service.dart';
import 'package:autoride_superapp/models/conversation_model.dart';
import 'package:autoride_superapp/models/chat_message_model.dart';
import '../passenger/support_screen.dart';
import '../../utils/content_filter.dart';
import '../../widgets/report_block.dart';

class ChatScreen extends StatefulWidget {
  final bool isDriver;
  const ChatScreen({super.key, required this.isDriver});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<ConversationModel> _conversations = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadConversations();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadConversations() async {
    setState(() { _loading = true; _error = null; });
    try {
      final list = await ApiService.getConversations();
      if (!mounted) return;
      setState(() { _conversations = list; _loading = false; });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() { _error = e.message; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context).messages),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppTheme.accent,
          labelColor: AppTheme.accent,
          unselectedLabelColor: context.appTextSecondary,
          tabs: [Tab(text: AppLocalizations.of(context).chatsTab), Tab(text: AppLocalizations.of(context).support)],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _ConversationsTab(
            conversations: _conversations,
            loading: _loading,
            error: _error,
            isDriver: widget.isDriver,
            onRefresh: _loadConversations,
          ),
          const _SupportTab(),
        ],
      ),
    );
  }
}

// ── Conversations list tab ─────────────────────────────────────────────────────
class _ConversationsTab extends StatelessWidget {
  final List<ConversationModel> conversations;
  final bool loading;
  final String? error;
  final bool isDriver;
  final VoidCallback onRefresh;

  const _ConversationsTab({
    required this.conversations,
    required this.loading,
    required this.error,
    required this.isDriver,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      if (!isDriver) ...[
        _SupportTile(),
        Divider(height: 1, color: context.appCardBg),
      ],
      Expanded(child: _buildBody(context)),
    ]);
  }

  Widget _buildBody(BuildContext context) {
    if (loading) {
      return const Center(child: CircularProgressIndicator(color: AppTheme.accent));
    }

    if (error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.wifi_off, color: context.appTextSecondary, size: 48),
          SizedBox(height: 12),
          Text(error!, style: TextStyle(color: context.appTextSecondary), textAlign: TextAlign.center),
          const SizedBox(height: 16),
          ElevatedButton(onPressed: onRefresh, child: Text(AppLocalizations.of(context).retry)),
        ]),
      );
    }

    if (conversations.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.chat_bubble_outline, color: context.appTextSecondary.withValues(alpha: 0.4), size: 64),
          SizedBox(height: 16),
          Text(AppLocalizations.of(context).noConversationsYet, style: TextStyle(color: context.appTextSecondary, fontSize: 16)),
          SizedBox(height: 8),
          Text(AppLocalizations.of(context).driverMessagesHint,
              style: TextStyle(color: context.appTextSecondary, fontSize: 13), textAlign: TextAlign.center),
        ]),
      );
    }

    return RefreshIndicator(
      onRefresh: () async => onRefresh(),
      color: AppTheme.accent,
      child: ListView.separated(
        padding: EdgeInsets.symmetric(vertical: 8),
        itemCount: conversations.length,
        separatorBuilder: (_, __) => Divider(height: 1, color: context.appCardBg, indent: 72),
        itemBuilder: (context, i) {
          final conv = conversations[i];
          final other = isDriver ? conv.passenger : conv.driver;
          final otherName = other?.name ?? conv.topic;
          final initial = otherName.isNotEmpty ? otherName[0].toUpperCase() : '?';
          final color = isDriver ? AppTheme.accent : AppTheme.accentOrange;

          return ListTile(
            contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: CircleAvatar(
              radius: 24,
              backgroundColor: color.withValues(alpha: 0.2),
              child: Text(initial, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 18)),
            ),
            title: Text(otherName,
                style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w600, fontSize: 15)),
            subtitle: Text(conv.topic,
                style: TextStyle(color: context.appTextSecondary, fontSize: 12)),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  conv.updatedAt.length >= 16 ? conv.updatedAt.substring(11, 16) : '',
                  style: TextStyle(color: context.appTextSecondary, fontSize: 11),
                ),
                SizedBox(height: 4),
                Container(
                  width: 8, height: 8,
                  decoration: BoxDecoration(
                    color: conv.status == 'active' ? AppTheme.success : context.appTextSecondary,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => ConversationDetailScreen(
                conversation: conv,
                isDriver: isDriver,
              )),
            ),
          );
        },
      ),
    );
  }
}

// Persistent entry point so a passenger can always reach the company —
// regardless of whether they have any ride conversations yet.
class _SupportTile extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    leading: CircleAvatar(
      radius: 24,
      backgroundColor: AppTheme.accent.withValues(alpha: 0.15),
      child: Icon(Icons.support_agent, color: AppTheme.accent, size: 24),
    ),
    title: Text(AppLocalizations.of(context).rotehSupport,
        style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w700, fontSize: 15)),
    subtitle: Text(AppLocalizations.of(context).chatWithOurTeam,
        style: TextStyle(color: context.appTextSecondary, fontSize: 12)),
    trailing: Icon(Icons.chevron_right, color: context.appTextSecondary),
    onTap: () => Navigator.push(context,
        MaterialPageRoute(builder: (_) => const SupportChatScreen())),
  );
}

// ── Conversation detail (messages thread) ─────────────────────────────────────
class ConversationDetailScreen extends StatefulWidget {
  final ConversationModel conversation;
  final bool isDriver;

  const ConversationDetailScreen({super.key, required this.conversation, required this.isDriver});

  @override
  State<ConversationDetailScreen> createState() => _ConversationDetailScreenState();
}

class _ConversationDetailScreenState extends State<ConversationDetailScreen> {
  final _msgCtrl    = TextEditingController();
  final _scrollCtrl = ScrollController();
  List<ChatMessageModel> _messages = [];
  bool _loading = true;
  bool _sending = false;
  int? _myId;
  // New messages are pushed over Reverb (conversation.{id}); polling is the fallback.
  late final AdaptivePoller _poller = AdaptivePoller(
    onPoll:       () => _loadMessages(silent: true),
    fastInterval: const Duration(seconds: 5),
  );
  RealtimeSubscription? _messageSub;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _poller.stop();
    _messageSub?.cancel();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// This user blocked the other person: their messages are hidden.
  bool _blocked = false;

  int get _otherId => widget.isDriver ? widget.conversation.passengerId : widget.conversation.driverId;

  Future<void> _reportMessage(ChatMessageModel msg) async {
    final blocked = await showReportUserSheet(context,
        userId: _otherId, reportContext: 'chat',
        contextId: '${widget.conversation.id}', messageText: msg.message);
    if (blocked == true && mounted) setState(() => _blocked = true);
  }

  Future<void> _init() async {
    final saved = await ApiService.getSavedUser();
    _myId = saved?.id;
    ApiService.getBlockedUsers().then((blocks) {
      if (mounted) setState(() => _blocked = blocks.any((b) => b.userId == _otherId));
    }).catchError((_) {});
    await _loadMessages();
    if (!mounted) return;
    _poller.start();
    _messageSub = RealtimeService.instance.subscribe(
      'conversation.${widget.conversation.id}',
      (_, __) => _poller.pokeNow(),
    );
  }

  Future<void> _loadMessages({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final msgs = await ApiService.getMessages(widget.conversation.id);
      if (!mounted) return;
      setState(() { _messages = msgs; _loading = false; });
      _scrollToBottom();
    } catch (_) {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send() async {
    final text = ContentFilter.clean(_msgCtrl.text.trim());
    if (text.isEmpty || _sending || _blocked) return;
    setState(() { _sending = true; });
    _msgCtrl.clear();

    try {
      final msg = await ApiService.sendMessage(widget.conversation.id, text);
      if (!mounted) return;
      setState(() { _messages.add(msg); _sending = false; });
      _scrollToBottom();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.message),
        backgroundColor: AppTheme.danger,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ));
    } catch (_) {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final other = widget.isDriver ? widget.conversation.passenger : widget.conversation.driver;
    final title = other?.name ?? widget.conversation.topic;
    final color = widget.isDriver ? AppTheme.accent : AppTheme.accentOrange;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: color.withValues(alpha: 0.2),
            child: Text(
              title.isNotEmpty ? title[0].toUpperCase() : '?',
              style: TextStyle(color: color, fontWeight: FontWeight.w800),
            ),
          ),
          SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: context.appTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
            Text(widget.conversation.topic, style: TextStyle(color: context.appTextSecondary, fontSize: 11)),
          ]),
        ]),
        actions: [
          IconButton(icon: Icon(Icons.refresh, color: context.appTextSecondary),
              onPressed: () => _loadMessages()),
          if (_otherId > 0)
            ReportBlockMenu(
              userId: _otherId,
              reportContext: 'chat',
              contextId: '${widget.conversation.id}',
              blocked: _blocked,
              onBlockedChanged: (v) => setState(() => _blocked = v),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? Center(child: CircularProgressIndicator(color: AppTheme.accent))
                : _messages.isEmpty
                    ? Center(child: Text(AppLocalizations.of(context).noMessagesSayHello,
                          style: TextStyle(color: context.appTextSecondary)))
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.all(16),
                        itemCount: _messages.length,
                        itemBuilder: (context, i) {
                          final msg = _messages[i];
                          final isMe = msg.senderId == _myId;
                          // A blocked person's messages are hidden at once.
                          if (_blocked && !isMe) return const SizedBox.shrink();
                          return _MessageBubble(msg: msg, isMe: isMe,
                              onReport: isMe ? null : () => _reportMessage(msg));
                        },
                      ),
          ),
          if (_blocked)
            BlockedChatBar(onUnblock: () async {
              try {
                await ApiService.unblockUser(_otherId);
                if (mounted) setState(() => _blocked = false);
              } catch (_) {}
            })
          else
          Container(
            padding: EdgeInsets.fromLTRB(12, 8, 12, 12),
            color: context.appSurface,
            child: SafeArea(
              top: false,
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    style: TextStyle(color: context.appTextPrimary),
                    maxLines: 3,
                    minLines: 1,
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                      hintText: AppLocalizations.of(context).typeAMessageHint,
                      hintStyle: TextStyle(color: context.appTextSecondary),
                      filled: true,
                      fillColor: context.appCardBg,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _send,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: const BoxDecoration(color: AppTheme.accent, shape: BoxShape.circle),
                    child: _sending
                        ? const SizedBox(width: 18, height: 18,
                            child: CircularProgressIndicator(color: AppTheme.primary, strokeWidth: 2))
                        : const Icon(Icons.send, color: AppTheme.primary, size: 18),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Message bubble ─────────────────────────────────────────────────────────────
class _MessageBubble extends StatelessWidget {
  final ChatMessageModel msg;
  final bool isMe;
  /// Long-press → report this message (other person's messages only).
  final VoidCallback? onReport;

  const _MessageBubble({required this.msg, required this.isMe, this.onReport});

  void _showActions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.appSurface,
      builder: (sheet) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.flag_outlined, color: AppTheme.danger),
          title: Text(AppLocalizations.of(context).reportMessageAction,
              style: const TextStyle(color: AppTheme.danger)),
          onTap: () {
            Navigator.pop(sheet);
            onReport?.call();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onReport == null ? null : () => _showActions(context),
        child: Container(
        margin: EdgeInsets.only(bottom: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.72),
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isMe ? AppTheme.accent : context.appSurface,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!isMe && msg.sender != null)
              Padding(
                padding: EdgeInsets.only(bottom: 4),
                child: Text(msg.sender!.name,
                    style: TextStyle(color: AppTheme.accent, fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            Text(ContentFilter.clean(msg.message),
                style: TextStyle(color: isMe ? AppTheme.primary : context.appTextPrimary, fontSize: 14)),
            SizedBox(height: 4),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(msg.timeLabel,
                  style: TextStyle(
                      color: isMe ? AppTheme.primary.withValues(alpha: 0.6) : context.appTextSecondary,
                      fontSize: 11)),
              if (isMe) ...[
                const SizedBox(width: 4),
                Icon(
                  msg.isRead ? Icons.done_all : Icons.done,
                  size: 12,
                  color: msg.isRead ? AppTheme.success : AppTheme.primary.withValues(alpha: 0.6),
                ),
              ],
            ]),
          ],
        ),
      ),
      ),
    );
  }
}

// ── Support tab (static FAQ) ───────────────────────────────────────────────────
class _SupportTab extends StatelessWidget {
  const _SupportTab();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(AppLocalizations.of(context).howCanWeHelp,
              style: TextStyle(color: context.appTextPrimary, fontSize: 20, fontWeight: FontWeight.w700)),
          SizedBox(height: 16),
          TextField(
            style: TextStyle(color: context.appTextPrimary),
            decoration: InputDecoration(
              hintText: AppLocalizations.of(context).searchForHelp,
              hintStyle: TextStyle(color: context.appTextSecondary),
              prefixIcon: Icon(Icons.search, color: context.appTextSecondary),
              filled: true,
              fillColor: context.appSurface,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
          SizedBox(height: 24),
          Text(AppLocalizations.of(context).quickHelp,
              style: TextStyle(color: context.appTextSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
          SizedBox(height: 12),
          ...[
            (AppLocalizations.of(context).qhDriverLate,  Icons.schedule_outlined,    AppTheme.warning),
            (AppLocalizations.of(context).qhOvercharged, Icons.receipt_outlined,     AppTheme.danger),
            (AppLocalizations.of(context).qhLostItem,    Icons.inventory_2_outlined, AppTheme.accent),
            (AppLocalizations.of(context).qhSafetyIssue, Icons.shield_outlined,      AppTheme.danger),
            (AppLocalizations.of(context).qhCancelTrip,  Icons.cancel_outlined,      context.appTextSecondary),
          ].map((item) => Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Material(
              color: context.appSurface,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(item.$2, color: item.$3, size: 20),
                title: Text(item.$1, style: TextStyle(color: context.appTextPrimary, fontSize: 14)),
                trailing: Icon(Icons.chevron_right, color: context.appTextSecondary, size: 18),
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => SupportScreen(initialSubject: item.$1))),
              ),
            ),
          )),
          SizedBox(height: 20),
          Container(
            padding: EdgeInsets.all(16),
            decoration: BoxDecoration(color: context.appSurface, borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              Container(
                padding: EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.headset_mic_outlined, color: AppTheme.accent, size: 24),
              ),
              SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(AppLocalizations.of(context).support247,
                    style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w600)),
                SizedBox(height: 4),
                Text(AppLocalizations.of(context).openTicketReplyHere,
                    style: TextStyle(color: context.appTextSecondary, fontSize: 12)),
              ])),
              GestureDetector(
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const SupportChatScreen())),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(color: AppTheme.accent, borderRadius: BorderRadius.circular(10)),
                  child: Text(AppLocalizations.of(context).chatNow,
                      style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}
