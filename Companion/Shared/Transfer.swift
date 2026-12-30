import Foundation
import Network
import CryptoKit

// A new key is shown by the Mac for each reception. Nothing is saved in preferences.
enum Link {
    static let type = "_memobrain._tcp"
    static func name(_ code: String) -> String {
        "Memo-" + SHA256.hash(data: Data(code.utf8)).prefix(5).map { String(format:"%02x",$0) }.joined()
    }
    static func parameters(_ code: String) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let key = SymmetricKey(data: Data(code.utf8))
        let secret = Data(HMAC<SHA256>.authenticationCode(for: Data("Memo Nearby 1".utf8), using: key))
        let identity = Data("Memo".utf8)
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions,
            secret.withUnsafeBytes { DispatchData(bytes:$0) } as __DispatchData,
            identity.withUnsafeBytes { DispatchData(bytes:$0) } as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let p = NWParameters(tls:tls)
        p.includePeerToPeer = true
        return p
    }
}

final class Nearby: ObservableObject {
    @Published var status = ""
    @Published var busy = false
    private var peer: NWConnection?
    private var timeout: DispatchWorkItem?
    private var file: FileHandle?
    private var temp: URL?
    private var listener: NWListener?
    private var browser: NWBrowser?
    private let limit: UInt64 = 512 * 1024 * 1024

    func stop(_ message: String = "") {
        timeout?.cancel()
        timeout = nil
        peer?.cancel()
        peer = nil
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        try? file?.close()
        file = nil
        if let url = temp { try? FileManager.default.removeItem(at:url) }
        temp = nil
        status = message
        busy = false
    }

    func expire(after seconds: Double) {
        timeout?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.stop("Délai dépassé. Relance la réception.") }
        timeout = job
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds,execute:job)
    }

    #if os(macOS)
    func receive(_ accept: @escaping (URL) -> Bool) {
        stop()
        let code = String(UUID().uuidString.replacingOccurrences(of:"-",with:"").prefix(12))
        do {
            let server = try NWListener(using:Link.parameters(code))
            listener = server
            server.service = .init(name:Link.name(code),type:Link.type)
            server.stateUpdateHandler = { [weak self, weak server] state in
                guard let self, let server, self.listener === server else { return }
                if case .failed(let err) = state { self.stop(err.localizedDescription) }
            }
            server.newConnectionHandler = { [weak self,weak server] connection in
                guard let self, let server, self.listener === server, self.peer == nil else { connection.cancel(); return }
                self.peer = connection
                connection.stateUpdateHandler = { [weak self,weak connection] state in
                    guard let self, let connection, self.peer === connection else { return }
                    switch state {
                    case .failed: self.stop("Connexion refusée. Recommence avec un nouveau code.")
                    case .ready:
                        self.listener?.cancel()
                        self.listener = nil
                        self.status = "Réception en cours…"
                        self.expire(after:600)
                        connection.receive(minimumIncompleteLength:8, maximumLength:8) { [weak self] data,_,_,_ in
                            guard let self, self.peer === connection else { return }
                            guard let data, data.count == 8 else { self.stop("En-tête incomplet."); return }
                            let size = data.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                            guard size > 0 && size <= self.limit else { self.stop("Taille invalide."); return }
                            let url = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString+".m4a")
                            do {
                                try Data().write(to:url,options:.withoutOverwriting)
                                self.temp = url
                                self.file = try FileHandle(forWritingTo:url)
                                self.read(connection,size,accept)
                            } catch { self.stop(error.localizedDescription) }
                        }
                    default: break
                    }
                }
                connection.start(queue:.main)
            }
            busy = true
            status = "Code iPhone · " + code + "   (2 min)"
            expire(after:120)
            server.start(queue:.main)
        } catch { stop(error.localizedDescription) }
    }

    private func read(_ connection: NWConnection, _ left: UInt64, _ accept: @escaping (URL) -> Bool) {
        connection.receive(minimumIncompleteLength:1,maximumLength:min(65536,Int(left))) { [weak self] data,_,_,_ in
            guard let self, self.peer === connection, let url = self.temp else { return }
            guard let data, !data.isEmpty else { self.stop("Transfert interrompu."); return }
            do {
                try self.file?.write(contentsOf:data)
                if data.count < left { self.read(connection,left-UInt64(data.count),accept); return }
                try self.file?.close()
                self.file = nil
                guard accept(url) else { self.stop("Import impossible."); return }
                connection.send(content:Data([1]),completion:.contentProcessed { [weak self] _ in
                    if self?.peer === connection { self?.stop("Prise reçue.") }
                })
            } catch { self.stop(error.localizedDescription) }
        }
    }
    #else
    func send(_ url: URL, code: String) {
        stop()
        let search = NWBrowser(for:.bonjour(type:Link.type,domain:nil),using: .tcp)
        browser = search
        busy = true
        status = "Recherche du Mac…"
        expire(after:30)
        search.browseResultsChangedHandler = { [weak self,weak search] results,_ in
            guard let self, let search, self.browser === search else { return }
            for result in results {
                guard case let .service(name,_,_,_) = result.endpoint, name.hasPrefix(Link.name(code)) else { continue }
                self.browser = nil
                search.cancel()
                let connection = NWConnection(to:result.endpoint,using:Link.parameters(code))
                self.peer = connection
                connection.stateUpdateHandler = { [weak self,weak connection] state in
                    guard let self, let connection, self.peer === connection else { return }
                    switch state {
                    case .failed: self.stop("Vérifie le code et le réseau.")
                    case .ready:
                        self.status = "Envoi en cours…"
                        self.expire(after:600)
                        do {
                            let handle = try FileHandle(forReadingFrom:url)
                            self.file = handle
                            var count = try handle.seekToEnd()
                            guard count > 0 && count <= self.limit else { self.stop("Taille maximale 512 Mo."); return }
                            try handle.seek(toOffset:0)
                            count = count.bigEndian
                            self.write(connection,Data(bytes:&count,count:8))
                        } catch { self.stop(error.localizedDescription) }
                    default: break
                    }
                }
                connection.start(queue:.main)
                break
            }
        }
        search.start(queue:.main)
    }
    private func write(_ connection:NWConnection, _ data: Data) {
        connection.send(content:data,completion:.contentProcessed { [weak self] error in
            guard let self, self.peer === connection else { return }
            if let error { self.stop(error.localizedDescription); return }
            do {
                if let bytes = try self.file?.read(upToCount:65536), !bytes.isEmpty {
                    self.write(connection,bytes)
                } else {
                    connection.receive(minimumIncompleteLength:1, maximumLength:1) { [weak self] reply,_,_,_ in
                        guard self?.peer === connection else { return }
                        self?.stop(reply == Data([1]) ? "Prise reçue sur le Mac." : "Réception non confirmée.")
                    }
                }
            } catch { self.stop(error.localizedDescription) }
        })
    }
    #endif
}
