"""
NVR detector: object (D-FINE), sound (YAMNet) and camera-blocked detection.

Started and supervised by the Node control service (server/src/detect/detector.ts).
Protocol, one JSON object per line:
  stdin  <- {"type": "settings", ...}            (sent right after start and on every change)
  stdout -> {"type": "ready" | "event" | "stats" | "log", ...}

Video and audio come from MediaMTX over RTSP (two FFmpeg readers). Object detection only
runs while there is motion; sounds are classified every second.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import queue
import subprocess
import sys
import threading
import time
from collections import deque
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

import cv2
import numpy as np
import onnxruntime as ort

# ---------------------------------------------------------------- constants

W, H = 960, 540          # decoded frame size (16:9 like both camera presets)
FPS = 5                  # frames per second read from the stream
DETECT_INTERVAL = 0.3    # seconds between object detections while there is motion
MOTION_HOLD = 2.0        # keep detecting this long after the last motion
REPORT_GAP = 15.0        # the same kind is reported again at most this often
CONFIRM_FRAMES = 2       # consecutive detections needed before a target counts
TAMPER_SECONDS = 3.0     # blocked condition must last this long
AUDIO_RATE = 16000

# COCO class id -> kind (person and animals are kept apart on purpose)
PERSON = {0}
VEHICLE = {1, 2, 3, 5, 7}                       # bicycle, car, motorcycle, bus, truck
ANIMAL = {14, 15, 16, 17, 18, 19, 20, 21, 22, 23}  # bird, cat, dog, horse, sheep, cow, elephant, bear, zebra, giraffe
KIND_OF = {**{c: 'person' for c in PERSON}, **{c: 'vehicle' for c in VEHICLE}, **{c: 'animal' for c in ANIMAL}}

COCO_ZH = {
    0: '人', 1: '腳踏車', 2: '汽車', 3: '機車', 5: '公車', 7: '卡車',
    14: '鳥', 15: '貓', 16: '狗', 17: '馬', 18: '羊', 19: '牛', 20: '大象', 21: '熊', 22: '斑馬', 23: '長頸鹿',
}

# sound id -> (Chinese label, YAMNet display names)
SOUNDS = {
    'glass': ('玻璃破裂', ['Shatter', 'Glass']),
    'dog_bark': ('狗叫', ['Bark', 'Bow-wow', 'Yip', 'Dog']),
    'baby_cry': ('嬰兒哭', ['Baby cry, infant cry']),
    'scream': ('尖叫', ['Screaming']),
    'smoke_alarm': ('煙霧警報器', ['Smoke detector, smoke alarm', 'Fire alarm']),
    'knock': ('敲門聲', ['Knock']),
}

COLORS = {'person': (60, 76, 231), 'animal': (39, 174, 96), 'vehicle': (219, 152, 52)}  # BGR


def emit(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + '\n')
    sys.stdout.flush()


def log(msg: str, level: str = 'info') -> None:
    emit({'type': 'log', 'level': level, 'msg': msg})


# ---------------------------------------------------------------- settings

@dataclass
class Settings:
    kinds: dict = field(default_factory=lambda: {
        'person': {'enabled': True, 'threshold': 0.6},
        'animal': {'enabled': True, 'threshold': 0.5},
        'vehicle': {'enabled': True, 'threshold': 0.6},
    })
    sound_enabled: bool = True
    sound_threshold: float = 0.45
    sounds: list = field(default_factory=lambda: list(SOUNDS))
    tamper_enabled: bool = True
    zones: list = field(default_factory=list)  # [{id, name, points: [[x, y], ...] 0..1, kinds: [...]}]

    @staticmethod
    def parse(d: dict) -> 'Settings':
        s = Settings()
        for k, v in (d.get('kinds') or {}).items():
            if k in s.kinds:
                s.kinds[k] = {'enabled': bool(v.get('enabled', True)), 'threshold': float(v.get('threshold', s.kinds[k]['threshold']))}
        snd = d.get('sound') or {}
        s.sound_enabled = bool(snd.get('enabled', True))
        s.sound_threshold = float(snd.get('threshold', s.sound_threshold))
        s.sounds = [x for x in snd.get('types', list(SOUNDS)) if x in SOUNDS]
        s.tamper_enabled = bool((d.get('tamper') or {}).get('enabled', True))
        s.zones = [z for z in d.get('zones') or [] if len(z.get('points') or []) >= 3]
        return s


class Shared:
    """Settings shared between threads; replaced as a whole on update."""

    def __init__(self) -> None:
        self.settings = Settings()
        self.stop = threading.Event()


# ---------------------------------------------------------------- stream readers

class Reader(threading.Thread):
    """Runs an FFmpeg reader and hands fixed-size chunks to `on_chunk`; reconnects on failure."""

    def __init__(self, name: str, args: list[str], chunk: int, on_chunk, shared: Shared) -> None:
        super().__init__(name=name, daemon=True)
        self.args, self.chunk, self.on_chunk, self.shared = args, chunk, on_chunk, shared
        self.proc: subprocess.Popen | None = None

    def run(self) -> None:
        backoff = 1.0
        while not self.shared.stop.is_set():
            started = time.monotonic()
            try:
                self.proc = subprocess.Popen(
                    self.args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                    creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0),
                )
                while not self.shared.stop.is_set():
                    buf = self.proc.stdout.read(self.chunk)
                    if len(buf) < self.chunk:
                        break
                    self.on_chunk(buf)
            except Exception as e:  # noqa: BLE001
                log(f'{self.name} reader error: {e}', 'warn')
            finally:
                self.kill()
            if self.shared.stop.is_set():
                return
            if time.monotonic() - started > 15:
                backoff = 1.0
            log(f'{self.name} stream ended, retrying in {backoff:.0f}s', 'debug')
            self.shared.stop.wait(backoff)
            backoff = min(backoff * 2, 30)

    def kill(self) -> None:
        p = self.proc
        if p and p.poll() is None:
            try:
                p.kill()
            except OSError:
                pass


# ---------------------------------------------------------------- detectors

class ObjectDetector:
    def __init__(self, models: Path, provider: str) -> None:
        so = ort.SessionOptions()
        so.log_severity_level = 3
        so.intra_op_num_threads = 4
        providers = ['DmlExecutionProvider', 'CPUExecutionProvider'] if provider == 'dml' else ['CPUExecutionProvider']
        self.sess = ort.InferenceSession(str(models / 'dfine_s.onnx'), so, providers=providers)

    def __call__(self, bgr: np.ndarray) -> list[tuple[int, float, tuple[float, float, float, float]]]:
        """Returns (coco class, score, (x1, y1, x2, y2) normalized) for all candidate boxes."""
        x = cv2.resize(cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB), (640, 640)).astype(np.float32)
        x = x.transpose(2, 0, 1)[None] / 255.0
        logits, boxes = self.sess.run(None, {'pixel_values': x})
        p = 1 / (1 + np.exp(-logits[0]))
        cls, score = p.argmax(1), p.max(1)
        out = []
        for i in np.nonzero(score > 0.3)[0]:
            c = int(cls[i])
            if c not in KIND_OF:
                continue
            cx, cy, w, h = (float(v) for v in boxes[0][i])
            out.append((c, float(score[i]), (cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2)))
        return nms(out)


def nms(dets: list, iou_max: float = 0.6) -> list:
    dets = sorted(dets, key=lambda d: -d[1])
    keep: list = []
    for d in dets:
        if all(KIND_OF[d[0]] != KIND_OF[k[0]] or iou(d[2], k[2]) < iou_max for k in keep):
            keep.append(d)
    return keep


def iou(a, b) -> float:
    ix = max(0.0, min(a[2], b[2]) - max(a[0], b[0]))
    iy = max(0.0, min(a[3], b[3]) - max(a[1], b[1]))
    inter = ix * iy
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / union if union > 0 else 0.0


def in_polygon(x: float, y: float, pts: list) -> bool:
    inside = False
    j = len(pts) - 1
    for i in range(len(pts)):
        xi, yi = pts[i]
        xj, yj = pts[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi + 1e-12) + xi:
            inside = not inside
        j = i
    return inside


class SoundDetector:
    def __init__(self, models: Path) -> None:
        so = ort.SessionOptions()
        so.log_severity_level = 3
        so.intra_op_num_threads = 1
        # Tiny model: the CPU is faster than a GPU round trip.
        self.sess = ort.InferenceSession(str(models / 'yamnet.onnx'), so, providers=['CPUExecutionProvider'])
        with open(models / 'yamnet_class_map.csv', encoding='utf-8') as f:
            names = [r['display_name'].strip() for r in csv.DictReader(f)]
        idx = {n: i for i, n in enumerate(names)}
        self.groups = {k: [idx[n] for n in v[1] if n in idx] for k, v in SOUNDS.items()}

    def __call__(self, wave: np.ndarray) -> dict[str, float]:
        scores = self.sess.run(None, {'waveform': wave})[0]  # (frames, 521)
        top = scores.max(0)
        return {k: float(top[ix].max()) for k, ix in self.groups.items() if ix}


# ---------------------------------------------------------------- main loop

class Engine:
    def __init__(self, args, shared: Shared) -> None:
        self.args, self.shared = args, shared
        self.out_dir = Path(args.out)
        self.objects = ObjectDetector(Path(args.models), args.provider)
        self.sound = SoundDetector(Path(args.models))
        self.frames: queue.Queue = queue.Queue(maxsize=2)
        self.audio = deque(maxlen=AUDIO_RATE * 2)  # last 2 s
        self.audio_lock = threading.Lock()
        self.audio_new = 0
        self.latest: np.ndarray | None = None
        self.last_report: dict[str, float] = {}
        self.streak: dict[str, int] = {}
        # motion
        self.bg: np.ndarray | None = None
        self.last_motion = 0.0
        self.last_detect = 0.0
        # tamper
        self.blocked_since: float | None = None
        self.blocked_reported = False
        self.sharp_hist: deque = deque(maxlen=FPS * 60)
        # stats
        self.n_frames = self.n_detect = 0
        self.detect_ms: deque = deque(maxlen=50)

    # -- readers
    def on_frame(self, buf: bytes) -> None:
        f = np.frombuffer(buf, np.uint8).reshape(H, W, 3)
        try:
            self.frames.put_nowait(f)
        except queue.Full:
            try:
                self.frames.get_nowait()
            except queue.Empty:
                pass
            self.frames.put_nowait(f)

    def on_audio(self, buf: bytes) -> None:
        s = np.frombuffer(buf, np.int16).astype(np.float32) / 32768.0
        with self.audio_lock:
            self.audio.extend(s)
            self.audio_new += len(s)

    def start_readers(self) -> None:
        src = self.args.rtsp
        common = [self.args.ffmpeg, '-hide_banner', '-loglevel', 'error']
        if src.startswith('rtsp://'):
            common += ['-rtsp_transport', 'tcp', '-timeout', '5000000', '-fflags', 'nobuffer']
        else:
            common += ['-re']  # test input file: play at real speed
        common += ['-i', src]
        video = common + ['-an', '-vf', f'fps={FPS},scale={W}:{H}', '-pix_fmt', 'bgr24', '-f', 'rawvideo', 'pipe:1']
        audio = common + ['-vn', '-ac', '1', '-ar', str(AUDIO_RATE), '-f', 's16le', 'pipe:1']
        self.readers = [
            Reader('video', video, W * H * 3, self.on_frame, self.shared),
            Reader('audio', audio, AUDIO_RATE // 5 * 2, self.on_audio, self.shared),  # 200 ms chunks
        ]
        for r in self.readers:
            r.start()

    # -- helpers
    def can_report(self, kind: str, now: float) -> bool:
        return now - self.last_report.get(kind, 0.0) >= REPORT_GAP

    def save_image(self, frame: np.ndarray, kind: str, boxes: list | None = None) -> str:
        img = frame.copy()
        for (c, score, (x1, y1, x2, y2)) in boxes or []:
            color = COLORS[KIND_OF[c]]
            p1, p2 = (int(x1 * W), int(y1 * H)), (int(x2 * W), int(y2 * H))
            cv2.rectangle(img, p1, p2, color, 3)
            label = f'{int(score * 100)}%'
            (tw, th), _ = cv2.getTextSize(label, cv2.FONT_HERSHEY_SIMPLEX, 0.7, 2)
            ty = max(p1[1], th + 8)
            cv2.rectangle(img, (p1[0], ty - th - 8), (p1[0] + tw + 8, ty), color, -1)
            cv2.putText(img, label, (p1[0] + 4, ty - 5), cv2.FONT_HERSHEY_SIMPLEX, 0.7, (255, 255, 255), 2, cv2.LINE_AA)
        for z in self.shared.settings.zones:
            pts = np.array([[int(x * W), int(y * H)] for x, y in z['points']], np.int32)
            cv2.polylines(img, [pts], True, (0, 215, 255), 2, cv2.LINE_AA)
        now = datetime.now()
        rel = Path(now.strftime('%Y-%m-%d')) / f'{now.strftime("%H-%M-%S-%f")[:-3]}_{kind.replace(":", "-")}.jpg'
        full = self.out_dir / rel
        full.parent.mkdir(parents=True, exist_ok=True)
        cv2.imwrite(str(full), img, [cv2.IMWRITE_JPEG_QUALITY, 85])
        return rel.as_posix()

    # -- per frame
    def motion(self, frame: np.ndarray, now: float) -> None:
        g = cv2.GaussianBlur(cv2.cvtColor(cv2.resize(frame, (160, 90)), cv2.COLOR_BGR2GRAY), (5, 5), 0).astype(np.float32)
        if self.bg is None:
            self.bg = g
            return
        diff = cv2.absdiff(g, self.bg)
        cv2.accumulateWeighted(g, self.bg, 0.1)
        changed = float((diff > 18).mean())
        # 0.3% of the picture changed: motion. Nearly everything changed: lights switched (no motion).
        if 0.003 < changed < 0.7:
            self.last_motion = now

    def tamper(self, frame: np.ndarray, now: float) -> None:
        s = self.shared.settings
        g = cv2.cvtColor(cv2.resize(frame, (320, 180)), cv2.COLOR_BGR2GRAY)
        mean, std = float(g.mean()), float(g.std())
        sharp = float(cv2.Laplacian(g, cv2.CV_32F).var())
        base = float(np.median(self.sharp_hist)) if len(self.sharp_hist) > FPS * 10 else None
        reason = None
        if mean < 12:
            reason = 'dark'
        elif std < 6:
            reason = 'uniform'
        elif base is not None and base > 30 and sharp < base * 0.12:
            reason = 'blur'
        if reason is None:
            self.sharp_hist.append(sharp)
            self.blocked_since = None
            self.blocked_reported = False
            return
        if self.blocked_since is None:
            self.blocked_since = now
        if (s.tamper_enabled and not self.blocked_reported and now - self.blocked_since >= TAMPER_SECONDS
                and self.can_report('tamper', now)):
            self.blocked_reported = True
            self.last_report['tamper'] = now
            emit({'type': 'event', 'kind': 'tamper', 'reason': reason, 'image': self.save_image(frame, 'tamper')})

    def detect(self, frame: np.ndarray, now: float) -> None:
        s = self.shared.settings
        active = {k for k, v in s.kinds.items() if v['enabled']}
        if not active:
            return
        t0 = time.perf_counter()
        dets = self.objects(frame)
        self.detect_ms.append((time.perf_counter() - t0) * 1000)
        self.n_detect += 1

        hits: dict[str, list] = {}
        zones_of: dict[str, set] = {}
        for d in dets:
            c, score, (x1, y1, x2, y2) = d
            kind = KIND_OF[c]
            if kind not in active or score < s.kinds[kind]['threshold']:
                continue
            fx, fy = (x1 + x2) / 2, min(y2, 1.0)  # bottom-centre ("where it stands")
            if s.zones:
                names = {z.get('name') or '區域' for z in s.zones
                         if kind in (z.get('kinds') or ['person', 'animal', 'vehicle']) and in_polygon(fx, fy, z['points'])}
                if not names:
                    continue
                zones_of.setdefault(kind, set()).update(names)
            hits.setdefault(kind, []).append(d)

        for kind in ('person', 'animal', 'vehicle'):
            if kind not in hits:
                self.streak[kind] = 0
                continue
            self.streak[kind] = self.streak.get(kind, 0) + 1
            if self.streak[kind] < CONFIRM_FRAMES or not self.can_report(kind, now):
                continue
            self.last_report[kind] = now
            best = max(hits[kind], key=lambda d: d[1])
            labels = sorted({COCO_ZH[d[0]] for d in hits[kind]})
            emit({
                'type': 'event', 'kind': kind, 'score': round(best[1], 3), 'count': len(hits[kind]),
                'labels': labels, 'zones': sorted(zones_of.get(kind, set())),
                'image': self.save_image(frame, kind, hits[kind]),
            })

    def sounds(self, now: float) -> None:
        s = self.shared.settings
        with self.audio_lock:
            if self.audio_new < AUDIO_RATE or len(self.audio) < AUDIO_RATE:
                return
            self.audio_new = 0
            wave = np.array(self.audio, np.float32)
        if not s.sound_enabled or not s.sounds:
            return
        scores = self.sound(wave)
        for key in s.sounds:
            sc = scores.get(key, 0.0)
            kind = f'sound:{key}'
            if sc >= s.sound_threshold and self.can_report(kind, now):
                self.last_report[kind] = now
                frame = self.latest if self.latest is not None else np.zeros((H, W, 3), np.uint8)
                emit({'type': 'event', 'kind': kind, 'score': round(sc, 3), 'labels': [SOUNDS[key][0]],
                      'image': self.save_image(frame, kind)})

    def run(self) -> None:
        self.start_readers()
        emit({'type': 'ready', 'provider': self.objects.sess.get_providers()[0]})
        last_stats = time.monotonic()
        while not self.shared.stop.is_set():
            now = time.monotonic()
            try:
                frame = self.frames.get(timeout=0.25)
            except queue.Empty:
                frame = None
            if frame is not None:
                self.latest = frame
                self.n_frames += 1
                self.motion(frame, now)
                self.tamper(frame, now)
                if now - self.last_motion < MOTION_HOLD and now - self.last_detect >= DETECT_INTERVAL:
                    self.last_detect = now
                    self.detect(frame, now)
                elif now - self.last_motion >= MOTION_HOLD:
                    self.streak.clear()
            self.sounds(now)
            if now - last_stats >= 10:
                emit({'type': 'stats', 'fps': round(self.n_frames / (now - last_stats), 1),
                      'detections': self.n_detect,
                      'detectMs': round(float(np.median(self.detect_ms)), 1) if self.detect_ms else None})
                self.n_frames = self.n_detect = 0
                last_stats = now
        for r in self.readers:
            r.kill()


def read_stdin(shared: Shared) -> None:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            log('bad settings line', 'warn')
            continue
        if msg.get('type') == 'settings':
            shared.settings = Settings.parse(msg)
        elif msg.get('type') == 'stop':
            break
    shared.stop.set()  # stdin closed: the server is gone


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument('--rtsp', required=True)
    ap.add_argument('--models', required=True)
    ap.add_argument('--out', required=True, help='directory for event images')
    ap.add_argument('--ffmpeg', default='ffmpeg')
    ap.add_argument('--provider', choices=['cpu', 'dml'], default='cpu')
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding='utf-8')
    shared = Shared()
    threading.Thread(target=read_stdin, args=(shared,), daemon=True).start()
    try:
        Engine(args, shared).run()
    except Exception as e:  # noqa: BLE001
        log(f'fatal: {e}', 'error')
        raise


if __name__ == '__main__':
    main()
