import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_ota_client.dart';
import 'package:ryvo/ui/widgets/ryvo_motion.dart';

/// Firmware Update card matching the approved redesign (`55_update_ui.js`):
/// hero status + Installed/Latest pair + release notes + restart warning +
/// explicit confirmation + observable steps + offline `.bin` upload card.
class FirmwareUpdateCard extends StatelessWidget {
  const FirmwareUpdateCard({super.key, required this.ota});

  final RyvoOtaController ota;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return ListenableBuilder(
      listenable: ota,
      builder: (context, _) {
        final (badgeColor, iconData) = switch (ota.phase) {
          OtaPhase.updated || OtaPhase.upToDate => (
            c.ok,
            Icons.check_circle_outline,
          ),
          OtaPhase.available => (c.accent, Icons.arrow_circle_down_outlined),
          OtaPhase.downloading ||
          OtaPhase.sending ||
          OtaPhase.installing ||
          OtaPhase.checking ||
          OtaPhase.confirming => (
            c.warn,
            Icons.downloading_outlined,
          ),
          OtaPhase.unconfirmed => (c.warn, Icons.warning_amber_outlined),
          OtaPhase.rolledBack => (c.danger, Icons.restore),
          OtaPhase.failed => (c.danger, Icons.cancel_outlined),
          OtaPhase.idle => (c.ink3, Icons.info_outline),
        };
        final info = ota.info;
        final file = ota.selectedFile;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Main GitHub OTA card
            Material(
              color: c.plate,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: ota.phase == OtaPhase.available
                      ? c.accent
                      : (ota.phase == OtaPhase.failed
                            ? c.dangerLine
                            : c.line),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'FIRMWARE',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: c.ink2,
                            ),
                          ),
                        ),
                        Text(
                          ota.badge,
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: badgeColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 11),

                    // Hero row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(iconData, size: 28, color: badgeColor),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                ota.headline,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                              if (ota.description.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 3),
                                Text(
                                  ota.description,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.35,
                                    color: c.ink2,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Installed / Latest version pair
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _VerCell(
                            label: ota.leftLabel,
                            value: ota.leftValue,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _VerCell(
                            label: ota.rightLabel,
                            value: ota.rightValue,
                            accent: ota.phase == OtaPhase.available,
                            ok: ota.phase == OtaPhase.upToDate ||
                                ota.phase == OtaPhase.updated,
                          ),
                        ),
                      ],
                    ),

                    // Release notes (only when available)
                    if (ota.phase == OtaPhase.available && info != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: c.bgSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.line),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'RELEASE NOTES',
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: c.ink3,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              info.summary.isNotEmpty
                                  ? info.summary
                                  : 'No release notes provided in the manifest.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: info.summary.isNotEmpty ? c.ink : c.ink3,
                              ),
                            ),
                            if (info.releaseUrl.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 4),
                              SelectableText(
                                info.releaseUrl,
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 10,
                                  color: c.accent,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.accent),
                        ),
                        child: Text(
                          'Restart warning: Ryvo restarts during installation. '
                          'All switches turn off and stay off afterward.',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                      ),
                    ],

                    // Progress bar + observable steps
                    if (ota.showBar) ...<Widget>[
                      const SizedBox(height: 11),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              ota.barLabel,
                              overflow: TextOverflow.ellipsis,
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 10.5,
                                color: c.ink2,
                              ),
                            ),
                          ),
                          if (!ota.barIndeterminate && ota.barPct != null)
                            Text(
                              '${ota.barPct!.round()}%',
                              style: RyvoTheme.monoBase.copyWith(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          minHeight: 7,
                          value: ota.barIndeterminate
                              ? null
                              : ((ota.barPct ?? 0) / 100).clamp(0.0, 1.0),
                          backgroundColor: c.bgSubtle,
                          color: switch (ota.barTone) {
                            'ok' => c.ok,
                            'err' => c.danger,
                            'warn' => c.warn,
                            _ => c.accent,
                          },
                        ),
                      ),
                    ],
                    if (ota.steps.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 9),
                      for (final st in ota.steps) _StepRow(item: st),
                    ],

                    // Error / unconfirmed box
                    if (ota.errRaw.isNotEmpty || ota.errHint.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: ota.phase == OtaPhase.unconfirmed
                              ? c.bgSubtle
                              : c.dangerSoft,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: ota.phase == OtaPhase.unconfirmed
                                ? c.lineStrong
                                : c.dangerLine,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            if (ota.errRaw.isNotEmpty)
                              Text(
                                ota.errRaw,
                                style: RyvoTheme.monoBase.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: ota.phase == OtaPhase.unconfirmed
                                      ? c.warn
                                      : c.danger,
                                ),
                              ),
                            if (ota.errHint.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 3),
                              Text(
                                ota.errHint,
                                style: TextStyle(fontSize: 12, color: c.ink2),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: ota.busy ? null : ota.checkForUpdates,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 42),
                            ),
                            child: const Text('Check for updates'),
                          ),
                        ),
                        if (ota.canInstall) ...<Widget>[
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: () => ota.setShowConfirm(true),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                backgroundColor: c.accent,
                                foregroundColor: c.accentInk,
                              ),
                              child: Text(
                                ota.phase == OtaPhase.failed
                                    ? 'Try again'
                                    : 'Install update',
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),

                    RyvoCollapsible(
                      open: ota.showConfirm,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: c.accent, width: 1.4),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                'Install ${info?.latestVersion.isNotEmpty == true ? info!.latestVersion : 'this update'} '
                                'and restart Ryvo? All switches turn off during restart and stay off afterward.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink,
                                ),
                              ),
                              const SizedBox(height: 9),
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () => ota.setShowConfirm(false),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(0, 42),
                                      ),
                                      child: const Text('Not now'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: FilledButton(
                                      onPressed: ota.installUpdate,
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(0, 42),
                                        backgroundColor: c.accent,
                                        foregroundColor: c.accentInk,
                                      ),
                                      child: const Text('Install & restart'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 10),

            // Install from a file (offline local .bin upload)
            Material(
              color: c.plate,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: c.line),
              ),
              child: Padding(
                padding: const EdgeInsets.all(13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'INSTALL FROM A FILE',
                            style: RyvoTheme.monoBase.copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: c.ink2,
                            ),
                          ),
                        ),
                        Text(
                          'Offline',
                          style: RyvoTheme.monoBase.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: c.ink3,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Upload a .bin file over local Wi-Fi. Ryvo restarts with all switches off.',
                      style: TextStyle(fontSize: 12, color: c.ink3),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: ota.busy ? null : ota.pickBinFile,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 42),
                              alignment: Alignment.centerLeft,
                            ),
                            child: Text(
                              file != null
                                  ? '${file.name} (${RyvoOtaMeta.formatBytes(file.sizeBytes)})'
                                  : 'Choose .bin firmware file',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, color: c.ink),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: ota.busy || file == null
                              ? null
                              : ota.uploadSelectedFile,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            backgroundColor: c.ink,
                            foregroundColor: c.bg,
                          ),
                          child: const Text('Upload'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _VerCell extends StatelessWidget {
  const _VerCell({
    required this.label,
    required this.value,
    this.accent = false,
    this.ok = false,
  });

  final String label;
  final String value;
  final bool accent;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.tile,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: RyvoTheme.monoBase.copyWith(fontSize: 9.5, color: c.ink3),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: RyvoTheme.monoBase.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: accent ? c.accent : (ok ? c.ok : c.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.item});

  final OtaStepItem item;

  @override
  Widget build(BuildContext context) {
    final c = RyvoColors.of(context);
    final dotColor = switch (item.state) {
      'done' => c.ok,
      'active' => c.accent,
      'warn' => c.warn,
      'fail' => c.danger,
      _ => c.lineStrong,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.ink,
              ),
            ),
          ),
          Text(
            item.detail,
            style: RyvoTheme.monoBase.copyWith(fontSize: 10.5, color: c.ink3),
          ),
        ],
      ),
    );
  }
}
