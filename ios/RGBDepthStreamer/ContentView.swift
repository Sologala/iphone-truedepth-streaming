import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var stream = StreamManager()

    @State private var host: String = "192.168.1.100"
    @State private var port: String = "9999"
    @State private var frameIndex: UInt32 = 0

    var body: some View {
        ZStack {
            // Camera preview
            CameraPreview(session: camera.session)
                .ignoresSafeArea()

            VStack {
                // Status bar
                HStack {
                    Circle()
                        .fill(stream.state == .connected ? Color.green : Color.red)
                        .frame(width: 12, height: 12)
                    Text(stream.state == .connected
                         ? "Streaming \(String(format: "%.1f", camera.fps)) fps"
                         : stream.state.rawValue)
                        .font(.caption)
                        .foregroundColor(.white)
                    Spacer()
                    if let err = stream.lastError {
                        Text(err)
                            .font(.caption2)
                            .foregroundColor(.orange)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 44)
                .background(Color.black.opacity(0.5))

                Spacer()

                // Connection controls
                VStack(spacing: 8) {
                    HStack {
                        TextField("Host IP", text: $host)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                            .frame(width: 140)
                        TextField("Port", text: $port)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.numberPad)
                            .frame(width: 80)
                    }

                    HStack(spacing: 16) {
                        Button(stream.state == .connected ? "Disconnect" : "Connect") {
                            if stream.state == .connected {
                                stream.disconnect()
                                camera.stop()
                            } else {
                                startStreaming()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(stream.state == .connected ? .red : .blue)
                    }
                }
                .padding()
                .background(.ultraThinMaterial)
            }
        }
        .onAppear {
            do {
                try camera.setup()
            } catch {
                stream.lastError = error.localizedDescription
            }
        }
    }

    private func startStreaming() {
        guard let portNum = UInt16(port) else {
            stream.lastError = "Invalid port number"
            return
        }

        frameIndex = 0

        // Set up frame pipeline: camera → serialize → send
        camera.onFrame = { jpeg, depthCompressed, depthW, depthH, intrinsics, rgbW, rgbH in
            let msg = FrameSerializer.encode(
                timestamp: UInt64(CFAbsoluteTimeGetCurrent() * 1_000_000),
                frameIndex: frameIndex,
                rgbJPEG: jpeg,
                rgbWidth: UInt32(rgbW),
                rgbHeight: UInt32(rgbH),
                depthCompressed: depthCompressed,
                depthWidth: UInt32(depthW),
                depthHeight: UInt32(depthH),
                intrinsics: intrinsics
            )
            stream.send(data: msg)
            frameIndex &+= 1
        }

        stream.onReady = { [weak camera] in
            camera?.start()
        }

        stream.connect(host: host, port: portNum)
    }
}

// MARK: - Camera preview

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.session = session
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

final class PreviewView: UIView {
    var session: AVCaptureSession? {
        didSet {
            (layer as? AVCaptureVideoPreviewLayer)?.session = session
        }
    }

    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }
}
