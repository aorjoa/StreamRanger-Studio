<div align="center">

# StreamRanger Studio

**Native macOS (Apple Silicon) Live Streaming, Multi-Track Recording & Production Studio**

Built with **Swift 6**, **SwiftUI**, **Metal**, **AVFoundation**, **ScreenCaptureKit**, **VideoToolbox**, **AVAudioEngine**, and **100% on-device Apple Silicon AI**.

![macOS 26+](https://img.shields.io/badge/macOS-26.0%2B-000000?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-E8644B?style=flat-square&logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Metal 60fps](https://img.shields.io/badge/Compositor-Metal%2060fps-4BB3D4?style=flat-square)
![Tests](https://img.shields.io/badge/Swift%20Tests-22%2F22%20Passing-22C55E?style=flat-square)

</div>

![StreamRanger Studio — Main Broadcast Stage & Cute Cam AR](docs/screenshots/studio-main-vibe.png)

---

## Table of Contents

- [Highlights](#highlights)
- [Screenshots](#screenshots)
- [Custom Icon Pack (79 Icons)](#custom-icon-pack-79-icons)
- [Architecture & Media Pipeline](#architecture--media-pipeline)
- [Getting Started](#getting-started)
- [Running Tests](#running-tests)
- [Roadmap](#roadmap)

---

## Highlights

| Category | Capabilities |
| :--- | :--- |
| **Multistreaming (Pure Swift 6)** | Single-pass hardware `VideoToolbox` H.264 + `AudioToolbox` AAC-LC encoding fanned out simultaneously over `Network.framework` RTMP/RTMPS to **YouTube Live** (auto-normalized `rtmps://a.rtmps.youtube.com/live2`), **LinkedIn Live**, **Kick**, and **Custom RTMP/RTMPS** with independent per-destination Start/Stop and live bitrate/FPS telemetry. |
| **Local 4K Multi-Track Recording** | Records hardware-accelerated **`Program_Master.mov`** (HEVC, H.264, or Apple ProRes 422) with **muxed synchronized stereo AAC audio**, plus separate per-participant ISO video files and uncompressed **48 kHz 24-bit WAV audio stems** (`Master`, `Host_Mic`, `Soundboard_SFX`) — complete with gapless **Pause / Resume** and one-click **Restart**. |
| **Native Screen Sharing** | Integrated Apple **`SCContentSharingPicker`** lets you share any display, window, or application immediately without fighting System Settings, plus an optional quick-pick target list and automatic aspect-ratio scaling. |
| **Cute Cam & Beauty (Vision AR)** | Real-time Apple Vision face-tracked AR stickers (Cat Ears, Bunny Ears, Sakura Crown, Heart Crown, Angel Halo, Star Glasses, Fairy Aura), cheek-tracked Rosy Blush, animated camera effects (Sakura, Twinkle, Hearts, Ribbon), and 11 live color/skin-glow filters (`Peach Glow`, `Sakura Dream`, `Milk Skin`, `Golden Hour`, etc.). |
| **Studio Audio, Comedy Soundboard & Speaker Controls** | **14 broadcast-normalized stereo DSP soundboard pads** (Applause, Ta-Da!, Rimshot, Sad Fail, Ding, Pop Chime, Airhorn, Drumroll, Whoosh, Suspense, plus Thai comedy pads: **ตึ่งโป๊ะ!**, **ปี๊บเซ็นเซอร์**, **ขำฮาลั่น 555**, **เอ๊ะ?! Scratch**), on-device **Custom Thai/English Voice Pad Creator** (Deep Uncle / Natural / Cartoon High / Arena Echo) + MP3/WAV import, live 5-band EQ/Reverb/Delay **Voice FX**, auto-ducking, quick **Mic + Speaker mute/volume controls**, and AirPods route-switch resilience. |
| **Floating Live Chat & Audience Engagement** | **Transparent Floating Live Chat Overlay** right on the live stage (YouTube/Twitch OBS style: colored `@handle` + vector member badges + drop-shadowed bilingual Thai/English text with Right/Left, Transparent/Soft Scrim/Glass Pills, and size controls), unified live chat feed (YouTube, Kick, LinkedIn + synthetic demo simulator), one-click pinned comment cards, animated poll bar charts, vector QR codes, lower-third banners, tickers, and pure CoreGraphics vector reaction bursts. |
| **Host Tools & On-Device AI** | Reusable studios & scene folders, instant **16:9 ↔ 9:16** orientation switching, up to **10 simultaneous on-stage participants** + backstage greenroom, floating always-on-top **Teleprompter HUD** with mirror mode, Studio Notes, and zero-cost on-device AI studio backdrops (`ImagePlayground.ImageCreator`) & AI Clips ranking (`FoundationModels`). |
| **Simple Local Storage** | Workspaces persist atomically as JSON, and stream keys are stored cleanly in local app storage (`~/Library/Application Support/StreamRanger/stream_keys.json`) with zero macOS Keychain prompt interruptions. |

---

## Screenshots

### 1. Live Broadcast Stage, Cute Cam AR (โหมดมุ้งมิ้ง) & Soundboard
60fps Metal compositing with Apple Vision face tracking, frameless camera effect controls, live Host Mic + Speaker buttons on the stage dock, and real-time CoreGraphics reaction bursts.

![Main Studio & Cute Cam](docs/screenshots/studio-main-vibe.png)

---

### 2. Floating Transparent Live Chat Overlay, Unified Chat & Vector QR Codes
Display scrolling bilingual Thai/English viewer messages directly over your live camera (`@handle` + crisp member badges + drop-shadowed text on a transparent, soft-scrim, or glass-pill backdrop), pin individual comments onto the stage, run live polls, and display custom QR codes.

![Floating Live Chat & Audience Engagement](docs/screenshots/studio-engagement.png)

---

### 3. Vertical 9:16 Shorts/Reels Mode & Multi-Destination RTMP/RTMPS
Switch seamlessly between **16:9 Landscape** and **9:16 Portrait** without restarting capture or audio, and manage multiple RTMP/RTMPS destinations with individual Start/Stop controls.

![Vertical 9:16 & Multistream](docs/screenshots/studio-vertical-multistream.png)

---

## Custom Icon Pack (79 Icons)

StreamRanger ships with a cohesive **79-icon borderless flat geometric vector icon pack** (`256×256` transparent PNGs in a warm coral, sky cyan, ice blue, warm yellow, pastel red, and slate palette) covering every toolbar control, layout template, audio/speaker state, Cute Cam AR sticker, effect, beauty filter, reaction burst, Thai comedy SFX pad, and custom voice pad creator.

<details>
<summary><strong>View all 3 custom icon pack sheets (79 icons)</strong></summary>

#### Core Studio Actions (11 Icons)
![Core Custom Icon Pack](docs/screenshots/custom-icon-pack.png)

#### Studio Controls, Layouts & Audio Pack (25 Icons)
![Extended Button & Layout Icon Pack](docs/screenshots/custom-icon-pack-extended.png)

#### Cute Cam AR, Effects, Filters & Comedy Soundboard Pack (43 Icons)
![Vibe, AR, Filters & Soundboard Icon Pack](docs/screenshots/custom-icon-pack-vibe.png)

</details>

---

## Architecture & Media Pipeline

```mermaid
flowchart LR
    subgraph Capture["Capture Sources"]
        Cam["CameraCaptureSource<br/>(AVFoundation)"]
        Scr["ScreenCaptureSource<br/>(ScreenCaptureKit + Picker)"]
        Clip["MediaClipSource<br/>(Intro / Outro / B-Roll)"]
        Audio["StudioAudioEngine<br/>(Mic + Voice FX + 10-Pad SFX)"]
    end

    subgraph Compose["60fps GPU Stage"]
        Metal["MetalCompositor<br/>(16:9 / 9:16 • Up to 10 Tiles)"]
        AR["CuteARRenderer & Filters<br/>(Vision Face Tracking + CIFilters)"]
        Overlay["OverlayRenderer<br/>(CoreText + Pure CG Vector)"]
    end

    subgraph Output["Hardware Encode & Recording"]
        Enc["HardwareEncoder<br/>(VideoToolbox H.264 + AAC)"]
        Multi["MultistreamEngine<br/>(Pure Swift 6 RTMP/RTMPS)"]
        Rec["MultiTrackRecorder<br/>(4K MOV w/ AAC + ISO + 24-bit WAV)"]
    end

    Cam --> Metal
    Scr --> Metal
    Clip --> Metal
    AR --> Metal
    Overlay --> Metal
    Metal --> Enc --> Multi
    Metal --> Rec
    Audio --> Enc
    Audio --> Rec
```

### Repository Structure

```text
StreamRanger/
├── project.yml                      # XcodeGen project specification
├── StreamRanger.xcodeproj           # Generated Xcode project
├── docs/screenshots/                # Retina app screenshots & custom icon pack sheets
├── Apps/StreamRangerMac/
│   ├── Sources/                     # SwiftUI studio views, ViewModel, Metal preview & Teleprompter HUD
│   └── Resources/Icons/             # 79 bundled 256×256 transparent flat-vector icons
├── Packages/
│   ├── StreamRangerCore/            # Domain models, 16:9 & 9:16 LayoutEngine, StudioRepository, AppStorageSecretStore
│   ├── StreamRangerMedia/           # Camera/Screen/Clip capture, MetalCompositor, CuteARRenderer, OverlayRenderer, StudioAudioEngine, MultiTrackRecorder
│   ├── StreamRangerStreaming/       # AMF0, FLVMuxer, HardwareEncoder, RTMPPublisher, MultistreamEngine, UnifiedChatService
│   └── StreamRangerAI/              # On-device ImagePlayground AI Backgrounds & FoundationModels AI Clips
└── Cloud/                           # Architecture blueprint for Cloudflare Workers / Realtime SFU / R2 / D1 (Phases 3–5)
```

---

## Getting Started

### Requirements
- **Apple Silicon Mac (`arm64`)** running **macOS 26.0+**
- **Xcode 26+** (Swift 6)
- Optional: `xcodegen` (`brew install xcodegen`) if modifying `project.yml`

### Build & Run in Xcode
```bash
git clone https://github.com/aorjoa/StreamRanger-Studio.git
cd StreamRanger-Studio
open StreamRanger.xcodeproj
```
Select the **StreamRanger** scheme and press **⌘R**.

### Build & Launch from Terminal
```bash
xcodebuild -project StreamRanger.xcodeproj \
  -scheme StreamRanger \
  -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/xcode build

open .build/xcode/Build/Products/Debug/StreamRanger.app
```

### Regenerate README Screenshots
`StreamRanger.app` includes a built-in headless Retina screenshot exporter:
```bash
./.build/xcode/Build/Products/Debug/StreamRanger.app/Contents/MacOS/StreamRanger \
  --export-screenshots docs/screenshots
```

---

## Running Tests

All 4 Swift packages ship with unit & integration tests (including live dual-destination `ffmpeg` H.264+AAC RTMP loopback, rapid overlapping Soundboard stress tests, background-thread CoreGraphics/CoreText overlay tests, and `AVURLAsset` video+audio track verification for `Program_Master.mov`):

```bash
for pkg in StreamRangerCore StreamRangerMedia StreamRangerStreaming StreamRangerAI; do
  echo "=== Testing $pkg ==="
  swift test --package-path "Packages/$pkg"
done
```

| Package | Coverage | Status |
| :--- | :--- | :---: |
| `StreamRangerCore` | 1–10 participant 16:9/9:16 `LayoutEngine`, atomic `StudioRepository`, `AppStorageSecretStore` | 5 / 5 ✅ |
| `StreamRangerMedia` | `MetalCompositor`, `CuteARRenderer`, `SoundboardSynthesizer` (14 built-in SFX + Thai comedy voice pad WAV), `StudioAudioEngine` stress test, `OverlayRenderer` thread safety & floating Thai/English live chat overlay, `MultiTrackRecorder` (muxed MOV video+AAC audio, ISO video, WAV stems, Pause/Resume) | 8 / 8 ✅ |
| `StreamRangerStreaming` | `AMF0`, `FLVMuxer`, `HardwareEncoder`, `RTMPPublisher` fail-fast & URL normalization, live dual-destination `MultistreamEngine`, `UnifiedChatService` | 7 / 7 ✅ |
| `StreamRangerAI` | On-device `AIBackgroundGenerator` & `AIClipEngine` | 2 / 2 ✅ |

---

## Roadmap

- [x] **Phase 1 — Native macOS Broadcast Studio MVP**: 60fps Metal compositor, Cute Cam Vision AR, 14-pad Stereo & Thai Comedy Soundboard + Custom Voice Pad Creator, Speaker/Mic mixer, transparent Floating Live Chat Overlay, native `SCContentSharingPicker`, pure Swift 6 RTMP/RTMPS Multistreaming, 4K Multi-Track Recording with muxed AAC + WAV stems, Teleprompter HUD, and 79-icon flat vector UI.
- [ ] **Phase 2 — Live Platform Chat & OAuth Connectors**: Real-time YouTube Live Chat API, Kick Pusher WebSocket, and LinkedIn Live comment ingestion + one-click OAuth onboarding.
- [ ] **Phase 3 — Browser Guest Greenroom (Cloudflare Realtime SFU + Workers)**: Invite up to 9 remote guests via a browser link with WebRTC WHIP/WHEP ingest into the native Metal stage.
- [ ] **Phase 4 — Cloud Recording Backup & Team Review (Cloudflare R2)**: Progressive chunk upload of isolated tracks & shareable review links.
- [ ] **Phase 5 — Multi-Seat Producer Teams & Enterprise SSO (Cloudflare D1 / Access)**: Role-based producer handoff, shared studio folders, and SAML/OIDC SSO.
