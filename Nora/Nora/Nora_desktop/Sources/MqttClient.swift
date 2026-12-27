import Foundation

/// Простой клиент MQTT 3.1.1 на сокетах, без сторонних библиотек.
///
/// Зачем: Нора умеет принимать команды по MQTT (см. `--server` в ядре Норы,
/// темы `nora/command` и `nora/response` в `core/config.py`). Приложение
/// публикует команду в `nora/command`, слушает ответ в `nora/response`
/// и показывает его на экране.
///
/// Поддерживается ровно то, что нужно для команд: подключение (в том числе
/// с логином и паролем), публикация, подписка и keepalive. QoS 0 — без
/// подтверждений: команда либо дошла, либо нет.
///
/// Устройство: чтение сокета идёт своим потоком и занимает его целиком,
/// поэтому отправка (команда, подписка, keepalive) пишет в сокет прямо из
/// вызвавшего потока под замком. Иначе подписка так и не выполнилась бы:
/// первый же запущенный поток чтения больше никого в очередь не пускает.
final class MqttClient {

    enum State: String {
        case off = "не подключено"
        case connecting = "подключаюсь…"
        case on = "подключено"
        case failed = "нет связи"
    }

    /// Что случилось — на главном потоке.
    var onState: ((State) -> Void)?
    var onMessage: ((String, String) -> Void)?
    var onLog: ((String) -> Void)?

    private let queue = DispatchQueue(label: "ru.nora.mqtt")
    private let lock = NSLock()
    private var socketFD: Int32 = -1
    private var running = false
    private var clientId = "nora-desktop"
    private var keepAlive: UInt16 = 30
    private var stateValue: State = .off

    var state: State {
        lock.lock()
        defer { lock.unlock() }
        return stateValue
    }

    // MARK: - Подключение

    func connect(host: String, port: UInt16, user: String, password: String) {
        disconnect()
        running = true
        setState(.connecting)
        log("подключаюсь к \(host):\(port)")

        queue.async { [weak self] in
            guard let self else { return }
            guard let fd = Self.openSocket(host: host, port: port) else {
                self.log("не удалось открыть соединение с \(host):\(port)")
                self.setState(.failed)
                self.running = false
                return
            }
            self.lock.lock()
            self.socketFD = fd
            self.lock.unlock()

            // Ждём ответа не дольше 10 секунд — иначе экран молчит непонятно почему.
            var timeout = timeval(tv_sec: 10, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            guard self.sendRaw(Self.connectPacket(clientId: self.clientId,
                                                  keepAlive: self.keepAlive,
                                                  user: user, password: password)) else {
                self.log("не удалось отправить приветствие брокеру")
                self.closeSocket()
                self.setState(.failed)
                return
            }

            guard self.waitForConnAck() else {
                self.log("брокер не подтвердил подключение. Проверьте адрес, логин и пароль")
                self.closeSocket()
                self.setState(.failed)
                return
            }

            self.setState(.on)
            self.log("подключено к брокеру")
            self.readLoop()
        }
    }

    func disconnect() {
        running = false
        if state == .on {
            _ = sendRaw([0xE0, 0x00])
        }
        closeSocket()
        setState(.off)
    }

    /// Подписаться на тему. Пишем прямо из вызвавшего потока: очередь занята чтением.
    func subscribe(_ topic: String) {
        guard state == .on else { return }
        guard sendRaw(Self.subscribePacket(packetId: 1, topic: topic)) else { return }
        log("слушаю тему \(topic)")
    }

    /// Отправить сообщение в тему. Возвращает, удалось ли.
    @discardableResult
    func publish(_ topic: String, text: String) -> Bool {
        guard state == .on else {
            log("некуда отправлять: нет связи с брокером")
            return false
        }
        let packet = Self.publishPacket(topic: topic, payload: Array(text.utf8))
        guard sendRaw(packet) else {
            log("не удалось отправить сообщение")
            return false
        }
        log("отправлено в \(topic): \(text)")
        return true
    }

    // MARK: - Чтение

    private func readLoop() {
        var lastPing = Date()
        while running {
            var header: UInt8 = 0
            let headerRead = recv(socketFD, &header, 1, 0)

            if headerRead < 0 {
                // Тишина в сокете — это не обрыв. Проверяем, жив ли брокер.
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    if Date().timeIntervalSince(lastPing) > TimeInterval(keepAlive) / 2 {
                        _ = sendRaw([0xC0, 0x00])
                        lastPing = Date()
                    }
                    continue
                }
                if running { log("связь с брокером потеряна") ; setState(.failed) }
                closeSocket()
                return
            }

            if headerRead == 0 {
                if running { log("брокер закрыл соединение"); setState(.failed) }
                closeSocket()
                return
            }

            guard let length = readRemainingLength() else {
                if running { log("не удалось прочитать сообщение"); setState(.failed) }
                closeSocket()
                return
            }

            var payload = [UInt8](repeating: 0, count: length)
            var got = 0
            while got < length {
                let chunk = payload.withUnsafeMutableBytes { buffer -> Int in
                    recv(socketFD, buffer.baseAddress! + got, length - got, 0)
                }
                if chunk <= 0 { break }
                got += chunk
            }

            if header >> 4 == 3 { handlePublish(payload) }

            if Date().timeIntervalSince(lastPing) > TimeInterval(keepAlive) / 2 {
                _ = sendRaw([0xC0, 0x00])
                lastPing = Date()
            }
        }
    }

    private func readRemainingLength() -> Int? {
        var value = 0
        var multiplier = 1
        for _ in 0..<4 {
            var byte: UInt8 = 0
            if recv(socketFD, &byte, 1, 0) <= 0 { return nil }
            value += Int(byte & 0x7F) * multiplier
            if byte & 0x80 == 0 { return value }
            multiplier *= 128
        }
        return nil
    }

    private func handlePublish(_ payload: [UInt8]) {
        guard payload.count >= 2 else { return }
        let topicLength = Int(payload[0]) << 8 | Int(payload[1])
        guard payload.count >= 2 + topicLength else { return }
        let topic = String(decoding: payload[2..<(2 + topicLength)], as: UTF8.self)
        let body = String(decoding: payload[(2 + topicLength)...], as: UTF8.self)
        guard !body.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onMessage?(topic, body)
        }
    }

    private func waitForConnAck() -> Bool {
        var header: UInt8 = 0
        if recv(socketFD, &header, 1, 0) <= 0 { return false }
        guard let length = readRemainingLength(), length >= 2 else { return false }
        var body = [UInt8](repeating: 0, count: length)
        var got = 0
        while got < length {
            let chunk = body.withUnsafeMutableBytes { buffer -> Int in
                recv(socketFD, buffer.baseAddress! + got, length - got, 0)
            }
            if chunk <= 0 { return false }
            got += chunk
        }
        // Первый байт ответа — признак сессии, второй — код: 0 значит «принято».
        return body[1] == 0
    }

    // MARK: - Сокет

    private static func openSocket(host: String, port: UInt16) -> Int32? {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM,
                             ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil,
                             ai_addr: nil, ai_next: nil)
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }

        var node: UnsafeMutablePointer<addrinfo>? = first
        while let current = node {
            let fd = socket(current.pointee.ai_family, current.pointee.ai_socktype,
                            current.pointee.ai_protocol)
            if fd >= 0 {
                // Darwin.connect явно: иначе имя перекрывает наш собственный connect.
                if Darwin.connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen) == 0 {
                    return fd
                }
                close(fd)
            }
            node = current.pointee.ai_next
        }
        return nil
    }

    private func closeSocket() {
        lock.lock()
        let fd = socketFD
        socketFD = -1
        lock.unlock()
        if fd >= 0 { close(fd) }
    }

    /// Запись под замком: в сокет пишут и поток чтения (keepalive), и экран (команда).
    private func sendRaw(_ bytes: [UInt8]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard socketFD >= 0 else { return false }
        var sent = 0
        while sent < bytes.count {
            let chunk = bytes.withUnsafeBytes { buffer -> Int in
                Darwin.send(socketFD, buffer.baseAddress! + sent, bytes.count - sent, 0)
            }
            if chunk <= 0 { return false }
            sent += chunk
        }
        return true
    }

    // MARK: - Сборка пакетов

    private static func variableLength(_ value: Int) -> [UInt8] {
        var result: [UInt8] = []
        var rest = value
        repeat {
            var byte = UInt8(rest % 128)
            rest /= 128
            if rest > 0 { byte |= 0x80 }
            result.append(byte)
        } while rest > 0
        return result
    }

    private static func text(_ value: String) -> [UInt8] {
        let bytes = Array(value.utf8)
        return [UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)] + bytes
    }

    private static func connectPacket(clientId: String, keepAlive: UInt16,
                                      user: String, password: String) -> [UInt8] {
        var body = text("MQTT")
        body.append(4)                                  // версия протокола 3.1.1
        var flags: UInt8 = 0x02                         // чистая сессия
        if !user.isEmpty { flags |= 0x80 }
        if !password.isEmpty { flags |= 0x40 }
        body.append(flags)
        body.append(UInt8(keepAlive >> 8))
        body.append(UInt8(keepAlive & 0xFF))
        body += text(clientId)
        if !user.isEmpty { body += text(user) }
        if !password.isEmpty { body += text(password) }
        return [0x10] + variableLength(body.count) + body
    }

    private static func publishPacket(topic: String, payload: [UInt8]) -> [UInt8] {
        let body = text(topic) + payload
        return [0x30] + variableLength(body.count) + body
    }

    private static func subscribePacket(packetId: UInt16, topic: String) -> [UInt8] {
        let body = [UInt8(packetId >> 8), UInt8(packetId & 0xFF)] + text(topic) + [0x00]
        return [0x82] + variableLength(body.count) + body
    }

    // MARK: - Служебное

    private func setState(_ new: State) {
        lock.lock()
        stateValue = new
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onState?(new)
        }
    }

    private func log(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(text)
        }
    }
}
