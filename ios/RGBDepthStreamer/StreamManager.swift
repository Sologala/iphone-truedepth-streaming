import Foundation
import Network

/// TCP client that connects to the PC receiver and streams Frame protobuf messages.
final class StreamManager: ObservableObject {

    enum State: String {
        case disconnected, connecting, connected
    }

    @Published var state: State = .disconnected
    @Published var lastError: String?

    private var connection: NWConnection?
    private let sendQueue = DispatchQueue(label: "stream.send", qos: .userInitiated)
    private var host: NWEndpoint.Host?
    private var port: NWEndpoint.Port?

    /// Start streaming loop. Called after connection is established.
    var onReady: (() -> Void)?

    // MARK: - Connection

    func connect(host: String, port: UInt16) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            lastError = "Invalid port"
            return
        }
        self.host = NWEndpoint.Host(host)
        self.port = nwPort

        state = .connecting
        lastError = nil

        let nwHost = NWEndpoint.Host(host)
        connection = NWConnection(
            host: nwHost,
            port: nwPort,
            using: .tcp
        )

        connection?.stateUpdateHandler = { [weak self] newState in
            DispatchQueue.main.async {
                switch newState {
                case .ready:
                    self?.state = .connected
                    self?.onReady?()
                case .failed(let error):
                    self?.state = .disconnected
                    self?.lastError = error.localizedDescription
                case .cancelled:
                    self?.state = .disconnected
                case .waiting(let error):
                    self?.lastError = "Waiting: \(error.localizedDescription)"
                default:
                    break
                }
            }
        }

        connection?.start(queue: sendQueue)
    }

    func disconnect() {
        connection?.cancel()
        connection = nil
        state = .disconnected
    }

    // MARK: - Send

    /// Send a raw byte buffer (length-prefixed frame). Thread-safe.
    func send(data: Data) {
        guard state == .connected, let conn = connection else { return }

        // Prepend 4-byte big-endian length
        var packet = Data()
        var length = UInt32(data.count).bigEndian
        withUnsafeBytes(of: &length) { packet.append(contentsOf: $0) }
        packet.append(data)

        conn.send(content: packet, completion: .contentProcessed({ [weak self] error in
            if let error = error {
                DispatchQueue.main.async {
                    self?.lastError = error.localizedDescription
                }
            }
        }))
    }
}
