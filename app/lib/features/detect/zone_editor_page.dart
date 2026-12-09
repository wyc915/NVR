import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/detection.dart';

/// Draw detection zones on the current camera picture. Pops with the new zone list
/// (or null when left without saving).
class ZoneEditorPage extends ConsumerStatefulWidget {
  const ZoneEditorPage({super.key, required this.zones});

  final List<Zone> zones;

  @override
  ConsumerState<ZoneEditorPage> createState() => _ZoneEditorPageState();
}

const _zoneColors = [Colors.amber, Colors.cyan, Colors.pinkAccent, Colors.lightGreenAccent, Colors.deepOrangeAccent];

class _ZoneEditorPageState extends ConsumerState<ZoneEditorPage> {
  late List<Zone> _zones = [...widget.zones];
  Uint8List? _frame;
  Object? _error;

  /// Corners of the zone being drawn (null = not drawing).
  List<(double, double)>? _drawing;

  @override
  void initState() {
    super.initState();
    _loadFrame();
  }

  Future<void> _loadFrame() async {
    setState(() => _error = null);
    try {
      final bytes = await ref.read(apiProvider)!.detectFrame();
      if (mounted) setState(() => _frame = Uint8List.fromList(bytes));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _tap(Offset p, Size size) {
    if (_drawing == null) return;
    setState(() => _drawing = [..._drawing!, ((p.dx / size.width).clamp(0, 1), (p.dy / size.height).clamp(0, 1))]);
  }

  Future<void> _finish() async {
    final pts = _drawing!;
    final zone = await _editZone(
      Zone(
        id: 'z${DateTime.now().millisecondsSinceEpoch}',
        name: '區域 ${_zones.length + 1}',
        points: pts,
        kinds: [...objectKinds],
      ),
      isNew: true,
    );
    if (!mounted) return;
    setState(() {
      if (zone != null) _zones = [..._zones, zone];
      _drawing = null;
    });
  }

  /// Name and kinds of a zone.
  Future<Zone?> _editZone(Zone z, {bool isNew = false}) {
    final name = TextEditingController(text: z.name);
    var kinds = {...z.kinds};
    return showDialog<Zone>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) => AlertDialog(
          title: Text(isNew ? '新增區域' : '編輯區域'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: name,
                maxLength: 20,
                decoration: const InputDecoration(labelText: '名稱', hintText: '例如：門口'),
              ),
              const SizedBox(height: 8),
              const Text('在這個區域偵測'),
              Wrap(
                spacing: 8,
                children: [
                  for (final k in objectKinds)
                    FilterChip(
                      label: Text(objectKindNames[k]!),
                      selected: kinds.contains(k),
                      onSelected: (v) => setDialog(() => v ? kinds.add(k) : kinds.remove(k)),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
              onPressed: kinds.isEmpty
                  ? null
                  : () => Navigator.pop(
                      c,
                      z.copyWith(
                        name: name.text.trim().isEmpty ? z.name : name.text.trim(),
                        kinds: objectKinds.where(kinds.contains).toList(),
                      ),
                    ),
              child: const Text('確定'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final drawing = _drawing;
    return Scaffold(
      appBar: AppBar(
        title: const Text('偵測區域'),
        actions: [
          TextButton(
            onPressed: drawing != null ? null : () => Navigator.of(context).pop(_zones),
            child: const Text('儲存'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _frame == null
                    ? ColoredBox(
                        color: Colors.black,
                        child: Center(
                          child: _error != null
                              ? TextButton.icon(
                                  onPressed: _loadFrame,
                                  icon: const Icon(Icons.refresh),
                                  label: Text('無法取得畫面：${describeError(_error!)}'),
                                )
                              : const CircularProgressIndicator(color: Colors.white70),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, box) {
                          final size = Size(box.maxWidth, box.maxHeight);
                          return GestureDetector(
                            onTapUp: (d) => _tap(d.localPosition, size),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.memory(_frame!, fit: BoxFit.fill, gaplessPlayback: true),
                                CustomPaint(painter: _ZonePainter(_zones, drawing)),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
          if (drawing != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(drawing.length < 3 ? '在畫面上依序點出區域的角（至少 3 點）' : '已點 ${drawing.length} 點，可以繼續點或按完成'),
                  ),
                  TextButton(
                    onPressed: drawing.isEmpty
                        ? null
                        : () => setState(() => _drawing = drawing.sublist(0, drawing.length - 1)),
                    child: const Text('復原'),
                  ),
                  TextButton(onPressed: () => setState(() => _drawing = null), child: const Text('取消')),
                  FilledButton(onPressed: drawing.length >= 3 ? _finish : null, child: const Text('完成')),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _zones.isEmpty ? '沒有區域時會偵測整個畫面。' : '人、動物或車輛的「腳下位置」在區域內才會通知。',
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                    ),
                  ),
                  IconButton(tooltip: '重新取得畫面', onPressed: _loadFrame, icon: const Icon(Icons.refresh)),
                  FilledButton.tonalIcon(
                    onPressed: _frame == null || _zones.length >= 10 ? null : () => setState(() => _drawing = []),
                    icon: const Icon(Icons.add),
                    label: const Text('新增區域'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          for (final (i, z) in _zones.indexed)
            ListTile(
              leading: Icon(Icons.pentagon, color: _zoneColors[i % _zoneColors.length]),
              title: Text(z.name),
              subtitle: Text(z.kinds.map((k) => objectKindNames[k]).join('、')),
              onTap: drawing != null
                  ? null
                  : () async {
                      final nz = await _editZone(z);
                      if (nz == null || !mounted) return;
                      setState(() => _zones = [for (final x in _zones) x.id == z.id ? nz : x]);
                    },
              trailing: IconButton(
                tooltip: '刪除',
                icon: const Icon(Icons.delete_outline),
                onPressed: drawing != null
                    ? null
                    : () => setState(() => _zones = _zones.where((x) => x.id != z.id).toList()),
              ),
            ),
        ],
      ),
    );
  }
}

class _ZonePainter extends CustomPainter {
  _ZonePainter(this.zones, this.drawing);

  final List<Zone> zones;
  final List<(double, double)>? drawing;

  Offset _pt((double, double) p, Size s) => Offset(p.$1 * s.width, p.$2 * s.height);

  @override
  void paint(Canvas canvas, Size size) {
    for (final (i, z) in zones.indexed) {
      final color = _zoneColors[i % _zoneColors.length];
      final path = Path()..addPolygon([for (final p in z.points) _pt(p, size)], true);
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: .18));
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: z.name,
          style: TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.w600, backgroundColor: color),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, _pt(z.points.first, size) + const Offset(4, 4));
    }
    final d = drawing;
    if (d != null && d.isNotEmpty) {
      final pts = [for (final p in d) _pt(p, size)];
      final line = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      canvas.drawPath(Path()..addPolygon(pts, d.length >= 3), line);
      for (final p in pts) {
        canvas.drawCircle(p, 6, Paint()..color = Colors.white);
        canvas.drawCircle(p, 4, Paint()..color = Colors.blue);
      }
    }
  }

  @override
  bool shouldRepaint(_ZonePainter old) => true;
}
