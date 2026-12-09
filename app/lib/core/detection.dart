/// Detection (objects, sounds, camera blocked): results and settings.
/// Server side: server/src/detect/detector.ts.
library;

/// Object kinds; people and animals are separate.
const objectKinds = ['person', 'animal', 'vehicle'];
const objectKindNames = {'person': '人', 'animal': '動物', 'vehicle': '車輛'};
const objectKindHints = {'person': '人', 'animal': '貓、狗、鳥等動物', 'vehicle': '汽車、機車、腳踏車、公車、卡車'};

/// Sound events the server can recognize.
const soundTypes = {
  'glass': '玻璃破裂',
  'dog_bark': '狗叫',
  'baby_cry': '嬰兒哭',
  'scream': '尖叫',
  'smoke_alarm': '煙霧警報器',
  'knock': '敲門聲',
};

class Detection {
  const Detection({
    required this.id,
    required this.ts,
    required this.kind,
    required this.title,
    required this.notified,
    this.score,
    this.imageUrl,
    this.labels = const [],
    this.zones = const [],
  });

  final String id;
  final DateTime ts;

  /// person | animal | vehicle | `sound:<id>` | tamper
  final String kind;

  /// Ready-made text, e.g. "偵測到：人（門口）· 92%".
  final String title;
  final double? score;

  /// false: logged during the one-minute cooldown of its kind, no alert was shown.
  final bool notified;
  final String? imageUrl;
  final List<String> labels;
  final List<String> zones;

  bool get isSound => kind.startsWith('sound:');

  factory Detection.fromJson(Map<String, dynamic> j) => Detection(
    id: j['id'] as String,
    ts: DateTime.fromMillisecondsSinceEpoch((j['ts'] as num).toInt()),
    kind: j['kind'] as String,
    title: j['title'] as String,
    score: (j['score'] as num?)?.toDouble(),
    notified: j['notified'] as bool? ?? false,
    imageUrl: j['imageUrl'] as String?,
    labels: (j['labels'] as List?)?.cast<String>() ?? const [],
    zones: (j['zones'] as List?)?.cast<String>() ?? const [],
  );
}

class KindSetting {
  const KindSetting({required this.enabled, required this.threshold});
  final bool enabled;
  final double threshold;

  KindSetting copyWith({bool? enabled, double? threshold}) =>
      KindSetting(enabled: enabled ?? this.enabled, threshold: threshold ?? this.threshold);

  factory KindSetting.fromJson(Map<String, dynamic> j) =>
      KindSetting(enabled: j['enabled'] as bool, threshold: (j['threshold'] as num).toDouble());
  Map<String, dynamic> toJson() => {'enabled': enabled, 'threshold': threshold};
}

class Zone {
  const Zone({required this.id, required this.name, required this.points, required this.kinds});

  final String id;
  final String name;

  /// Corners as fractions (0..1) of the picture width and height.
  final List<(double, double)> points;
  final List<String> kinds;

  Zone copyWith({String? name, List<(double, double)>? points, List<String>? kinds}) =>
      Zone(id: id, name: name ?? this.name, points: points ?? this.points, kinds: kinds ?? this.kinds);

  factory Zone.fromJson(Map<String, dynamic> j) => Zone(
    id: j['id'] as String,
    name: j['name'] as String,
    points: [
      for (final p in (j['points'] as List).cast<List<dynamic>>()) ((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ],
    kinds: (j['kinds'] as List).cast<String>(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'points': [
      for (final (x, y) in points) [x, y],
    ],
    'kinds': kinds,
  };
}

class DetectSettings {
  const DetectSettings({
    required this.enabled,
    required this.kinds,
    required this.soundEnabled,
    required this.soundThreshold,
    required this.sounds,
    required this.tamperEnabled,
    required this.zones,
  });

  final bool enabled;
  final Map<String, KindSetting> kinds;
  final bool soundEnabled;
  final double soundThreshold;
  final List<String> sounds;
  final bool tamperEnabled;
  final List<Zone> zones;

  DetectSettings copyWith({
    bool? enabled,
    Map<String, KindSetting>? kinds,
    bool? soundEnabled,
    double? soundThreshold,
    List<String>? sounds,
    bool? tamperEnabled,
    List<Zone>? zones,
  }) => DetectSettings(
    enabled: enabled ?? this.enabled,
    kinds: kinds ?? this.kinds,
    soundEnabled: soundEnabled ?? this.soundEnabled,
    soundThreshold: soundThreshold ?? this.soundThreshold,
    sounds: sounds ?? this.sounds,
    tamperEnabled: tamperEnabled ?? this.tamperEnabled,
    zones: zones ?? this.zones,
  );

  DetectSettings withKind(String kind, KindSetting k) => copyWith(kinds: {...kinds, kind: k});

  factory DetectSettings.fromJson(Map<String, dynamic> j) {
    final sound = j['sound'] as Map<String, dynamic>;
    return DetectSettings(
      enabled: j['enabled'] as bool,
      kinds: {
        for (final e in (j['kinds'] as Map<String, dynamic>).entries)
          e.key: KindSetting.fromJson(e.value as Map<String, dynamic>),
      },
      soundEnabled: sound['enabled'] as bool,
      soundThreshold: (sound['threshold'] as num).toDouble(),
      sounds: (sound['types'] as List).cast<String>(),
      tamperEnabled: (j['tamper'] as Map<String, dynamic>)['enabled'] as bool,
      zones: [for (final z in j['zones'] as List) Zone.fromJson(z as Map<String, dynamic>)],
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'kinds': {for (final e in kinds.entries) e.key: e.value.toJson()},
    'sound': {'enabled': soundEnabled, 'threshold': soundThreshold, 'types': sounds},
    'tamper': {'enabled': tamperEnabled},
    'zones': [for (final z in zones) z.toJson()],
  };
}

/// What the server's detector is doing right now.
class DetectStatus {
  const DetectStatus({
    required this.available,
    required this.enabled,
    required this.running,
    this.provider,
    this.fps,
    this.detectMs,
    this.missing = const [],
  });

  final bool available;
  final bool enabled;
  final bool running;
  final String? provider;
  final double? fps;
  final double? detectMs;
  final List<String> missing;

  factory DetectStatus.fromJson(Map<String, dynamic> j) {
    final stats = j['stats'] as Map<String, dynamic>?;
    return DetectStatus(
      available: j['available'] as bool? ?? false,
      enabled: j['enabled'] as bool? ?? false,
      running: j['running'] as bool? ?? false,
      provider: j['provider'] as String?,
      fps: (stats?['fps'] as num?)?.toDouble(),
      detectMs: (stats?['detectMs'] as num?)?.toDouble(),
      missing: (j['missing'] as List?)?.cast<String>() ?? const [],
    );
  }
}
