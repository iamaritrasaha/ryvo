import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/ui/widgets/june_voice_input_bar.dart';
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

              // Compact mode strip (live LED, inline EN/HI/BN, animated STOP).
              JuneVoiceModeStrip(june: widget.june),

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
                    final isActiveSpeaking =
                        widget.june.speaking &&
                        !m.fromUser &&
                        idx == msgs.lastIndexWhere((x) => !x.fromUser);
                    return RyvoReveal(
                      key: ValueKey<String>('msg-$idx-${m.atMs}'),
                      offsetY: 10,
                      duration: RyvoMotion.standard,
                      child: _MessageBubble(
                        msg: m,
                        speaking: isActiveSpeaking,
                        onConfirm: () => widget.june.confirmPending(m),
                        onCancel: widget.june.cancelPending,
                      ),
                    );
                  },
                ),
              ),

              // Shared offline-only push-to-talk + text composer.
              JuneVoiceInputBar(
                june: widget.june,
                inputController: _inputCtrl,
                onSend: _send,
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
    this.speaking = false,
    required this.onConfirm,
    required this.onCancel,
  });

  final JuneChatMessage msg;
  final bool speaking;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final isUser = msg.fromUser;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: AnimatedContainer(
        duration: RyvoMotion.of(context, RyvoMotion.quick),
        margin: const EdgeInsets.only(bottom: 9),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.84,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isUser ? c.ink : c.bg,
          border: speaking ? Border.all(color: c.accent, width: 1.1) : null,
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
            if (speaking) const JuneSpeakingBars(),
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
