import AppKit
import AVFoundation
import SwiftUI

private typealias IntegrationState<Value> = SwiftUI.State<Value>

struct StudioServicesView: View {
    private enum Tool: String, Identifiable {
        case voice, email
        var id: String { rawValue }
    }

    @IntegrationState private var tool: Tool?

    var body: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: NoraUI.Space.half) {
                Text("Инструменты").font(NoraUI.headline).accessibilityAddTraits(.isHeader)
                SettingsRow(title: "VoiceStudio", subtitle: "Озвучка текста на этом Mac", symbol: "waveform") {
                    Button("Озвучить") { tool = .voice }.buttonStyle(.bordered)
                }
                Divider()
                SettingsRow(title: "Resend", subtitle: "Отправка письма с подтверждённого адреса", symbol: "envelope") {
                    Button("Написать") { tool = .email }.buttonStyle(.bordered)
                }
            }
        }
        .sheet(item: $tool) { tool in
            switch tool {
            case .voice: VoiceStudioForm()
            case .email: ResendForm()
            }
        }
    }
}

private struct VoiceStudioForm: View {
    @Environment(\.dismiss) private var dismiss
    @IntegrationState private var voices = [StudioServices.Voice(voice_id: "default", name: "Голос по умолчанию")]
    @IntegrationState private var voice = "default"
    @IntegrationState private var input = ""
    @IntegrationState private var message = ""
    @IntegrationState private var error = false
    @IntegrationState private var work: Task<Void, Never>?
    @IntegrationState private var player: AVAudioPlayer?

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.control) {
            PageHeader(title: "VoiceStudio", subtitle: "Синтез речи через локальный VoiceStudio") { EmptyView() }
            SettingsRow(title: "Голос", symbol: "waveform") {
                Picker("Голос", selection: $voice) {
                    ForEach(voices) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
                .accessibilityLabel("Голос")
                Button("Обновить список", action: refreshVoices)
                    .disabled(Monitor.isDemo || work != nil)
            }
            Text("Текст для озвучки").font(NoraUI.headline)
            TextEditor(text: $input)
                .font(NoraUI.body)
                .accessibilityLabel("Текст для озвучки")
                .frame(minHeight: NoraUI.Space.page * 4)
                .padding(NoraUI.Space.small)
                .background(NoraUI.surface, in: RoundedRectangle(cornerRadius: NoraUI.Radius.control))
            IntegrationMessage(text: message, isError: error)
            HStack(spacing: NoraUI.Space.small) {
                Link("Скачать VoiceStudio", destination: StudioServices.voiceDownload)
                Spacer()
                Button("Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Стоп") { stop() }
                    .disabled(work == nil && player == nil)
                Button("Воспроизвести", action: speak)
                    .buttonStyle(.borderedProminent)
                    .disabled(Monitor.isDemo || work != nil || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(NoraUI.Space.section)
        .frame(width: NoraUI.Space.page * 18)
        .onDisappear(perform: stop)
    }

    private func refreshVoices() {
        start(status: "Загружаем голоса…") {
            let available = try await StudioServices.voices()
            try Task.checkCancellation()
            guard !available.isEmpty else { throw StudioServiceError(message: "В VoiceStudio пока нет доступных голосов.") }
            voices = available
            if !available.contains(where: { $0.id == voice }) { voice = available[0].id }
            message = "Голоса загружены."
        }
    }

    private func speak() {
        let text = input
        let selection = voice
        player?.stop()
        player = nil
        start(status: "Готовим аудио…") {
            let data = try await StudioServices.synthesize(text: text, voice: selection)
            try Task.checkCancellation()
            guard !AppLock.shared.isLocked else { throw CancellationError() }
            let audio = try AVAudioPlayer(data: data)
            guard audio.play() else { throw StudioServiceError(message: "Не удалось воспроизвести аудио.") }
            player = audio
            message = "Аудио готово."
        }
    }

    private func start(status: String, operation: @escaping @MainActor () async throws -> Void) {
        guard work == nil, !AppLock.shared.isLocked, !Monitor.isDemo else { return }
        error = false
        message = status
        work = Task { @MainActor in
            do { try await operation() }
            catch {
                if !Task.isCancelled {
                    message = error.localizedDescription
                    self.error = true
                }
            }
            if !Task.isCancelled { work = nil }
        }
    }

    private func stop() {
        work?.cancel()
        work = nil
        player?.stop()
        player = nil
        message = ""
    }
}

private struct ResendForm: View {
    @Environment(\.dismiss) private var dismiss
    @IntegrationState private var accountID = ""
    @IntegrationState private var accounts: [ApiConnection] = []
    @IntegrationState private var from = ""
    @IntegrationState private var to = ""
    @IntegrationState private var subject = ""
    @IntegrationState private var bodyText = ""
    @IntegrationState private var attempt = UUID()
    @IntegrationState private var isSending = false
    @IntegrationState private var sent = false
    @IntegrationState private var message = ""
    @IntegrationState private var error = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.medium) {
            PageHeader(title: "Письмо через Resend", subtitle: "Проверь поля перед отправкой") { EmptyView() }
            details.disabled(isSending || sent)
            IntegrationMessage(text: message, isError: error)
            HStack(spacing: NoraUI.Space.small) {
                Link("Домены Resend", destination: StudioServices.resendSetup)
                Spacer()
                Button(sent ? "Готово" : "Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSending)
                if !sent {
                    Button("Отправить", action: send)
                        .buttonStyle(.borderedProminent)
                        .disabled(isSending || Monitor.isDemo || accountID.isEmpty || from.isEmpty
                                  || to.isEmpty || subject.isEmpty || bodyText.isEmpty)
                }
            }
        }
        .padding(NoraUI.Space.section)
        .frame(width: NoraUI.Space.page * 18)
        .interactiveDismissDisabled(isSending)
        .onAppear(perform: loadAccounts)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: NoraUI.Space.small) {
            if accounts.isEmpty {
                SettingsRow(title: "Ключ Resend", subtitle: "Добавь ключ через шаблон Resend в разделе «Устройство → Ключи».",
                            symbol: "key") {
                    Button("Открыть ключи") {
                        dismiss()
                        DispatchQueue.main.async { DeviceScreen.open(.keys) }
                    }
                }
            } else {
                Picker("Ключ Resend", selection: $accountID) {
                    ForEach(accounts) { Text($0.name).tag($0.id) }
                }
                .onChange(of: accountID) { _ in didEdit() }
            }
            TextField("Отправитель", text: $from, prompt: Text("Адрес на подтверждённом домене"))
                .onChange(of: from) { _ in didEdit() }
            TextField("Получатели", text: $to, prompt: Text("Адреса через запятую"))
                .onChange(of: to) { _ in didEdit() }
            TextField("Тема", text: $subject)
                .onChange(of: subject) { _ in didEdit() }
            Text("Текст письма").font(NoraUI.headline)
            TextEditor(text: $bodyText)
                .font(NoraUI.body)
                .accessibilityLabel("Текст письма")
                .frame(minHeight: NoraUI.Space.page * 4)
                .padding(NoraUI.Space.small)
                .background(NoraUI.surface, in: RoundedRectangle(cornerRadius: NoraUI.Radius.control))
                .onChange(of: bodyText) { _ in didEdit() }
        }
    }

    private func loadAccounts() {
        guard !Monitor.isDemo else { return }
        accounts = ApiKeyStore.all.filter {
            guard $0.auth == .bearer, let url = URL(string: $0.baseURL) else { return false }
            return url.scheme?.lowercased() == "https" && url.host?.lowercased() == "api.resend.com"
                && (url.port == nil || url.port == 443) && url.user == nil && url.password == nil
        }
        if !accounts.contains(where: { $0.id == accountID }) { accountID = accounts.first?.id ?? "" }
    }

    private func didEdit() {
        attempt = UUID()
        message = ""
    }

    private func send() {
        guard !sent, !isSending, !Monitor.isDemo, !AppLock.shared.isLocked,
              accounts.contains(where: { $0.id == accountID }) else { return }
        guard let key = ApiKeyStore.secret(accountID) else {
            error = true
            message = "Ключ Resend недоступен. Проверь его в разделе «Устройство → Ключи»."
            return
        }
        isSending = true
        error = false
        message = "Отправляем письмо…"
        Task { @MainActor in
            defer { isSending = false }
            do {
                try await StudioServices.sendEmail(from: from, to: to, subject: subject, text: bodyText, key: key, attempt: attempt)
                sent = true
                message = "Resend принял письмо к отправке."
            } catch {
                self.error = true
                message = error.localizedDescription
            }
        }
    }
}

private struct IntegrationMessage: View {
    let text: String
    let isError: Bool

    var body: some View {
        if !text.isEmpty {
            Label(text, systemImage: isError ? "exclamationmark.circle" : "info.circle")
                .font(NoraUI.caption)
                .foregroundStyle(isError ? Color(nsColor: Theme.bad) : NoraUI.secondaryInk)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

struct StudioServices_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            StudioServicesView().preferredColorScheme(.light)
            StudioServicesView().preferredColorScheme(.dark)
        }
        .frame(width: NoraUI.Space.page * 18)
    }
}
