# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

iPhone 12 app that streams front-facing RGB video + TrueDepth depth + camera intrinsics to a PC over TCP using Protobuf. The PC side is a Python receiver that displays and optionally saves the stream.

```
iPhone 12 (iOS/Swift)  ──TCP/Protobuf──>  PC (Python/OpenCV)
```

## Build & run

### PC receiver

```bash
cd pc
pip install -r requirements.txt
python receiver.py                    # default port 9999
python receiver.py --port 12345       # custom port
python receiver.py --record ./data    # save frames as PNG + .npy
```

Regenerate protobuf after editing `proto/frame.proto`:
```bash
protoc --python_out=pc/ proto/frame.proto
```

### iOS app

**Requirements**: macOS with full Xcode (App Store), iPhone 12+ with TrueDepth, Apple ID (free or paid).

**Quick build & install:**
```bash
cd ios
./build_and_install.sh
```

**Manual steps:**
1. Open `ios/RGBDepthStreamer.xcodeproj` in Xcode
2. Select your Apple ID team in Signing & Capabilities (Xcode → project → target → Signing)
3. Connect iPhone via USB, select it as the run destination
4. Build and run (Cmd+R)

The `.xcodeproj` is pre-configured. If it becomes corrupted, regenerate:
```bash
python3 ios/generate_xcodeproj.py
```

The app requires two `Info.plist` privacy keys (already configured):
- `NSCameraUsageDescription` — camera access
- `NSLocalNetworkUsageDescription` — TCP socket to PC

**Signing note**: Free Apple ID signs for 7 days. Paid developer account required for longer. App must be re-signed every 7 days with free account.

## Architecture

### Wire protocol

Length-prefixed protobuf frames over TCP:

```
[4 bytes: big-endian uint32 length][protobuf Frame payload]
```

Each `Frame` (defined in `proto/frame.proto`) contains:
- JPEG-compressed RGB (quality 0.6, BGRA source)
- zlib-compressed float16 depth map (meters)
- Camera intrinsics `[fx, fy, cx, cy]`

### iOS: `CameraManager.swift`

Wraps `AVCaptureSession` with the front `.builtInTrueDepthCamera`. Uses `AVCaptureDataOutputSynchronizer` to pair RGB (`AVCaptureVideoDataOutput`) and depth (`AVCaptureDepthDataOutput`) frames. Publishes synchronized `(rgbJPEG, depthCompressed, dims, intrinsics)` tuples via an `onFrame` callback.

### iOS: `FrameSerializer.swift`

Manual protobuf wire-format encoder. Encodes the Frame message directly without depending on SwiftProtobuf, using only `Foundation` (varint + length-delimited + packed float encoding).

### iOS: `StreamManager.swift`

TCP client using Network.framework (`NWConnection`). Prepend 4-byte big-endian length header to each protobuf message before sending. Publishes connection state (`disconnected`, `connecting`, `connected`) for UI binding.

### PC: `receiver.py`

TCP server (single-client). Reads length-prefixed protobuf messages, decodes JPEG → numpy (OpenCV), decompresses depth (zlib → float16 → float32), displays RGB + depth colormap side-by-side. `--record` flag saves frames as `.png` + `.npy`.

## Adding new protobuf fields

1. Edit `proto/frame.proto`
2. Regenerate Python: `protoc --python_out=pc/ proto/frame.proto`
3. Update `FrameSerializer.swift` with the corresponding field encoding
4. Update `receiver.py` to handle the new field
