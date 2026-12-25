import 'dart:io';
import 'package:flutter/material.dart';
import '../../utils/app_log.dart';
import '../../l10n/app_localizations.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/firestore_message.dart';
import '../../services/firestore_chat_service.dart';
import '../../theme/app_theme.dart';
import '../../services/api_service.dart';
import '../../utils/content_filter.dart';
import '../../widgets/report_block.dart';

class RideChatScreen extends StatefulWidget {
  final String rideId;
  final int    driverId;
  final int    passengerId;
  final int    myId;
  final String myName;
  final String otherName;
  final bool   isDriver;

  const RideChatScreen({
    super.key,
    required this.rideId,
    required this.driverId,
    required this.passengerId,
    required this.myId,
    required this.myName,
    required this.otherName,
    required this.isDriver,
  });

  @override
  State<RideChatScreen> createState() => _RideChatScreenState();
}

class _RideChatScreenState extends State<RideChatScreen> {
  final _msgCtrl    = TextEditingController();
  final _scrollCtrl = ScrollController();

  String? _chatId;

  Stream<List<FirestoreMessage>>? _messages;

  /// Who the person you're talking to is, e.g. "អ្នកបើកបរ" — the header
  /// shows their name, so this makes clear it's them, not you.
  String get _otherRole => widget.isDriver
      ? AppLocalizations.of(context).passenger
      : AppLocalizations.of(context).driver;

  /// "Ride #1215", or "Delivery #5" for delivery chats (rideId "delivery-5").
  String get _tripLabel {
    final l = AppLocalizations.of(context);
    const deliveryPrefix = 'delivery-';
    return widget.rideId.startsWith(deliveryPrefix)
        ? '${l.delivery} #${widget.rideId.substring(deliveryPrefix.length)}'
        : '${l.ride} #${widget.rideId}';
  }
  bool    _loadingChat = true;
  String? _chatError;
  bool    _sending     = false;
  bool    _sendingImage = false;
  /// This user blocked the other person: their messages are hidden and
  /// nothing can be sent.
  bool    _blocked     = false;

  int get _otherId => widget.isDriver ? widget.passengerId : widget.driverId;

  @override
  void initState() {
    super.initState();
    _initChat();
    _loadBlocked();
  }

  Future<void> _loadBlocked() async {
    try {
      final blocks = await ApiService.getBlockedUsers();
      if (!mounted) return;
      setState(() => _blocked = blocks.any((b) => b.userId == _otherId));
    } catch (e) {
      AppLog.e('RideChat', 'could not load blocked people', e);
    }
  }

  Future<void> _reportMessage(FirestoreMessage msg) async {
    final blocked = await showReportUserSheet(context,
        userId: _otherId, reportContext: 'ride_chat', contextId: widget.rideId,
        messageText: msg.isImage ? '[photo] ${msg.attachmentUrl ?? ''}' : msg.message);
    if (blocked == true && mounted) setState(() => _blocked = true);
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _initChat() async {
    try {
      final id = await FirestoreChatService.getOrCreateChat(
        rideId:      widget.rideId,
        driverId:    widget.driverId,
        passengerId: widget.passengerId,
      );
      if (!mounted) return;
      setState(() {
        _chatId = id;
        // Created once — building it inside build() re-subscribed (and
        // flashed the spinner) on every rebuild, e.g. after each send.
        _messages = FirestoreChatService.messagesStream(id);
        _loadingChat = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _chatError = e.toString(); _loadingChat = false; });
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
    if (text.isEmpty || _sending || _chatId == null || _blocked) return;
    setState(() => _sending = true);
    _msgCtrl.clear();
    try {
      await FirestoreChatService.sendMessage(
        chatId:     _chatId!,
        senderId:   widget.myId,
        senderName: widget.myName,
        message:    text,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    if (_chatId == null || _sendingImage || _blocked) return;
    final picked = await ImagePicker().pickImage(
        source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 80);
    if (picked == null || !mounted) return;
    setState(() => _sendingImage = true);
    try {
      await FirestoreChatService.sendImageMessage(
        chatId:     _chatId!,
        senderId:   widget.myId,
        senderName: widget.myName,
        image:      File(picked.path),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context).couldNotSendPhoto(e)),
        backgroundColor: AppTheme.danger,
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) setState(() => _sendingImage = false);
    }
  }

  void _showAttachmentSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.appSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(Icons.photo_camera_outlined, color: AppTheme.accent),
            title: Text(AppLocalizations.of(context).takeAPhoto, style: TextStyle(color: context.appTextPrimary)),
            onTap: () {
              Navigator.pop(context);
              _pickAndSendImage(ImageSource.camera);
            },
          ),
          ListTile(
            leading: Icon(Icons.photo_library_outlined, color: AppTheme.accent),
            title: Text(AppLocalizations.of(context).uploadFromGallery, style: TextStyle(color: context.appTextPrimary)),
            onTap: () {
              Navigator.pop(context);
              _pickAndSendImage(ImageSource.gallery);
            },
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color   = widget.isDriver ? AppTheme.accent : AppTheme.accentOrange;
    final initial = widget.otherName.isNotEmpty
        ? widget.otherName[0].toUpperCase()
        : '?';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: color.withValues(alpha: 0.2),
            child: Text(initial,
                style: TextStyle(color: color, fontWeight: FontWeight.w800)),
          ),
          SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.otherName,
                style: TextStyle(
                    color: context.appTextPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700)),
            Text('$_otherRole · $_tripLabel',
                style: TextStyle(
                    color: context.appTextSecondary, fontSize: 11)),
          ]),
        ]),
        actions: [
          if (_otherId > 0)
            ReportBlockMenu(
              userId: _otherId,
              reportContext: 'ride_chat',
              contextId: widget.rideId,
              blocked: _blocked,
              onBlockedChanged: (v) => setState(() => _blocked = v),
            ),
        ],
      ),
      body: _loadingChat
          ? Center(
              child: CircularProgressIndicator(color: AppTheme.accent))
          : _chatError != null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.wifi_off,
                        color: context.appTextSecondary, size: 48),
                    SizedBox(height: 12),
                    Text(_chatError!,
                        style: TextStyle(
                            color: context.appTextSecondary),
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _loadingChat = true;
                          _chatError = null;
                        });
                        _initChat();
                      },
                      child: Text(AppLocalizations.of(context).retry),
                    ),
                  ]),
                )
              : Column(children: [
                  Expanded(
                    child: StreamBuilder<List<FirestoreMessage>>(
                      stream: _messages,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                                ConnectionState.waiting &&
                            !snapshot.hasData) {
                          return const Center(
                              child: CircularProgressIndicator(
                                  color: AppTheme.accent));
                        }
                        // A failed query (missing index, permission) used to
                        // fall through to "No messages yet" — hiding the fact
                        // that messages existed but couldn't be loaded.
                        if (snapshot.hasError) {
                          AppLog.e('RideChat', 'messages stream failed',
                              snapshot.error, snapshot.stackTrace);
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                  AppLocalizations.of(context).couldNotLoadMessages(snapshot.error ?? ''),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: AppTheme.danger)),
                            ),
                          );
                        }
                        // A blocked person's messages are hidden at once.
                        final msgs = (snapshot.data ?? [])
                            .where((m) => !_blocked || m.senderId == widget.myId)
                            .toList();
                        if (msgs.isNotEmpty) _scrollToBottom();
                        if (msgs.isEmpty) {
                          return Center(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.chat_bubble_outline,
                                      color: context.appTextSecondary
                                          .withValues(alpha: 0.4),
                                      size: 56),
                                  SizedBox(height: 12),
                                  Text(AppLocalizations.of(context).noMessagesSayHello,
                                      style: TextStyle(
                                          color:
                                              context.appTextSecondary)),
                                ]),
                          );
                        }
                        return ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.all(16),
                          itemCount: msgs.length,
                          itemBuilder: (_, i) => _Bubble(
                            msg: msgs[i],
                            isMe: msgs[i].senderId == widget.myId,
                            onReport: msgs[i].senderId == widget.myId
                                ? null
                                : () => _reportMessage(msgs[i]),
                          ),
                        );
                      },
                    ),
                  ),
                  if (_blocked)
                    BlockedChatBar(
                      onUnblock: () async {
                        try {
                          await ApiService.unblockUser(_otherId);
                          if (mounted) setState(() => _blocked = false);
                        } catch (e) {
                          AppLog.e('RideChat', 'unblock failed', e);
                        }
                      },
                    )
                  else
                  Container(
                    padding:
                        EdgeInsets.fromLTRB(12, 8, 12, 12),
                    color: context.appSurface,
                    child: SafeArea(
                      top: false,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        GestureDetector(
                          onTap: _sendingImage ? null : _showAttachmentSheet,
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                                color: context.appCardBg,
                                shape: BoxShape.circle),
                            child: _sendingImage
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        color: AppTheme.accent,
                                        strokeWidth: 2))
                                : Icon(Icons.attach_file,
                                    color: context.appTextSecondary, size: 18),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _msgCtrl,
                            style: TextStyle(
                                color: context.appTextPrimary),
                            maxLines: 3,
                            minLines: 1,
                            textAlignVertical: TextAlignVertical.center,
                            textInputAction: TextInputAction.newline,
                            onSubmitted: (_) => _send(),
                            decoration: InputDecoration(
                              hintText: AppLocalizations.of(context).typeAMessageHint,
                              hintStyle: TextStyle(
                                  color: context.appTextSecondary),
                              filled: true,
                              fillColor: context.appCardBg,
                              border: OutlineInputBorder(
                                  borderRadius:
                                      BorderRadius.circular(24),
                                  borderSide: BorderSide.none),
                              contentPadding:
                                  const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: _send,
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: const BoxDecoration(
                                color: AppTheme.accent,
                                shape: BoxShape.circle),
                            child: _sending
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        color: AppTheme.primary,
                                        strokeWidth: 2))
                                : const Icon(Icons.send,
                                    color: AppTheme.primary, size: 18),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  final FirestoreMessage msg;
  final bool isMe;
  /// Long-press → report this message (other person's messages only).
  final VoidCallback? onReport;
  const _Bubble({required this.msg, required this.isMe, this.onReport});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onReport == null ? null : () => _showActions(context),
        child: Container(
        margin: EdgeInsets.only(bottom: 10),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.72),
        padding:
            EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isMe ? AppTheme.accent : context.appSurface,
          borderRadius: BorderRadius.only(
            topLeft:     Radius.circular(16),
            topRight:    Radius.circular(16),
            bottomLeft:  Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (msg.isImage)
              GestureDetector(
                onTap: () => showDialog(
                  context: context,
                  builder: (_) => Dialog(
                    backgroundColor: Colors.transparent,
                    insetPadding: const EdgeInsets.all(12),
                    child: InteractiveViewer(
                      child: Image.network(msg.attachmentUrl!),
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    msg.attachmentUrl!,
                    width: 200,
                    fit: BoxFit.cover,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return SizedBox(
                        width: 200, height: 200,
                        child: Center(
                          child: CircularProgressIndicator(
                              color: isMe ? AppTheme.primary : AppTheme.accent, strokeWidth: 2),
                        ),
                      );
                    },
                    errorBuilder: (context, error, stack) => SizedBox(
                      width: 200, height: 120,
                      child: Center(
                        child: Icon(Icons.broken_image_outlined,
                            color: isMe ? AppTheme.primary : context.appTextSecondary),
                      ),
                    ),
                  ),
                ),
              )
            else
              Text(ContentFilter.clean(msg.message),
                  style: TextStyle(
                      color: isMe
                          ? AppTheme.primary
                          : context.appTextPrimary,
                      fontSize: 14)),
            SizedBox(height: 4),
            Text(msg.timeLabel,
                style: TextStyle(
                    color: isMe
                        ? AppTheme.primary.withValues(alpha: 0.6)
                        : context.appTextSecondary,
                    fontSize: 11)),
          ],
        ),
      ),
      ),
    );
  }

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
}
