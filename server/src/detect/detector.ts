import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import type { Config } from '../config.js';
import type { Db } from '../db.js';
import { detectionDto } from '../dto.js';
import type { EventBus } from '../events.js';
import type { Logger } from '../log.js';
import { removeFile, toAbs } from '../media/files.js';
import type { Capture } from '../stream/capture.js';
import type { ProcessRegistry } from '../util/registry.js';
import { Supervisor } from '../util/supervisor.js';

/** Object kinds the detector reports (people and animals are separate on purpose). */
export const OBJECT_KINDS = ['person', 'animal', 'vehicle'] as const;
export type ObjectKind = (typeof OBJECT_KINDS)[number];

/** Sound events (YAMNet classes are mapped in detector/detector.py). */
export const SOUND_TYPES = {
  glass: '玻璃破裂',
  dog_bark: '狗叫',
  baby_cry: '嬰兒哭',
  scream: '尖叫',
  smoke_alarm: '煙霧警報器',
  knock: '敲門聲',
} as const;
export type SoundType = keyof typeof SOUND_TYPES;

export interface Zone {
  id: string;
  name: string;
  /** Polygon corners, 0..1 of the picture width/height. */
  points: [number, number][];
  kinds: ObjectKind[];
}

export interface DetectSettings {
  /** Master switch. */
  enabled: boolean;
  kinds: Record<ObjectKind, { enabled: boolean; threshold: number }>;
  sound: { enabled: boolean; threshold: number; types: SoundType[] };
  tamper: { enabled: boolean };
  zones: Zone[];
}

export const DEFAULT_SETTINGS: DetectSettings = {
  enabled: true,
  kinds: {
    person: { enabled: true, threshold: 0.6 },
    animal: { enabled: true, threshold: 0.5 },
    vehicle: { enabled: true, threshold: 0.6 },
  },
  sound: { enabled: true, threshold: 0.45, types: Object.keys(SOUND_TYPES) as SoundType[] },
  tamper: { enabled: true },
  zones: [],
};

/** Each kind of event notifies the app at most once per minute. */
const COOLDOWN_MS = 60_000;
const CLEANUP_EVERY_MS = 6 * 3600_000;
const SETTINGS_KEY = 'detect';

const KIND_ZH: Record<ObjectKind, string> = { person: '人', animal: '動物', vehicle: '車輛' };
const TAMPER_ZH: Record<string, string> = {
  dark: '畫面變暗（被遮住或關燈）',
  uniform: '畫面變成一片同色',
  blur: '畫面變模糊',
};

/** One JSON line from detector.py. */
interface DetectorMessage {
  type: 'ready' | 'event' | 'stats' | 'log';
  kind?: string;
  score?: number;
  count?: number;
  labels?: string[];
  zones?: string[];
  reason?: string;
  image?: string;
  provider?: string;
  level?: string;
  msg?: string;
  fps?: number;
  detections?: number;
  detectMs?: number | null;
}

/**
 * Runs detector/detector.py (object, sound and camera-blocked detection) while at least
 * one app is connected to the event WebSocket, and stops it `idleSeconds` after the
 * last one leaves. While it runs it holds the camera on.
 *
 * Results become `detection` events: every result is stored, but each kind notifies the
 * app at most once per minute (`notified: false` for the rest).
 */
export class Detector {
  private readonly sup: Supervisor;
  private settings: DetectSettings;
  private clients = 0;
  private release: (() => void) | null = null;
  private idleTimer: NodeJS.Timeout | null = null;
  private cleanupTimer: NodeJS.Timeout | null = null;
  private readonly lastNotified = new Map<string, number>();
  private provider: string | null = null;
  private stats: { fps: number; detections: number; detectMs: number | null; at: number } | null = null;
  private readonly outDir: string;

  constructor(
    private readonly cfg: Config,
    private readonly db: Db,
    private readonly capture: Capture,
    private readonly bus: EventBus,
    private readonly log: Logger,
    registry: ProcessRegistry,
  ) {
    this.settings = this.loadSettings();
    this.outDir = path.join(cfg.storageDir, 'detections');
    const d = cfg.detector;
    this.sup = new Supervisor({
      name: 'detector',
      command: d.python,
      args: () => [
        d.script,
        '--rtsp', cfg.rtspUrl,
        '--models', d.modelsDir,
        '--out', this.outDir,
        '--ffmpeg', cfg.ffmpegPath,
        '--provider', d.provider,
      ],
      log,
      registry,
      env: { PYTHONIOENCODING: 'utf-8', PYTHONUNBUFFERED: '1' },
      onStdoutLine: (l) => this.onLine(l),
      gracefulStop: (c) => {
        try {
          c.stdin?.end(JSON.stringify({ type: 'stop' }) + '\n');
        } catch {
          /* already gone; Supervisor force-kills after the timeout */
        }
      },
    });
    this.sup.on('spawn', () => this.sendSettings());
  }

  /** Files the detector needs; empty when everything is installed. */
  get missing(): string[] {
    const d = this.cfg.detector;
    return [
      d.python,
      d.script,
      path.join(d.modelsDir, 'dfine_s.onnx'),
      path.join(d.modelsDir, 'yamnet.onnx'),
      path.join(d.modelsDir, 'yamnet_class_map.csv'),
    ].filter((f) => !fs.existsSync(f));
  }

  get info() {
    return {
      available: this.missing.length === 0,
      missing: this.missing.map((f) => path.relative(path.dirname(this.cfg.storageDir), f).split(path.sep).join('/')),
      enabled: this.settings.enabled,
      running: this.sup.running,
      clients: this.clients,
      provider: this.provider,
      stats: this.stats,
      crashes: this.sup.crashes,
      lastError: this.sup.crashes ? (this.sup.lastOutput.at(-1) ?? null) : null,
    };
  }

  start(): void {
    void this.cleanup();
    this.cleanupTimer = setInterval(() => void this.cleanup(), CLEANUP_EVERY_MS);
    const missing = this.missing;
    if (missing.length) this.log.warn({ missing }, 'detector not installed, detection is off (see detector/README.md)');
  }

  async stop(): Promise<void> {
    if (this.cleanupTimer) clearInterval(this.cleanupTimer);
    if (this.idleTimer) clearTimeout(this.idleTimer);
    await this.stopProcess();
  }

  /** An app connected to the event WebSocket; call the returned function when it disconnects. */
  clientConnected(): () => void {
    this.clients++;
    if (this.idleTimer) {
      clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }
    this.sync();
    let done = false;
    return () => {
      if (done) return;
      done = true;
      this.clients--;
      if (this.clients === 0) {
        this.idleTimer = setTimeout(() => {
          this.idleTimer = null;
          if (this.clients === 0) void this.stopProcess();
        }, this.cfg.detector.idleSeconds * 1000);
      }
    };
  }

  getSettings(): DetectSettings {
    return this.settings;
  }

  setSettings(s: DetectSettings): DetectSettings {
    this.settings = normalize(s);
    this.db.setSetting(SETTINGS_KEY, JSON.stringify(this.settings));
    this.sendSettings();
    this.sync();
    return this.settings;
  }

  /** Delete one stored detection and its image. */
  async remove(id: string): Promise<boolean> {
    const row = this.db.getDetection(id);
    if (!row) return false;
    if (row.image_path) await removeFile(toAbs(this.cfg, row.image_path));
    this.db.deleteDetection(id);
    return true;
  }

  /** Delete stored detections older than [ts] (all when omitted). */
  async clear(ts = Infinity): Promise<number> {
    const paths = this.db.deleteDetectionsBefore(ts);
    for (const p of paths) await removeFile(toAbs(this.cfg, p));
    return paths.length;
  }

  // ---------------------------------------------------------------- internals

  /** Start or stop the process to match settings and connected apps. */
  private sync(): void {
    const want = this.settings.enabled && this.clients > 0 && this.missing.length === 0;
    if (want && !this.sup.running && !this.release) {
      this.log.info('app connected, starting detection');
      this.release = this.capture.hold();
      this.sup.start();
      this.bus.emit({ type: 'detector.state', running: true });
    } else if (!want && this.release) {
      void this.stopProcess();
    }
  }

  private async stopProcess(): Promise<void> {
    if (!this.release) return;
    this.log.info('no app connected (or detection off), stopping detection');
    const release = this.release;
    this.release = null;
    await this.sup.stop();
    release();
    this.stats = null;
    this.bus.emit({ type: 'detector.state', running: false });
  }

  private sendSettings(): void {
    const s = this.settings;
    this.sup.write(JSON.stringify({ type: 'settings', ...s }) + '\n');
  }

  private loadSettings(): DetectSettings {
    const raw = this.db.getSetting(SETTINGS_KEY);
    if (!raw) return DEFAULT_SETTINGS;
    try {
      return normalize(JSON.parse(raw) as DetectSettings);
    } catch {
      return DEFAULT_SETTINGS;
    }
  }

  private onLine(line: string): void {
    let m: DetectorMessage;
    try {
      m = JSON.parse(line) as DetectorMessage;
    } catch {
      this.log.debug({ proc: 'detector' }, line); // Python warnings etc.
      return;
    }
    switch (m.type) {
      case 'ready':
        this.provider = m.provider ?? null;
        this.log.info({ provider: m.provider }, 'detector ready');
        break;
      case 'stats':
        this.stats = { fps: m.fps ?? 0, detections: m.detections ?? 0, detectMs: m.detectMs ?? null, at: Date.now() };
        break;
      case 'log': {
        const level = m.level === 'error' ? 'error' : m.level === 'warn' ? 'warn' : m.level === 'debug' ? 'debug' : 'info';
        this.log[level]({ proc: 'detector' }, m.msg ?? '');
        break;
      }
      case 'event':
        this.onEvent(m);
        break;
    }
  }

  private onEvent(m: DetectorMessage): void {
    if (!m.kind) return;
    const now = Date.now();
    const last = this.lastNotified.get(m.kind) ?? 0;
    const notified = now - last >= COOLDOWN_MS;
    if (notified) this.lastNotified.set(m.kind, now);

    const image = m.image ? `detections/${m.image}` : null;
    const row = this.db.insertDetection({
      id: randomUUID(),
      ts: now,
      kind: m.kind,
      title: titleFor(m),
      score: typeof m.score === 'number' ? m.score : null,
      image_path: image && !image.includes('..') ? image : null,
      notified: notified ? 1 : 0,
      data: JSON.stringify({ labels: m.labels ?? [], zones: m.zones ?? [], count: m.count, reason: m.reason }),
    });
    this.log.info({ kind: m.kind, notified }, 'detection');
    this.bus.emit({ type: 'detection', detection: detectionDto(row) });
  }

  private async cleanup(): Promise<void> {
    try {
      const n = await this.clear(Date.now() - this.cfg.detector.keepDays * 86_400_000);
      if (n) this.log.info({ deleted: n }, 'old detections removed');
      await fsp.mkdir(this.outDir, { recursive: true });
    } catch (err) {
      this.log.warn({ err }, 'detection cleanup failed');
    }
  }
}

const pct = (s?: number) => (typeof s === 'number' ? ` · ${Math.round(s * 100)}%` : '');

/** Notification text shown in the app. */
function titleFor(m: DetectorMessage): string {
  const kind = m.kind ?? '';
  if (kind === 'tamper') return `鏡頭可能被遮住：${TAMPER_ZH[m.reason ?? ''] ?? '畫面異常'}`;
  if (kind.startsWith('sound:')) {
    const key = kind.slice(6) as SoundType;
    return `聽到：${SOUND_TYPES[key] ?? m.labels?.[0] ?? '聲音'}${pct(m.score)}`;
  }
  const what = m.labels?.length ? m.labels.join('、') : (KIND_ZH[kind as ObjectKind] ?? kind);
  const count = m.count && m.count > 1 ? ` ×${m.count}` : '';
  const zones = m.zones?.length ? `（${m.zones.join('、')}）` : '';
  return `偵測到：${what}${count}${zones}${pct(m.score)}`;
}

const clamp = (v: unknown, lo: number, hi: number, dflt: number) =>
  typeof v === 'number' && Number.isFinite(v) ? Math.min(hi, Math.max(lo, v)) : dflt;

/** Fill in missing fields and drop invalid ones (settings come from the app or an older version). */
export function normalize(s: Partial<DetectSettings>): DetectSettings {
  const d = DEFAULT_SETTINGS;
  const kinds = {} as DetectSettings['kinds'];
  for (const k of OBJECT_KINDS) {
    const v = s.kinds?.[k];
    kinds[k] = {
      enabled: typeof v?.enabled === 'boolean' ? v.enabled : d.kinds[k].enabled,
      threshold: clamp(v?.threshold, 0.3, 0.95, d.kinds[k].threshold),
    };
  }
  const types = Array.isArray(s.sound?.types)
    ? s.sound.types.filter((t): t is SoundType => Object.hasOwn(SOUND_TYPES, t))
    : d.sound.types;
  const zones = (Array.isArray(s.zones) ? s.zones : [])
    .filter((z) => Array.isArray(z?.points) && z.points.length >= 3)
    .slice(0, 10)
    .map((z, i) => ({
      id: typeof z.id === 'string' && /^[\w-]{1,40}$/.test(z.id) ? z.id : randomUUID(),
      name: typeof z.name === 'string' && z.name.trim() ? z.name.trim().slice(0, 20) : `區域 ${i + 1}`,
      points: z.points.slice(0, 20).map(([x, y]) => [clamp(x, 0, 1, 0), clamp(y, 0, 1, 0)] as [number, number]),
      kinds: Array.isArray(z.kinds) ? z.kinds.filter((k): k is ObjectKind => OBJECT_KINDS.includes(k)) : [...OBJECT_KINDS],
    }));
  return {
    enabled: typeof s.enabled === 'boolean' ? s.enabled : d.enabled,
    kinds,
    sound: {
      enabled: typeof s.sound?.enabled === 'boolean' ? s.sound.enabled : d.sound.enabled,
      threshold: clamp(s.sound?.threshold, 0.1, 0.9, d.sound.threshold),
      types,
    },
    tamper: { enabled: typeof s.tamper?.enabled === 'boolean' ? s.tamper.enabled : d.tamper.enabled },
    zones,
  };
}
