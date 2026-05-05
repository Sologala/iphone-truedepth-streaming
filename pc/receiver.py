#!/usr/bin/env python3
"""TCP receiver for iPhone 12 RGB-D stream.

Receives protobuf-encoded frames over TCP (length-prefixed protocol)
and displays RGB + depth side-by-side using OpenCV.

Usage:
  python receiver.py                    # default port 9999
  python receiver.py --port 12345       # custom port
  python receiver.py --record ./data    # save frames to disk
"""

import argparse
import os
import struct
import socket
import zlib
import time
import sys
import numpy as np
import cv2

# Add proto path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from proto.frame_pb2 import Frame


def recv_exactly(sock: socket.socket, n: int) -> bytes:
    """Receive exactly n bytes from a socket."""
    buf = bytearray(n)
    view = memoryview(buf)
    while view:
        nbytes = sock.recv_into(view, len(view))
        if nbytes == 0:
            raise ConnectionError("Connection closed by peer")
        view = view[nbytes:]
    return bytes(buf)


def save_frame(output_dir: str, index: int, rgb: np.ndarray, depth: np.ndarray):
    """Save RGB image and depth map to disk."""
    rgb_path = os.path.join(output_dir, f"frame_{index:06d}_rgb.png")
    depth_path = os.path.join(output_dir, f"frame_{index:06d}_depth.npy")
    cv2.imwrite(rgb_path, rgb)
    np.save(depth_path, depth)


def main():
    parser = argparse.ArgumentParser(description="iPhone 12 RGB-D stream receiver")
    parser.add_argument("--port", type=int, default=9999, help="TCP listen port (default: 9999)")
    parser.add_argument("--record", type=str, default=None, help="Output directory to save frames")
    args = parser.parse_args()

    if args.record:
        os.makedirs(args.record, exist_ok=True)

    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("0.0.0.0", args.port))
    server.listen(1)
    print(f"Listening on port {args.port}...")

    sock, addr = server.accept()
    print(f"Connected: {addr[0]}:{addr[1]}")

    frame_idx = 0
    fps_times = []

    try:
        while True:
            # Read length prefix (4 bytes big-endian)
            header = recv_exactly(sock, 4)
            msg_len = struct.unpack(">I", header)[0]

            if msg_len == 0 or msg_len > 100_000_000:
                print(f"Invalid message length: {msg_len}, closing")
                break

            # Read protobuf payload
            payload = recv_exactly(sock, msg_len)

            # Parse protobuf
            frame = Frame()
            frame.ParseFromString(payload)

            # Decode JPEG RGB
            rgb = cv2.imdecode(
                np.frombuffer(frame.rgb_jpeg, dtype=np.uint8),
                cv2.IMREAD_COLOR,
            )
            if rgb is None:
                print(f"Frame {frame.frame_index}: failed to decode JPEG")
                continue

            # Depth data (raw float16 for now)
            depth_bytes = frame.depth_compressed
            if len(depth_bytes) == 0:
                print(f"Frame {frame.frame_index}: empty depth, skipping")
                continue
            depth_raw = depth_bytes  # uncompressed for now
            depth = np.frombuffer(depth_raw, dtype=np.float16).reshape(
                (frame.depth_height, frame.depth_width)
            ).astype(np.float32)

            # Depth colormap: fixed 0-10m, red=near, blue=far
            depth_norm = depth / 1.0
            depth_norm = 1.0 - np.clip(depth_norm, 0, 1)  # invert so 0m=bright, 10m=dark
            depth_color = cv2.applyColorMap(
                (depth_norm * 255).astype(np.uint8), cv2.COLORMAP_JET
            )

            # Sparse depth grid overlay
            dh, dw = depth.shape
            grid_step = 40  # pixels between grid points
            for gy in range(grid_step // 2, dh, grid_step):
                for gx in range(grid_step // 2, dw, grid_step):
                    val = depth[gy, gx]
                    if val > 0:
                        txt = f"{val:.1f}"
                        cv2.putText(depth_color, txt, (gx + 4, gy - 4),
                                    cv2.FONT_HERSHEY_SIMPLEX, 0.35, (255, 255, 255), 1)
                        cv2.circle(depth_color, (gx, gy), 2, (255, 255, 255), -1)

            # FPS calculation
            fps_times.append(time.time())
            if len(fps_times) > 30:
                fps_times = fps_times[-30:]
            if len(fps_times) >= 2:
                fps = (len(fps_times) - 1) / (fps_times[-1] - fps_times[0] + 1e-8)
            else:
                fps = 0.0

            # Intrinsics on left image (RGB)
            if len(frame.intrinsics) >= 4:
                fx, fy, cx, cy = frame.intrinsics[:4]
                cv2.putText(rgb, f"fx={fx:.1f} fy={fy:.1f} cx={cx:.1f} cy={cy:.1f}",
                            (10, 25), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (0, 255, 0), 1)

            # Concatenate and add FPS
            display = np.hstack([rgb, depth_color])
            cv2.putText(
                display, f"FPS: {fps:.1f}  Frame: {frame.frame_index}",
                (10, 30), cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 255, 0), 2,
            )
            cv2.imshow("RGB-D Stream", display)

            # Save to disk if recording
            if args.record:
                save_frame(args.record, frame.frame_index, rgb, depth)

            frame_idx += 1

            if cv2.waitKey(1) & 0xFF == 27:  # ESC to quit
                break

    except KeyboardInterrupt:
        pass
    except ConnectionError as e:
        print(f"Connection lost: {e}")
    finally:
        cv2.destroyAllWindows()
        sock.close()
        server.close()
        print("Stopped.")


if __name__ == "__main__":
    main()
