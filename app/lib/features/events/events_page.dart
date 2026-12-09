import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_view/photo_view.dart';

import '../../core/api.dart';
import '../../core/detection.dart';
import '../../core/format.dart';
import '../../state/status.dart';
import '../detect/detect_settings_page.dart';

/// Detection log: newest first, with the annotated picture. Entries logged during a
/// kind's one-minute cooldown are marked "未通知".
class EventsPage extends ConsumerStatefulWidget {
  const EventsPage({super.key});

  @override
  ConsumerState<EventsPage> createState() => _EventsPageState();
}

class _EventsPageState extends ConsumerState<EventsPage> {
  final _items = <Detection>[];
  final _scroll = ScrollController();
  StreamSubscription<Map<String, dynamic>>? _sub;
  var _loading = false;
  var _end = false;
  var _notifiedOnly = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _more();
    });
    _sub = ref.read(serverEventsProvider).stream.listen((ev) {
      if (ev['type'] != 'detection' || !mounted) return;
      final d = Detection.fromJson(ev['detection'] as Map<String, dynamic>);
      if (_notifiedOnly && !d.notified) return;
      setState(() => _items.insert(0, d));
    });
    _reload();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _items.clear();
      _end = false;
      _error = null;
    });
    await _more();
  }

  Future<void> _more() async {
    if (_loading || _end) return;
    _loading = true;
    try {
      final page = await ref
          .read(apiProvider)!
          .detections(before: _items.isEmpty ? null : _items.last.ts, notifiedOnly: _notifiedOnly);
      if (!mounted) return;
      setState(() {
        _items.addAll(page);
        _end = page.length < 40;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _loading = false;
    }
  }

  Future<void> _delete(Detection d) async {
    try {
      await ref.read(apiProvider)!.deleteDetection(d.id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('刪除失敗：${describeError(e)}')));
      _reload();
    }
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('清除所有事件？'),
        content: const Text('所有辨識紀錄和圖片都會刪除，無法復原。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('清除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(apiProvider)!.clearDetections();
      _reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('清除失敗：${describeError(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
      child: Row(
        children: [
          FilterChip(
            label: const Text('只看已通知'),
            selected: _notifiedOnly,
            onSelected: (v) {
              _notifiedOnly = v;
              _reload();
            },
          ),
          const Spacer(),
          IconButton(
            tooltip: '辨識設定',
            icon: const Icon(Icons.tune),
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DetectSettingsPage())),
          ),
          IconButton(
            tooltip: '清除所有事件',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _items.isEmpty ? null : _clearAll,
          ),
        ],
      ),
    );

    Widget body;
    if (_error != null && _items.isEmpty) {
      body = Center(child: Text('無法載入：${describeError(_error!)}'));
    } else if (_items.isEmpty && _end) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.notifications_none, size: 48, color: scheme.outline),
              const SizedBox(height: 12),
              const Text('還沒有事件'),
              const SizedBox(height: 4),
              Text(
                'App 開著時，電腦會辨識畫面中的人、動物、車輛，\n以及玻璃破裂、煙霧警報器等聲音。',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            ],
          ),
        ),
      );
    } else if (_items.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = RefreshIndicator(
        onRefresh: _reload,
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: _items.length,
          itemBuilder: (context, i) {
            final d = _items[i];
            final showDay = i == 0 || !sameDay(_items[i - 1].ts, d.ts);
            final tile = Dismissible(
              key: ValueKey(d.id),
              direction: DismissDirection.endToStart,
              background: Container(
                color: scheme.errorContainer,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
              ),
              onDismissed: (_) {
                setState(() => _items.removeWhere((x) => x.id == d.id));
                _delete(d);
              },
              child: DetectionTile(detection: d),
            );
            if (!showDay) return tile;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(formatDay(d.ts), style: Theme.of(context).textTheme.titleSmall),
                ),
                tile,
              ],
            );
          },
        ),
      );
    }
    return Column(
      children: [
        header,
        Expanded(child: body),
      ],
    );
  }
}

/// Icon for a detection kind.
IconData detectionIcon(String kind) => switch (kind) {
  'person' => Icons.directions_walk,
  'animal' => Icons.pets,
  'vehicle' => Icons.directions_car,
  'tamper' => Icons.videocam_off,
  _ when kind.startsWith('sound:') => Icons.graphic_eq,
  _ => Icons.notifications,
};

class DetectionTile extends ConsumerWidget {
  const DetectionTile({super.key, required this.detection});

  final Detection detection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = detection;
    final api = ref.watch(apiProvider)!;
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 96,
          height: 54,
          child: d.imageUrl == null
              ? ColoredBox(color: scheme.surfaceContainerHighest, child: Icon(detectionIcon(d.kind)))
              : Image.network(
                  api.mediaUrl(d.imageUrl!),
                  fit: BoxFit.cover,
                  cacheWidth: 288,
                  errorBuilder: (_, _, _) =>
                      ColoredBox(color: scheme.surfaceContainerHighest, child: Icon(detectionIcon(d.kind))),
                ),
        ),
      ),
      title: Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Row(
        children: [
          Icon(detectionIcon(d.kind), size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(formatTime(d.ts)),
          if (!d.notified) ...[
            const SizedBox(width: 8),
            Text('未通知（1 分鐘內已通知過）', style: TextStyle(color: scheme.outline, fontSize: 12)),
          ],
        ],
      ),
      onTap: d.imageUrl == null
          ? null
          : () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetectionViewerPage(detection: d))),
    );
  }
}

class DetectionViewerPage extends ConsumerWidget {
  const DetectionViewerPage({super.key, required this.detection});

  final Detection detection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(apiProvider)!;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(detection.title, style: const TextStyle(fontSize: 16)),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(20),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(formatDateTime(detection.ts), style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ),
        ),
      ),
      body: PhotoView(
        imageProvider: NetworkImage(api.mediaUrl(detection.imageUrl!)),
        minScale: PhotoViewComputedScale.contained,
        maxScale: PhotoViewComputedScale.covered * 4,
        loadingBuilder: (_, _) => const Center(child: CircularProgressIndicator(color: Colors.white70)),
        errorBuilder: (_, _, _) => const Center(
          child: Text('無法載入圖片', style: TextStyle(color: Colors.white70)),
        ),
      ),
    );
  }
}
