import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/state/june_controller.dart';
import 'package:ryvo/state/ryvo_room_controller.dart';
import 'package:ryvo/ui/widgets/june_voice_input_bar.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// June tab UI using the shared June components (`JuneVoiceModeStrip`,
/// `JuneChatList`, `JuneVoiceInputBar`) matching Ryvo's Light & Dark theme.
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
          duration: RyvoMotion.of(context, RyvoMotion.quick),
          curve: RyvoMotion.curve,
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
        _scrollToBottomIfNeeded(
          widget.june.messages.length + (widget.june.busy ? 1 : 0),
        );

        return Container(
          color: c.tile,
          child: Column(
            children: <Widget>[
              // Active timer strip
              RyvoCollapsible(
                open: timers.isNotEmpty,
                child: timers.isEmpty
                    ? const SizedBox.shrink()
                    : Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          border: Border(bottom: BorderSide(color: c.line)),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: RyvoAnimatedValue(
                                valueKey:
                                    '${timers.first.channel}-${timers.first.remainingSeconds}',
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    () {
                                      final t = timers.first;
                                      final nm =
                                          t.channel >= 1 && t.channel <= 8
                                          ? widget
                                                .room
                                                .state
                                                .names[t.channel - 1]
                                          : 'All';
                                      final act = t.action == 1 ? 'on' : 'off';
                                      final min = t.remainingSeconds ~/ 60;
                                      final sec = t.remainingSeconds % 60;
                                      final dur = min > 0
                                          ? '${min}m ${sec}s'
                                          : '${sec}s';
                                      return '$nm $act in $dur';
                                    }(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: c.ink,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  widget.room.cancelTimer(timers.first.channel),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 36),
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

              // Shared mode strip (LED status + EN / हिं / বাং selector).
              JuneVoiceModeStrip(june: widget.june),

              // Shared messages list (includes heard-transcript thinking bubble).
              Expanded(
                child: JuneChatList(
                  june: widget.june,
                  scrollController: _scrollCtrl,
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
