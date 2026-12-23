import Dispatch
import Foundation
import Network
import Security

nonisolated enum VelvetWireLink {
    static func velvetExecute(host: String, port: UInt16, useTLS: Bool, request: Data,
                        deadline: DispatchTime, bodyLimit: Int = 16 * 1024 * 1024) async throws -> VelvetReplyDecoder.Response {
        try Task.checkCancellation()
        guard !host.isEmpty, port != 0, let endpointPort = NWEndpoint.Port(rawValue: port) else {
            throw URLError(.badURL)
        }
        guard DispatchTime.now() < deadline else { throw URLError(.timedOut) }

        let tls: NWProtocolTLS.Options?
        if useTLS {
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, host)
            sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
            sec_protocol_options_add_tls_application_protocol(options.securityProtocolOptions, "http/1.1")
            tls = options
        } else {
            tls = nil
        }

        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
        return try await Exchange(connection: connection, deadline: deadline, bodyLimit: bodyLimit).run(request)
    }

    // The continuation, parser, timer and cancellation flag are accessed only on queue.
    private nonisolated final class Exchange: @unchecked Sendable {
        typealias Response = VelvetReplyDecoder.Response

        private let connection: NWConnection
        private let deadline: DispatchTime
        private let queue = DispatchQueue(label: "VelvetWireLink.NetworkHTTPConnection")
        private var continuation: CheckedContinuation<Response, Error>?
        private var timer: DispatchSourceTimer?
        private var parser: VelvetReplyDecoder
        private var cancelled = false

        init(connection: NWConnection, deadline: DispatchTime, bodyLimit: Int) {
            self.parser = VelvetReplyDecoder(bodyLimit: bodyLimit)
            self.connection = connection
            self.deadline = deadline
        }

        func run(_ request: Data) async throws -> Response {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    queue.async {
                        self.continuation = continuation
                        if self.cancelled {
                            self.finish(.failure(CancellationError()))
                        } else if DispatchTime.now() >= self.deadline {
                            self.finish(.failure(URLError(.timedOut)))
                        } else {
                            self.start(request)
                        }
                    }
                }
            } onCancel: {
                self.queue.async {
                    self.cancelled = true
                    self.finish(.failure(CancellationError()))
                }
            }
        }

        private func start(_ request: Data) {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { self.finish(.failure(URLError(.timedOut))) }
            timer.schedule(deadline: deadline)
            self.timer = timer
            timer.activate()

            connection.stateUpdateHandler = { state in
                switch state {
                case .waiting(let error), .failed(let error):
                    self.finish(.failure(error))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            connection.send(content: request, completion: .contentProcessed { error in
                if let error {
                    self.finish(.failure(error))
                } else {
                    self.receive()
                }
            })
        }

        private func receive() {
            guard continuation != nil else { return }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, eof, error in
                guard self.continuation != nil else { return }
                do {
                    if let error { throw error }
                    guard DispatchTime.now() < self.deadline else { throw URLError(.timedOut) }
                    if let response = try self.parser.receive(data, isComplete: eof) {
                        self.finish(.success(response))
                    } else if eof {
                        self.finish(.failure(URLError(.badServerResponse)))
                    } else {
                        self.receive()
                    }
                } catch {
                    self.finish(.failure(error))
                }
            }
        }

        private func finish(_ result: Result<Response, Error>) {
            guard let continuation else { return }
            self.continuation = nil
            timer?.cancel()
            timer = nil
            connection.stateUpdateHandler = nil
            connection.cancel()
            continuation.resume(with: result)
        }
    }
}
