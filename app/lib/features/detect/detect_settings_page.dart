import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/detection.dart';
import 'zone_editor_page.dart';

/// What to detect, how sure it must be, and the zones. Saved on the PC right away.
class DetectSettingsPage extends ConsumerStatefulWidget {
  const DetectSettingsPage({super.key});

  @override
  ConsumerState<DetectSettingsPage> createState() => _DetectSettingsPageState();
}

class _DetectSettingsPageState extends ConsumerState<DetectSettingsPage> {
  DetectSettings? _s;
  DetectStatus? _status;
  Object? _error;
  Timer? _saveTimer;
  Timer? _statusTimer;
  // Kept so a pending save can still run while the page closes.
  late final NvrApi _api = ref.read(apiProvider)!;

  @override
  void initState() {
    super.initState();
    _load();
    _statusTimer = Timer.periodic(const Duration(seconds: 5), (_) => _loadStatus());
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    if (_saveTimer?.isActive == true) {
      _saveTimer!.cancel();
      _save();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await _api.detectSettings();
      if (mounted) setState(() => _s = s);
      await _loadStatus();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadStatus() async {
    try {
      final st = await _api.detectStatus();
      if (mounted) setState(() => _status = st);
    } catch (_) {
      // shown as unknown
    }
  }

  /// Apply locally now, save shortly after (sliders fire many changes).
  void _update(DetectSettings s, {bool now = false}) {
    setState(() => _s = s);
    _saveTimer?.cancel();
    _saveTimer = Timer(Duration(milliseconds: now ? 0 : 600), _save);
  }

  Future<void> _save() async {
    final s = _s;
    if (s == null) return;
    try {
      await _api.saveDetectSettings(s);
      unawaited(_loadStatus());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('儲存失敗：${describeError(e)}')));
        unawaited(_load()); // show what the PC actually has
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('辨識設定')),
      body: s == null
          ? Center(child: _error != null ? Text('無法載入：${describeError(_error!)}') : const CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                _StatusCard(status: _status),
                SwitchListTile(
                  title: const Text('啟用辨識'),
                  subtitle: const Text('App 開著時才會辨識；所有 App 都關掉約 20 秒後停止'),
                  value: s.enabled,
                  onChanged: (v) => _update(s.copyWith(enabled: v), now: true),
                ),
                const Divider(),
                _Section('畫面辨識'),
                for (final k in objectKinds)
                  _KindTile(
                    kind: k,
                    setting: s.kinds[k]!,
                    enabled: s.enabled,
                    onChanged: (v, {bool now = false}) => _update(s.withKind(k, v), now: now),
                  ),
                ListTile(
                  enabled: s.enabled,
                  leading: const Icon(Icons.pentagon_outlined),
                  title: const Text('偵測區域'),
                  subtitle: Text(s.zones.isEmpty ? '未設定，偵測整個畫面' : s.zones.map((z) => z.name).join('、')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final zones = await Navigator.of(context)
                        .push<List<Zone>>(MaterialPageRoute(builder: (_) => ZoneEditorPage(zones: s.zones)));
                    if (zones != null && mounted) _update(_s!.copyWith(zones: zones), now: true);
                  },
                ),
                const Divider(),
                _Section('聲音辨識'),
                SwitchListTile(
                  title: const Text('辨識聲音'),
                  value: s.soundEnabled,
                  onChanged: s.enabled ? (v) => _update(s.copyWith(soundEnabled: v), now: true) : null,
                ),
                for (final e in soundTypes.entries)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 32, right: 16),
                    title: Text(e.value),
                    value: s.sounds.contains(e.key),
                    onChanged: s.enabled && s.soundEnabled
                        ? (v) => _update(
                            s.copyWith(
                              sounds: v == true ? [...s.sounds, e.key] : s.sounds.where((x) => x != e.key).toList(),
                            ),
                            now: true,
                          )
                        : null,
                  ),
                _ThresholdTile(
                  label: '聲音門檻',
                  hint: '越低越容易觸發，也越容易誤報',
                  value: s.soundThreshold,
                  min: .1,
                  max: .9,
                  enabled: s.enabled && s.soundEnabled,
                  onChanged: (v) => _update(s.copyWith(soundThreshold: v)),
                ),
                const Divider(),
                _Section('鏡頭'),
                SwitchListTile(
                  title: const Text('鏡頭被遮住'),
                  subtitle: const Text('畫面持續 3 秒變暗、變成一片同色或變模糊'),
                  value: s.tamperEnabled,
                  onChanged: s.enabled ? (v) => _update(s.copyWith(tamperEnabled: v), now: true) : null,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Text(
                    '同一種事件 1 分鐘內只通知一次（例如「人」和「狗叫」各自計算），期間的事件仍會記錄在「事件」分頁。',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status});
  final DetectStatus? status;

  @override
  Widget build(BuildContext context) {
    final st = status;
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, title, sub) = switch (st) {
      null => (Icons.help_outline, scheme.outline, '狀態未知', ''),
      DetectStatus(available: false) => (Icons.error_outline, scheme.error, '電腦上還沒安裝辨識元件', '請依 detector/README.md 安裝'),
      DetectStatus(enabled: false) => (Icons.pause_circle_outline, scheme.outline, '辨識已關閉', ''),
      DetectStatus(running: true) => (
        Icons.radar,
        Colors.green,
        '辨識中',
        [
          if (st.fps != null) '每秒 ${st.fps!.toStringAsFixed(1)} 張畫面',
          if (st.detectMs != null) '物件辨識 ${st.detectMs!.round()} 毫秒／張',
        ].join(' · '),
      ),
      _ => (Icons.hourglass_empty, scheme.outline, '啟動中…', ''),
    };
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(title),
        subtitle: sub.isEmpty ? null : Text(sub),
      ),
    );
  }
}

class _KindTile extends StatelessWidget {
  const _KindTile({required this.kind, required this.setting, required this.enabled, required this.onChanged});

  final String kind;
  final KindSetting setting;
  final bool enabled;
  final void Function(KindSetting, {bool now}) onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SwitchListTile(
          title: Text(objectKindNames[kind]!),
          subtitle: Text(objectKindHints[kind]!),
          value: setting.enabled,
          onChanged: enabled ? (v) => onChanged(setting.copyWith(enabled: v), now: true) : null,
        ),
        _ThresholdTile(
          label: '信心度門檻',
          value: setting.threshold,
          min: .3,
          max: .95,
          enabled: enabled && setting.enabled,
          onChanged: (v) => onChanged(setting.copyWith(threshold: v)),
        ),
      ],
    );
  }
}

class _ThresholdTile extends StatelessWidget {
  const _ThresholdTile({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onChanged,
    this.hint,
  });

  final String label;
  final String? hint;
  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.only(left: 32, right: 8),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: style),
                if (hint != null) Text(hint!, style: style?.copyWith(fontSize: 10)),
              ],
            ),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: ((max - min) * 20).round(),
              label: '${(value * 100).round()}%',
              onChanged: enabled ? onChanged : null,
            ),
          ),
          SizedBox(width: 40, child: Text('${(value * 100).round()}%')),
        ],
      ),
    );
  }
}
