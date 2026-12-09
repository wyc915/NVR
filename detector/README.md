# 辨識程式（detector）

由 Node 控制服務（`server/src/detect/detector.ts`）啟動與監控的 Python 程式，**只在有 App 連線時執行**。
所有 App 斷線 `detector.idleSeconds`（預設 20）秒後停止，鏡頭也跟著回到待機。

| 辨識 | 模型 / 做法 | 執行位置 |
|---|---|---|
| 人、動物、車輛 | [D-FINE-S](https://github.com/Peterande/D-FINE)（COCO，Apache 2.0），ONNX 版來自 [onnx-community/dfine_s_coco-ONNX](https://huggingface.co/onnx-community/dfine_s_coco-ONNX) | CPU，約 150–170 ms／張，只在畫面有動時執行（每秒最多約 3 張） |
| 聲音事件 | [YAMNet](https://github.com/tensorflow/models/tree/master/research/audioset/yamnet)（AudioSet 521 類，Apache 2.0），ONNX 版來自 [zeropointnine/yamnet-onnx](https://huggingface.co/zeropointnine/yamnet-onnx) | CPU，每秒一次，每次幾毫秒 |
| 鏡頭被遮住 | 畫面亮度、對比、清晰度（OpenCV） | CPU，幾乎不耗資源 |
| 移動偵測 | 前後畫面差異（只用來決定要不要跑物件辨識） | CPU |

> **為什麼物件辨識用 CPU？** D-FINE 在 DirectML（`provider: "dml"`）上會算出錯誤的結果（RTX 2060 SUPER 實測，
> 與 CPU 結果完全不同），所以預設用 CPU。YAMNet 很小，CPU 反而比顯示卡快。

## 安裝

需要 Python 3.10 以上。在專案根目錄：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\setup-detector.ps1
```

腳本會建立 `detector/.venv`、安裝 `requirements.txt`，並把模型下載到 `detector/models/`
（`dfine_s.onnx` 約 41.5 MB、`yamnet.onnx` 約 16 MB、`yamnet_class_map.csv`、`dfine_config.json`）。
這兩個資料夾不進版控。重新啟動伺服器後，App 的「設定 → 辨識設定」會顯示「辨識中」。

## 與伺服器的溝通

每行一個 JSON：

- stdin ← `{"type":"settings", ...}`（啟動後與每次修改設定時送出，格式同 `GET /api/detect/settings`）、`{"type":"stop"}`
- stdout → `{"type":"ready"}`、`{"type":"event","kind":"person","score":0.87,"labels":["人"],"zones":["門口"],"image":"2026-12-09/…jpg"}`、`{"type":"stats",...}`、`{"type":"log",...}`

`kind`：`person`、`animal`、`vehicle`、`sound:<glass|dog_bark|baby_cry|scream|smoke_alarm|knock>`、`tamper`。
同一種 `kind` 最多每 15 秒回報一次；伺服器再把每種事件限制成 **1 分鐘通知 App 一次**，其餘只記錄。

## 規則

- 物件要**連續 2 次**辨識到、而且信心度超過門檻（預設人 60%、動物 50%、車輛 60%）才算數
- 有設定區域時，看物件框的**底部中央**（腳下位置）是否在區域內，而且該區域有勾選這個種類；沒有區域就看整個畫面
- 鏡頭被遮住：畫面變很暗、變成一片同色，或清晰度掉到平常的 12% 以下，持續 3 秒
- 事件圖片存在 `storage/detections/<日期>/`，保留 `detector.keepDays`（預設 14）天

## 單獨測試

可以拿影片檔代替串流（會以實際速度播放）：

```powershell
'{"type":"settings"}' | detector\.venv\Scripts\python detector\detector.py --rtsp test.mp4 --models detector\models --out out
```
