<p align="center">
  <img src="app/web/icons/Icon-512.png" width="112" alt="NVR 圖示">
</p>

<h1 align="center">NVR — 個人監控系統</h1>

<p align="center">
用一台 Windows 電腦和一支 USB 鏡頭，做成可以在外面用手機看的監控系統。<br>
即時畫面（含聲音）、手動錄影、截圖、回放，以及人、動物、車輛和聲音的辨識提醒；只有自己的裝置連得進來。
</p>

<p align="center">
  <img src="docs/screen-live-v2.jpg" width="280" alt="即時畫面">
  &nbsp;&nbsp;
  <img src="docs/screen-detect-v2.jpg" width="280" alt="辨識設定">
</p>
<p align="center"><sub>左：即時畫面（截圖已將鏡頭畫面模糊處理）　右：辨識設定</sub></p>

## 功能

- **即時畫面**：WebRTC 低延遲，含聲音，可靜音、全螢幕、雙指放大，斷線自動重連
- **隨選啟動**：有人看、錄影或截圖時才開鏡頭，沒人用 20 秒後關閉（顯卡閒置、鏡頭燈熄滅）
- **畫質切換**：`1080p · 30fps`（4 Mbps）或 `720p · 15fps`（1.2 Mbps），使用 NVIDIA NVENC 硬體編碼
- **手動錄影**：MP4（H.264 + AAC），可設定 5 分鐘～1 小時自動停止，每 30 分鐘自動分檔，斷電也救得回來
- **截圖**：一鍵擷取當下畫面（約 1 秒）
- **辨識與通知**：App 開著時，辨識畫面中的人、動物、車輛（可畫偵測區域），以及玻璃破裂、狗叫、嬰兒哭、尖叫、煙霧警報器、敲門聲，鏡頭被遮住也會提醒；同一種事件 1 分鐘只通知一次，通知附上框出目標的圖片
- **回放**：錄影列表與播放器（加星號、依日期跳轉、多選刪除）、截圖格狀瀏覽，可存到 iPhone 照片
- **Face ID 登入**：每台裝置各自的 Passkey，可單獨撤銷；新裝置用 6 位數配對碼加入；登入紀錄與新裝置提醒
- **系統狀態**：鏡頭與串流伺服器狀態、異常次數、硬碟用量，可遠端重新啟動鏡頭
- **外出觀看**：透過 Tailscale 私人網路，不需要開路由器的 Port，也不暴露在網際網路上
- **跨平台**：同一份 Flutter 程式碼，iPhone 用 Safari 網頁版（可加入主畫面），Android 可編成 APK（使用相同的 App 圖示）

## 介面介紹

App 下方的浮動選單有四個分頁：**即時、錄影、截圖、事件**；上方標題顯示目前分頁，右上角是設定。連不到電腦時，標題下方會出現提示和最後連線時間。

### 即時

| 區塊 | 說明 |
|---|---|
| 畫面左上角標籤 | 連線狀態（綠點＝播放中）與目前畫質 |
| 畫面右下角按鈕 | 🔇 靜音（紅色＝已靜音，切換分頁後仍會記住）、⛶ 全螢幕（橫向） |
| 雙指縮放 | 最多 5 倍，雙擊還原 |
| 開始錄影 / 停止錄影 | 先選錄多久（5／10／30 分鐘、1 小時或不限）。錄影中畫面上會出現 `REC 00:00 · 剩 09:12`，標題列也會亮紅點 |
| 截圖 | 完成後跳出提示，可以直接點「查看」 |
| 畫質 | 切換 1080p / 720p，畫面會中斷約 2 秒後自動重連 |
| 狀態列 | 鏡頭狀態（開啟中／啟動中／待機／離線）、硬碟剩餘空間、編碼器 |

> 鏡頭平常是待機狀態，打開即時畫面後約 2–5 秒才會出現畫面。
> iPhone Safari 會擋住自動播放的聲音，進入即時畫面後**點一下畫面**才會出聲。

### 錄影

依時間由新到舊列出所有錄影，顯示縮圖、日期、長度、畫質和檔案大小；往下捲動會自動載入更多。
上方可以只看「有星號」的錄影，或「選日期」跳到某一天。每一筆右邊可以加星號或刪除；
長按（或右上角的勾選圖示）可以多選後一起刪除。點一下進入播放器（可拖拉進度），右上角可以存到照片。

### 截圖

格狀顯示所有截圖，點開可以雙指縮放，右上角可以存到照片或刪除（會先確認）。

### 事件

App 開著的時候，電腦會辨識畫面和聲音，有狀況時畫面下方會跳出提醒（例如「偵測到：人（門口）· 92%」、
「聽到：玻璃破裂 · 71%」），點「查看」可以看框出目標的圖片。**同一種事件 1 分鐘內只通知一次**
（「人」和「狗叫」各自計算），期間的事件仍會記錄在「事件」分頁，標示「未通知」。左滑可以刪除單筆。
辨識紀錄和圖片保留 14 天。

> 辨識只在 **App 開著並連上電腦**時進行；所有 App 都關掉（或 iPhone 切到背景）約 20 秒後就會停止，鏡頭也回到待機。

「事件」分頁上方的調整圖示（或 設定 → 辨識設定）可以：

- 分別開關人、動物、車輛，調整信心度門檻（預設人 60%、動物 50%、車輛 60%）
- **偵測區域**：在目前的畫面上點出多邊形，每個區域可以選要偵測的種類；人、動物或車輛的「腳下位置」在區域內才會通知。沒有區域時偵測整個畫面
- 選擇要辨識的聲音、聲音門檻（預設 45%）
- 開關「鏡頭被遮住」（畫面持續 3 秒變暗、一片同色或變模糊）

### 登入

網頁版會自動連到開啟它的電腦，不用填位址。

- **已設定 Face ID 的裝置**：按「使用 Face ID 登入」。登入有效 24 小時，到期再刷一次。
- **第一次使用的裝置**：在已登入的裝置按「設定 → 產生配對碼」，新裝置輸入 6 位數；
  或貼上電腦 `server/config.json` 裡的 token。設定好 Face ID 之後，手機上不會保存 token。

### 設定（右上角齒輪）

- 目前的登入方式；用 token 登入的裝置可以「改用 Face ID 登入」
- 已設定 Face ID 的裝置（最近使用時間、IP），可以單獨撤銷
- 辨識設定、產生配對碼、系統狀態（可重新啟動鏡頭）、登入紀錄、登出

即時事件連線（WebSocket）中斷時，標題下方會出現「連不到監控電腦」提示。其他裝置登入或加入時，App 會跳出提醒。

## 系統架構

```mermaid
flowchart LR
  subgraph PC["Windows 電腦（手動啟動 scripts\start-server.ps1）"]
    CAM[USB 鏡頭<br/>MJPEG + 麥克風] --> CAP[FFmpeg capture<br/>NVENC H.264 + Opus]
    CAP -- RTSP 127.0.0.1 --> MTX[MediaMTX<br/>串流伺服器]
    MTX -- RTSP --> REC[FFmpeg recorder<br/>→ MP4]
    MTX -- RTSP --> SNAP[FFmpeg snapshot<br/>→ JPG]
    MTX -- RTSP --> DET[Python 辨識程式<br/>D-FINE + YAMNet]
    NODE[Node.js 控制服務<br/>Fastify + SQLite] -. 管理/監控 .-> CAP & MTX & REC & SNAP & DET
    MTX -. 驗證請求 .-> NODE
  end
  subgraph TS["Tailscale 私人網路（WireGuard 加密）"]
    SERVE[tailscale serve<br/>HTTPS 憑證]
  end
  PHONE[iPhone Safari / App] -- "HTTPS：網頁、API、WebSocket、WHEP" --> SERVE --> NODE
  NODE -- WHEP 轉送 --> MTX
  MTX == "WebRTC 影音（UDP 8189）" ==> PHONE
```

### 元件

| 元件 | 技術 | 職責 |
|---|---|---|
| 擷取 | FFmpeg（DirectShow → NVENC H.264 / Opus，或 RTSP 網路攝影機） | 讀 USB 鏡頭與麥克風，編碼後推到 MediaMTX。用電腦時鐘標時間戳，修正鏡頭實際幀率不穩造成的延遲累積和音畫不同步。網路攝影機則直接轉送它的 H.264，只把聲音轉成 Opus |
| 串流 | [MediaMTX](https://github.com/bluenviron/mediamtx) | 一路輸入、多路輸出：WebRTC 給手機，RTSP 給錄影與截圖。驗證交給 Node 服務 |
| 控制服務 | Node.js 20 + TypeScript、Fastify 5、better-sqlite3、pino | 啟動並監控所有子程序（掛掉自動重啟）、REST API、WebSocket 即時事件、錄影/截圖索引、提供網頁版、轉送 WHEP |
| 辨識 | Python、ONNX Runtime、OpenCV；D-FINE-S（物件）、YAMNet（聲音） | 有 App 連線時才執行：移動偵測 → 物件辨識、區域判斷；聲音事件；鏡頭遮擋。結果交給 Node 做 1 分鐘冷卻並推播（詳見 [detector/README.md](detector/README.md)） |
| 錄影 | FFmpeg | 先寫 fragmented MP4（斷電可救），停止後轉成 faststart MP4（AAC 音訊，手機可直接播放）並產生縮圖 |
| App | Flutter 3（Dart）、Riverpod、flutter_webrtc、dio、video_player | 一份程式碼：網頁版（iPhone）、Android；之後有 Mac 也能編 iOS 原生 App |
| 遠端連線 | Tailscale + `tailscale serve` | 私人網路與 HTTPS 憑證，不需要開 Port 或固定 IP |
| 部署 | PowerShell 腳本手動啟動（可選 NSSM Windows 服務）、Windows 防火牆 | 子程序掛掉自動重啟；要開機自動啟動可另外裝成服務 |

### 資料流程

- **即時畫面**：App 透過 HTTPS 送出 WebRTC offer 到 `/api/live/whep`。Node 驗證 token 後轉給 MediaMTX，影音資料則經 Tailscale 由 MediaMTX 直接送到手機。
- **錄影**：按下錄影後，Node 啟動 FFmpeg 從 MediaMTX 讀 RTSP 寫檔。停止時整理成 MP4、產生縮圖、寫入 SQLite，並用 WebSocket 通知 App。
- **截圖**：Node 用 FFmpeg 從 RTSP 抓一張畫面，產生原圖和縮圖。
- **辨識**：App 的 WebSocket 連上後，Node 啟動辨識程式並讓鏡頭保持開啟。辨識程式從 MediaMTX 讀畫面（960×540、每秒 5 張）和聲音（16 kHz），有結果時存一張標註圖片並回報；Node 依種類做 1 分鐘冷卻、寫入 SQLite，再用 WebSocket 推給 App。
- **狀態同步**：App 開一條 WebSocket，接收鏡頭上下線、錄影開始/停止/完成、截圖完成、辨識結果等事件。

## 資安設計

| 層級 | 做法 |
|---|---|
| 網路 | 只有登入同一個 Tailscale 帳號的裝置連得到（WireGuard 加密）；伺服器另有 IP 白名單，防火牆規則也只對 Tailscale 網段開放 |
| 傳輸 | `tailscale serve` 提供有效的 HTTPS 憑證；API、WebRTC 信令、RTSP、MediaMTX API 都只綁定 `127.0.0.1`，對外只開影音埠 8189（只限 Tailscale） |
| 驗證 | iPhone 用 Face ID（Passkey）登入，取得 24 小時的登入憑證（伺服器只存雜湊），手機不保存主 token；每台裝置可單獨撤銷。電腦本機和 Android 用主 token。全部使用 timing-safe 比對 |
| 新裝置 | 需要主 token 或已登入裝置產生的一次性 6 位數配對碼（5 分鐘有效），新裝置加入、登入、主 token 從新位址使用都會記錄並提醒 |
| 隱私 | 沒人看、沒在錄影、沒有 App 開著時，鏡頭和麥克風是關閉的；辨識完全在電腦本機執行，不會上傳畫面或聲音 |
| 媒體網址 | 圖片、影片、WebSocket 用 HMAC-SHA256 簽章網址（綁定路徑、只限 GET、有效期限），**token 永遠不出現在網址裡** |
| 即時串流 | MediaMTX 把每次讀取/推流都交給 Node 驗證：本機程序可推流，遠端只能讀取 `cam`，而且必須帶 token |
| 暴力破解 | 同一 IP 10 分鐘內失敗 10 次，封鎖 15 分鐘 |
| 代理 | 只信任來自本機（`tailscale serve`）的 `X-Forwarded-For`，外部無法偽造來源 IP |
| 其他 | 不開 CORS（同源）、5xx 不洩漏內部訊息、安全回應標頭、Android 關閉備份、App 用 secure storage 存 token |

## 目錄結構

```
├─ server/          Node.js 控制服務（詳見 server/README.md）
│  ├─ src/          api.ts、stream/（擷取、MediaMTX）、media/（錄影、截圖）、detect/（辨識程式管理）、security.ts …
│  └─ config.example.json
├─ app/             Flutter App（詳見 app/README.md）
├─ detector/        Python 辨識程式（模型與 .venv 另外安裝，詳見 detector/README.md）
├─ mediamtx/        mediamtx.yml（執行檔請另外下載）
├─ scripts/
│  ├─ start-server.ps1      手動啟動伺服器（Ctrl+C 停止）
│  ├─ start-server.cmd      同上，可直接雙擊執行
│  ├─ install-service.ps1   （可選）安裝成 Windows 服務（NSSM）
│  ├─ setup-firewall.ps1    防火牆規則（只允許 Tailscale）
│  ├─ setup-detector.ps1    安裝辨識程式（Python 套件與模型）
│  └─ set-config.mjs        修改 config.json（不會顯示 token）
├─ docs/            README 用的截圖
└─ storage/         錄影、截圖、資料庫、log（執行時產生，不進版控）
```

## 安裝與部署

需求：Windows 10/11、NVIDIA 顯示卡（驅動需支援所用 FFmpeg 的 NVENC 版本；沒有的話把 `camera.encoder` 改成 `x264`）、USB 鏡頭或支援 RTSP 的網路攝影機；要用辨識功能另需 Python 3.10 以上（辨識在 CPU 上執行，不需要顯示卡）。

1. **安裝工具**：Node.js 20、[FFmpeg](https://www.gyan.dev/ffmpeg/builds/)（加入 PATH）、Flutter SDK（只有要編 App 時才需要）、Python 3.10+（只有要用辨識時才需要）
2. **下載 MediaMTX**：把 [Windows 版](https://github.com/bluenviron/mediamtx/releases) 的 `mediamtx.exe` 放到 `mediamtx/`
3. **伺服器**
   ```bash
   cd server
   npm install
   npm start          # 第一次啟動會產生 config.json 和隨機 token
   ```
   用 `ffmpeg -list_devices true -f dshow -i dummy` 查出鏡頭和麥克風名稱，填進 `config.json` 的 `camera.video` / `camera.audio`

   **改用網路攝影機（RTSP，例如 TP-Link Tapo）**：鏡頭透過 Wi-Fi 傳畫面給電腦，不必用 USB 線接在電腦上，但電腦還是要開著。
   1. 在 Tapo App 的「進階設定 → 攝影機帳戶」建立一組帳號密碼，並在路由器上幫鏡頭保留固定 IP
   2. 先用 VLC「開啟網路串流」確認 `rtsp://帳號:密碼@鏡頭IP:554/stream1` 看得到畫面
   3. 在 `config.json` 的 `camera` 裡設定（密碼只放在 `config.json`，這個檔不會進 git；日誌裡的網址密碼會顯示成 `***`）：
      ```json
      "source": "rtsp",
      "rtsp": {
        "mainUrl": "rtsp://帳號:密碼@192.168.1.50:554/stream1",
        "subUrl": "rtsp://帳號:密碼@192.168.1.50:554/stream2",
        "video": "copy",
        "audio": true
      }
      ```
      - App 的 `1080p` 用主串流（`mainUrl`），`720p` 用副串流（`subUrl`）；只填一個時兩者共用
      - `video: "copy"` 直接轉送鏡頭的 H.264，幾乎不佔 CPU 和顯示卡，但解析度和位元率由鏡頭決定。鏡頭輸出 H.265 時要改成 `"encode"`（iPhone 的 WebRTC 需要 H.264），會用 `camera.encoder` 重新編碼成 App 選的畫質
      - 聲音會轉成 Opus；鏡頭沒有麥克風或不想收音時設 `audio: false`
   4. 重新啟動伺服器。改回 USB 鏡頭只要把 `source` 設回 `"usb"`
4. **網頁版**（會加上版本號，已開啟的 App 回到前景時會自動更新）
   ```bash
   scripts\build-web.ps1
   ```
5. **啟動伺服器**：開一個 PowerShell 視窗執行，要停止就按 Ctrl+C（錄影中會先存檔），關掉視窗也會停止
   ```bash
   scripts\start-server.ps1
   ```
   或直接雙擊 `scripts\start-server.cmd`。如果 PowerShell 顯示「已停用指令碼執行」，改用 `powershell -ExecutionPolicy Bypass -File scripts\start-server.ps1`（只對這次執行有效，不改系統設定）
   想要開機自動啟動的話，可以改裝成 Windows 服務（系統管理員 PowerShell 執行 `scripts\install-service.ps1`，移除加 `-Uninstall`）
6. **Tailscale**：電腦和手機都安裝並登入同一個帳號，在電腦上啟用 HTTPS：
   ```bash
   tailscale serve --bg http://127.0.0.1:8080
   ```
7. **防火牆**（系統管理員 PowerShell）
   ```bash
   scripts\setup-firewall.ps1
   ```
8. **辨識程式**（可選）：建立 `detector\.venv`、安裝 Python 套件並下載模型（約 145 MB），完成後重新啟動伺服器。沒有安裝時其他功能照常運作
   ```bash
   powershell -ExecutionPolicy Bypass -File scripts\setup-detector.ps1
   ```
9. **手機**：Safari 開 `https://<電腦名稱>.<tailnet>.ts.net`，貼上 `server/config.json` 裡的 token 並設定 Face ID，再「加入主畫面」
10. **Android App**（可選）：編好的 APK 在 `app\build\app\outputs\flutter-apk\`，一般手機安裝 `app-arm64-v8a-release.apk`
    ```bash
    cd app
    flutter build apk --release --split-per-abi
    ```
    如果出現「Plugin directory does not exist」，先執行 `flutter pub get` 和 `android\gradlew.bat --stop` 再編一次

## 已知限制與規劃

- iPhone 目前使用網頁版。要做 iOS 原生 App 需要 Mac + Xcode，程式碼已經支援
- 錄影只有手動模式；辨識只在 App 開著時進行，App 關掉就不會辨識，也收不到通知（沒有背景推播）
- 鏡頭對著會變化的東西（例如螢幕）時，移動偵測會一直觸發，物件辨識會持續佔用約 1–2 個 CPU 核心
- Android APK 目前用 debug 金鑰簽署，正式散布前要換成自己的 release keystore
- 設計給單一使用者，沒有多帳號與權限管理
