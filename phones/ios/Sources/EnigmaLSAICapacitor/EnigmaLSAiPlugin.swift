import Foundation
import Capacitor
import UIKit
import EnigmaLSShell
import EnigmaLSCore
import EnigmaLSAI
import EnigmaLSCapacitor

/// The page's AI in an app whose page runs in Capacitor's web view (on-device-ai.md 10.2): the web
/// kit's `native` runner. The page runs no model; it asks the native kit (`EnigmaLSAIKit`), whose
/// models run on the phone, and gets text back. The host's own plugin subclasses it in its plugin
/// package and gives the kit:
///
/// ```swift
/// @objc(AcmeAiPlugin)
/// public final class AcmeAiPlugin: EnigmaLSAiPlugin, CAPBridgedPlugin {
///     public let identifier = "AcmeAiPlugin"
///     public let jsName = "AcmeAi"
///     public let pluginMethods = EnigmaLSAiPlugin.aiMethods
///     override public var ai: EnigmaLSAIKit? { AcmeApp.ai }
/// }
/// ```
///
/// - `aiCapability({ capability, lang?, to? })` → the state (4.1: `state`, `reason`, `runner`,
///   `languages`, `download { bytes, by }`, `progress`).
/// - `aiPrepare({ capability, lang?, to? })`: the phone asks the person first, in its own words with the
///   size (a page never starts a download by itself); resolves when ready; progress as `aiProgress`
///   `{ capability, progress }`; rejected `DECLINED`, or with the off reason's code.
/// - `aiRemove({ capability? })`: the kit's models (all of them without one).
/// - `aiCaptionsStart({ source, lang })`, `aiCaptionsAudio({ source, pcm })` (16 kHz 16-bit mono, base64,
///   200 ms a piece), `aiCaptionsStop({ source })`: the page's own web call, recognised in sessions of
///   its own fed only by what it sends; lines as `aiCaption { source, id, text, final, spokenAt }`, a stop
///   by itself as `aiStopped { source, reason }`. Rejected `CALL_LIVE` while a call of the app is live:
///   the page never hears nor stops it.
/// - `aiTranslate({ text, from, to? })` → `{ ok: true, text } | { ok: false, code }`.
/// - `aiSummarize({ lines, purpose, kind, id, lang?, force? })` → the summary (7.4); `aiAsk({ question,
///   lines, lang? })` → `{ found, text, lines }`; `aiDraft({ lines, me, wish?, lang? })` → `{ text }`: on
///   lines the page already holds.
/// - `aiTranscriptsShow()`: the phone's own screen of the transcripts kept by the app's calls. A page
///   never lists nor reads them (the owner's decision of 13 December): it is given one, as
///   `aiTranscriptOpened` (the transcript's JSON), only when the person taps Open on it there.
///
/// Each answers only while the web view shows the site of Capacitor's server address: `NOT_HERE`
/// otherwise; `OFF` with the reason when the kit is not given.
open class EnigmaLSAiPlugin: CAPPlugin {
    public static let aiMethods: [CAPPluginMethod] = AIPluginRules.methods.map {
        CAPPluginMethod(name: $0, returnType: CAPPluginReturnPromise)
    }

    /// The app's AI kit, or nil: every capability is off.
    open var ai: EnigmaLSAIKit? { nil }

    open var notHereCode: String { PluginRules.notHereCode }

    public func onOwnPage() -> Bool {
        PluginRules.onSite(bridge?.webView?.url, site: bridge?.config.serverURL)
    }

    /// The kit, on the site's page; the call is rejected otherwise.
    private func kit(_ call: CAPPluginCall) -> EnigmaLSAIKit? {
        guard onOwnPage() else {
            call.reject("Not available here", notHereCode)
            return nil
        }
        guard let ai else {
            call.reject("Not on this device", "OFF", nil, ["reason": AIOffReason.noRunner.rawValue])
            return nil
        }
        return ai
    }

    private func run(_ call: CAPPluginCall, _ work: @escaping (EnigmaLSAIKit) async throws -> [String: Any]) {
        guard let ai = kit(call) else { return }
        Task { @MainActor in
            do {
                call.resolve(try await work(ai))
            } catch EnigmaLSAIKit.TextError.off(let reason), EnigmaLSAIKit.PrepareError.off(let reason) {
                call.reject("Not on this device", "OFF", nil, ["reason": reason.rawValue])
            } catch EnigmaLSAIKit.TextError.lowPower {
                call.reject("Low Power Mode", "LOW_POWER")
            } catch {
                call.reject("Failed", "FAILED")
            }
        }
    }

    // MARK: - Capabilities

    @objc public func aiCapability(_ call: CAPPluginCall) {
        guard let ai = kit(call) else { return }
        guard let capability = AIPluginRules.capability(call.getString("capability")) else { return call.reject("No such capability", "BAD_ARGUMENT") }
        DispatchQueue.main.async {
            call.resolve(AIPluginRules.object(ai.capability(capability, language: call.getString("lang"), to: call.getString("to"))))
        }
    }

    @objc public func aiPrepare(_ call: CAPPluginCall) {
        guard let capability = AIPluginRules.capability(call.getString("capability")) else { return call.reject("No such capability", "BAD_ARGUMENT") }
        guard let ai = kit(call) else { return }
        // A download is the person's choice, asked by the phone with its size (never the page's alone)
        DispatchQueue.main.async { [weak self] in
            let state = ai.capability(capability, language: call.getString("lang"), to: call.getString("to"))
            guard state.state == .downloadable, let bytes = state.downloadBytes else { return self?.prepare(call, capability) ?? () }
            let size = AIPluginRules.digits(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file), language: CallStrings.language)
            let alert = UIAlertController(title: nil, message: CallStrings.text("ai.downloadAsk", name: size), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: CallStrings.text("ai.downloadNo"), style: .cancel) { _ in call.reject("Declined", "DECLINED") })
            alert.addAction(UIAlertAction(title: CallStrings.text("ai.downloadYes"), style: .default) { _ in self?.prepare(call, capability) })
            guard let presenter = self?.bridge?.viewController else { return call.reject("Declined", "DECLINED") }
            presenter.present(alert, animated: true)
        }
    }

    private func prepare(_ call: CAPPluginCall, _ capability: AICapability) {
        run(call) { [weak self] ai in
            try await ai.prepare(capability, language: call.getString("lang"), to: call.getString("to")) { progress in
                DispatchQueue.main.async {
                    self?.notifyListeners(AIPluginRules.progressEvent, data: ["capability": capability.rawValue, "progress": progress])
                }
            }
            return AIPluginRules.object(ai.capability(capability, language: call.getString("lang"), to: call.getString("to")))
        }
    }

    @objc public func aiRemove(_ call: CAPPluginCall) {
        guard let ai = kit(call) else { return }
        let capability = AIPluginRules.capability(call.getString("capability"))
        DispatchQueue.main.async {
            ai.remove(capability)
            call.resolve()
        }
    }

    // MARK: - Captions of the page's call

    @objc public func aiCaptionsStart(_ call: CAPPluginCall) {
        guard let ai = kit(call) else { return }
        guard let source = AIPluginRules.source(call.getString("source")), let lang = AILanguage.base(call.getString("lang")) else {
            return call.reject("Invalid arguments", "BAD_ARGUMENT")
        }
        DispatchQueue.main.async { [weak self] in
            do {
                try ai.recogniseForPage(source, language: lang, line: { id, text, final, spokenAt in
                    var line: [String: Any] = ["source": source.rawValue, "id": id, "text": text, "final": final]
                    if let spokenAt { line["spokenAt"] = spokenAt }
                    self?.notifyListeners(AIPluginRules.captionEvent, data: line)
                }, stopped: { reason in
                    self?.notifyListeners(AIPluginRules.stoppedEvent, data: ["source": source.rawValue, "reason": reason])
                })
                call.resolve()
            } catch {
                call.reject("A call of the app is live", "CALL_LIVE")
            }
        }
    }

    @objc public func aiCaptionsAudio(_ call: CAPPluginCall) {
        guard let ai = kit(call) else { return }
        guard let source = AIPluginRules.source(call.getString("source")), let samples = AIPluginRules.samples(base64: call.getString("pcm")) else {
            return call.reject("Invalid audio", "BAD_ARGUMENT")
        }
        // The page's own sessions only: never a call of the app's
        samples.withUnsafeBufferPointer { ai.pageAudio(source, samples: $0, sampleRate: AIPluginRules.audioRate) }
        call.resolve()
    }

    @objc public func aiCaptionsStop(_ call: CAPPluginCall) {
        guard let ai = kit(call) else { return }
        guard let source = AIPluginRules.source(call.getString("source")) else { return call.reject("Invalid source", "BAD_ARGUMENT") }
        DispatchQueue.main.async {
            ai.stopForPage(source)
            call.resolve()
        }
    }

    // MARK: - Text

    @objc public func aiTranslate(_ call: CAPPluginCall) {
        guard let text = call.getString("text"), text.count <= AIPluginRules.maxLineCharacters, let from = call.getString("from") else {
            return call.reject("Invalid arguments", "BAD_ARGUMENT")
        }
        run(call) { ai in
            guard let translated = try await ai.translate(text, from: from, to: call.getString("to")) else { return ["ok": false, "code": "failed"] }
            return ["ok": true, "text": translated]
        }
    }

    @objc public func aiSummarize(_ call: CAPPluginCall) {
        guard let lines = AIPluginRules.lines(call.getArray("lines")?.map { $0 as Any }), let purpose = AIPluginRules.purpose(call.getString("purpose")),
              let kind = AIPluginRules.kind(call.getString("kind")), AIPluginRules.isId(call.getString("id")), let id = call.getString("id") else {
            return call.reject("Invalid arguments", "BAD_ARGUMENT")
        }
        run(call) { [weak self] ai in
            let summary = try await ai.summarize(lines, of: (kind, id), purpose: purpose, language: call.getString("lang"),
                                                 force: call.getBool("force") ?? false) { progress in
                DispatchQueue.main.async {
                    self?.notifyListeners(AIPluginRules.progressEvent, data: ["capability": "summary", "progress": progress])
                }
            }
            return AIPluginRules.plain(summary.json) as? [String: Any] ?? [:]
        }
    }

    @objc public func aiAsk(_ call: CAPPluginCall) {
        guard let lines = AIPluginRules.lines(call.getArray("lines")?.map { $0 as Any }), let question = call.getString("question"),
              !question.isEmpty, question.count <= AIPluginRules.maxQuestion else { return call.reject("Invalid arguments", "BAD_ARGUMENT") }
        run(call) { ai in
            guard let point = try await ai.ask(question, over: lines, language: call.getString("lang")) else { return ["found": false] }
            return AIPluginRules.object(point).merging(["found": true]) { $1 }
        }
    }

    @objc public func aiDraft(_ call: CAPPluginCall) {
        guard let lines = AIPluginRules.lines(call.getArray("lines")?.map { $0 as Any }), let me = call.getString("me"), !me.isEmpty else {
            return call.reject("Invalid arguments", "BAD_ARGUMENT")
        }
        let wish = call.getString("wish").map { String($0.prefix(AIPluginRules.maxWish)) }
        run(call) { ai in
            let text = try await ai.draftReply(over: lines, me: me, wish: wish, language: call.getString("lang"))
            return ["text": text.map { $0 as Any } ?? NSNull()]
        }
    }

    // MARK: - Kept transcripts: the phone's own screen; one given to the page only from a tap there

    @objc public func aiTranscriptsShow(_ call: CAPPluginCall) {
        guard let ai = kit(call) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let presenter = self?.bridge?.viewController else { return call.reject("Not available here", "UNAVAILABLE") }
            let screen = TranscriptsViewController(kit: ai) { [weak self] transcript in
                // The person tapped Open on this one: the page gets this transcript, and no other
                self?.notifyListeners(AIPluginRules.openedEvent, data: AIPluginRules.plain(transcript.json) as? [String: Any] ?? [:])
            }
            presenter.present(UINavigationController(rootViewController: screen), animated: true)
            call.resolve()
        }
    }
}
