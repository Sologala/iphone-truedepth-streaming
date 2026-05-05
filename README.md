# iPhone TrueDepth Streaming

Real-time RGB-D streaming from iPhone 12 (TrueDepth front camera) to a PC over TCP.

![screenshot](.assets/image.png)

## Overview

This project captures **front-facing RGB video** + **depth map** + **camera intrinsics** from the iPhone 12 TrueDepth camera and streams them to a PC for real-time visualization and recording.

```
iPhone 12 (TrueDepth) ── TCP/Protobuf ──> PC (Python/OpenCV)
```

### Features

- **RGB + Depth streaming** at VGA (640x480) resolution
- **Fixed-depth colormap** — red (0m) to blue (10m), with depth value grid overlay
- **Camera intrinsics** ($f_x, f_y, c_x, c_y$) displayed on the RGB frame
- **Protobuf + length-prefixed TCP** for reliable, structured data transfer
- **PC recording** — save frames as PNG + `.npy` depth maps with `--record`

## Architecture

```
┌─────────────────────────┐         ┌──────────────────────────┐
│        iPhone 12         │         │           PC              │
│                           │   TCP    │                          │
│  AVCaptureSession         │ ◄──────► │  receiver.py             │
│  ├─ VideoDataOutput (RGB) │  Protobuf│  ├─ TCP server           │
│  ├─ DepthDataOutput       │          │  ├─ Protobuf decode      │
│  └─ Synchronizer          │          │  ├─ JPEG decode          │
│                           │          │  ├─ Depth colormap       │
│  FrameSerializer          │          │  ├─ OpenCV display       │
│  └─ Manual protobuf encode│          │  └─ --record save mode   │
│                           │          │                          │
│  StreamManager            │          │                          │
│  └─ NWConnection TCP      │          │                          │
└─────────────────────────┘         └──────────────────────────┘
```

### Wire Protocol

```
[4 bytes: big-endian uint32 length][protobuf Frame payload]
```

Each `Frame` message contains:

| Field | Description |
|-------|-------------|
| `rgb_jpeg` | JPEG-compressed RGB image (BGRA source, quality 0.6) |
| `depth_compressed` | Raw float16 depth map (meters) |
| `intrinsics` | Camera intrinsics `[fx, fy, cx, cy]` |
| `timestamp_us` | Host timestamp in microseconds |
| `frame_index` | Sequential frame number |

## Project Structure

```
├── proto/
│   └── frame.proto              # Protobuf schema
├── ios/
│   ├── RGBDepthStreamer.xcodeproj/
│   │   └── project.pbxproj       # Pre-configured Xcode project
│   ├── RGBDepthStreamer/
│   │   ├── RGBDepthStreamerApp.swift   # @main entry
│   │   ├── ContentView.swift           # UI + camera preview
│   │   ├── CameraManager.swift         # AVFoundation + TrueDepth
│   │   ├── FrameSerializer.swift       # Manual protobuf encoder
│   │   └── StreamManager.swift         # TCP client (Network.framework)
│   ├── Info.plist               # App permissions
│   └── build_and_install.sh     # Build + install script
├── pc/
│   ├── receiver.py              # TCP server + OpenCV display
│   └── requirements.txt         # Python dependencies
└── README.md
```

## Quick Start

### 1. PC Receiver

```bash
cd pc
pip install -r requirements.txt
python receiver.py                     # default port 9999
python receiver.py --port 12345        # custom port
python receiver.py --record ./data     # save frames as PNG + .npy
```

### 2. Build & Install iOS App

**Requirements**: macOS with Xcode 16+, iPhone 12+ with TrueDepth, Apple ID (free or paid).

```bash
cd ios
./build_and_install.sh
```

Or manually:
1. Open `ios/RGBDepthStreamer.xcodeproj` in Xcode
2. Select your team in Signing & Capabilities
3. Connect iPhone via USB, unlock, trust the computer
4. Enable Developer Mode: **Settings → Privacy & Security → Developer Mode** (iOS 16+)
5. **Cmd+R** to build and run

### 3. Connect

1. Make sure iPhone and PC are on the same LAN
2. Enter PC's IP address in the iPhone app (e.g., `192.168.x.x`)
3. Tap **Connect**
4. The PC window shows RGB + depth colormap in real time

## Display Guide

| Element | Location | Description |
|---------|----------|-------------|
| RGB frame | Left | JPEG-decoded camera image |
| Depth colormap | Right | Red (0m) → Green (5m) → Blue (10m) |
| Depth grid | Right (overlay) | Sparse grid with depth values in meters |
| Intrinsics | Top-left corner | $f_x, f_y, c_x, c_y$ in pixels |
| FPS counter | Top of window | Frames per second |

![depth-legend](.assets/depth-legend.png)

## Regenerate Protobuf

After editing `proto/frame.proto`:

```bash
protoc --python_out=pc/ proto/frame.proto
```

Then update `FrameSerializer.swift` manually to match new fields (protobuf wire format is hand-encoded to avoid external dependencies).

## License

MIT
