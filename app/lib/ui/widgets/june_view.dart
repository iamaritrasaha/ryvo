import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// June tab UI matching the approved Light & Dark mockup (`ryvo_app_preview.html`).
class JuneView extends StatefulWidget {
  const JuneView({
    super.key,
    required this.june,
    required this.room,
  });

  final JuneController june;
  final RyvoRoomController room;

  @override
  State<JuneView> createState() => _JuneViewState();
}

class _JuneViewState extends State<JuneView> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  int _lastCount = 0;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    await widget.june.send(text);
  }

  void _scrollToBottomIfNeeded(int count) {
    if (count == _lastCount) return;
    _lastCount = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[widget.june, widget.room]),
      builder: (context, _) {
        final timers = widget.room.state.currentTimers();
        final msgs = widget.june.messages;
        _scrollToBottomIfNeeded(msgs.length);

        final aiStatus = widget.june.gemini.status;
        final aiBadge = switch (aiStatus) {
          GeminiAiStatus.connected => 'AI · Connected',
          GeminiAiStatus.saved => 'AI · Ready',
          GeminiAiStatus.error => 'AI · Error',
          GeminiAiStatus.off => 'Local EN/HI/BN',
        };

        return Container(
          color: c.tile,
          child: Column(
            children: <Widget>[
              // Active timer strip or June mode pill
              RyvoCollapsible(
                open: timers.isNotEmpty,
                child: timers.isEmpty
                    ? const SizedBox.shrink()
                    : Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        color: c.accentSoft,
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: RyvoAnimatedValue(
                                valueKey:
                                    '${timers.first.channel}-${timers.first.remainingSeconds}',
                                child: Text(
                                  () {
                                    final t = timers.first;
                                    final nm = t.channel >= 1 && t.channel <= 8
                                        ? widget.room.state.names[t.channel - 1]
                                        : 'All';
                                    final act = t.action == 1 ? 'on' : 'off';
                                    final min = t.remainingSeconds ~/ 60;
                                    final sec = t.remainingSeconds % 60;
                                    final dur = min > 0
                                        ? '${min}m ${sec}s'
                                        : '${sec}s';
                                    return '$nm $act in $dur';
                                  }(),
                                  style: TextStyle(fontSize: 12.5, color: c.ink),
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  widget.room.cancelTimer(timers.first.channel),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                foregroundColor: c.accent,
                              ),
                              child: const Text(
                                'Cancel',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),

              // Compact mode header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: c.plate,
                  border: Border(bottom: BorderSide(color: c.line)),
                ),
                child: Row(
                  children: <Widget>[
                    Text(
                      aiBadge.toUpperCase(),
                      style: RyvoTheme.monoBase.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: aiStatus == GeminiAiStatus.error
                            ? c.danger
                            : (aiStatus == GeminiAiStatus.connected
                                  ? c.ok
                                  : c.ink3),
                      ),
                    ),
                    const Spacer(),
                    if (widget.june.voice.voicePrefs.muted)
                      Text(
                        'MUTED',
                        style: RyvoTheme.monoBase.copyWith(
                          fontSize: 9.5,
                          color: c.ink3,
                        ),
                      )
                    else
                      TextButton(
                        onPressed: widget.june.voice.stop,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          'STOP VOICE',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 9.5,
                            color: c.ink3,
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Messages list
              Expanded(
                child: ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(14),
                  itemCount: msgs.length + (widget.june.busy ? 1 : 0),
                  itemBuilder: (context, idx) {
                    if (idx == msgs.length) {
                      return RyvoReveal(
                        offsetY: 8,
                        duration: RyvoMotion.quick,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 9),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: c.bg,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(15),
                                topRight: Radius.circular(15),
                                bottomRight: Radius.circular(15),
                                bottomLeft: Radius.circular(5),
                              ),
                            ),
                            child: Text(
                              'Thinking…',
                              style: TextStyle(fontSize: 13, color: c.ink3),
                            ),
                          ),
                        ),
                      );
                    }
                    final m = msgs[idx];
                    return RyvoReveal(
                      key: ValueKey<String>('msg-$idx-${m.atMs}'),
                      offsetY: 10,
                      duration: RyvoMotion.standard,
                      child: _MessageBubble(
                        msg: m,
                        onConfirm: () => widget.june.confirmPending(m),
                        onCancel: widget.june.cancelPending,
                      ),
                    );
                  },
                ),
              ),

              // Input bar (native Android mic + text + send)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: c.plate,
                  border: Border(top: BorderSide(color: c.line)),
                ),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: OutlinedButton(
                        onPressed:
                            widget.june.busy ||
                                widget.june.listening ||
                                !widget.june.sttAvailable
                            ? null
                            : () => widget.june.listenWithMic(),
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          shape: const CircleBorder(),
                          side: BorderSide(color: c.lineStrong),
                          backgroundColor: widget.june.listening
                              ? c.accentSoft
                              : c.tile,
                          foregroundColor: widget.june.listening
                              ? c.accent
                              : c.ink,
                        ),
                        child: Icon(
                          widget.june.listening
                              ? Icons.mic
                              : Icons.mic_none_outlined,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: TextField(
                        controller: _inputCtrl,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        style: TextStyle(fontSize: 14, color: c.ink),
                        decoration: InputDecoration(
                          hintText: 'Message June…',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          filled: true,
                          fillColor: c.tile,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide(color: c.line),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide(color: c.line),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: RyvoPressScale(
                        scale: 0.9,
                        enabled: !widget.june.busy,
                        child: FilledButton(
                          onPressed: widget.june.busy ? null : _send,
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            shape: const CircleBorder(),
                            backgroundColor: c.accent,
                            foregroundColor: c.accentInk,
                          ),
                          child: const Icon(Icons.arrow_forward, size: 18),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.msg,
    required this.onConfirm,
    required this.onCancel,
  });

  final JuneChatMessage msg;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final isUser = msg.fromUser;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 9),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.84,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isUser ? c.ink : c.bg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(15),
            topRight: const Radius.circular(15),
            bottomLeft: Radius.circular(isUser ? 15 : 5),
            bottomRight: Radius.circular(isUser ? 5 : 15),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              msg.text,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: isUser ? c.bg : c.ink,
              ),
            ),
            if (msg.hasPendingConfirm) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: <Widget>[
                  FilledButton(
                    onPressed: onConfirm,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: c.accent,
                      foregroundColor: c.accentInk,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                    ),
                    child: Text(
                      msg.confirmLabel.isNotEmpty
                          ? msg.confirmLabel
                          : 'Turn all 8 on',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: onCancel,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: c.ink,
                      side: BorderSide(color: c.lineStrong),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                    ),
                    child: Text(
                      msg.cancelLabel.isNotEmpty ? msg.cancelLabel : 'Cancel',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
