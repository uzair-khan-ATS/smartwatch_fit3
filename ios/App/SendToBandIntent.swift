import AppIntents
import Fit3Kit

/// Ação do app Atalhos: "Send to Galaxy Fit3".
/// Use em automações (Mensagem recebida, E-mail recebido…) para levar avisos à pulseira.
struct SendToBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Send to Galaxy Fit3"
    static var description = IntentDescription("Shows a notification on the Galaxy Fit3 band.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Title")
    var headline: String

    @Parameter(title: "Message", default: "")
    var message: String

    @Parameter(title: "App", default: .messages)
    var app: IntentApp

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$headline) to the band") {
            \.$message
            \.$app
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let band = BandManager.shared
        // Aberto em segundo plano pelo Atalhos: dá tempo de reconectar antes de enviar.
        _ = await band.waitUntilReady(timeout: 12)
        band.sendNotification(title: headline, body: message, app: app.forwarded)
        return .result()
    }
}

enum IntentApp: String, AppEnum {
    case messages, mail, phone, other

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static var caseDisplayRepresentations: [IntentApp: DisplayRepresentation] = [
        .messages: "Messages",
        .mail: "Email",
        .phone: "Phone",
        .other: "Other",
    ]

    var forwarded: ForwardedApp {
        switch self {
        case .messages: return .messages
        case .mail: return .mail
        case .phone: return .phone
        case .other: return .other
        }
    }
}
