import AppKit
import Foundation
import PDFKit
import Security

/// Draws pages from its own copy of the PDF (PDFKit documents aren't safe to share across threads).
actor PageRenderer {
    private let document: PDFDocument?
    private var cache: [String: CGImage] = [:]

    init(url: URL) { document = PDFDocument(url: url) }

    func image(page: Int, width: CGFloat) -> CGImage? {
        let key = "\(page)@\(Int(width))"
        if let hit = cache[key] { return hit }
        guard let p = document?.page(at: page) else { return nil }
        let bounds = p.bounds(for: .mediaBox)
        let size = CGSize(width: width, height: width * bounds.height / max(bounds.width, 1))
        let image = p.thumbnail(of: size, for: .mediaBox)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        if cache.count > 300 { cache.removeAll() }
        cache[key] = cg
        return cg
    }

    /// A page at about 200 dpi, for sending to an AI.
    func jpeg(page: Int) -> Data? {
        guard let cg = image(page: page, width: 1700) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}

enum AIProvider: String, CaseIterable, Identifiable, Codable {
    case anthropic, openai, gemini
    var id: String { rawValue }
    var title: String {
        switch self {
        case .anthropic: "Anthropic (Claude)"
        case .openai: "OpenAI (GPT)"
        case .gemini: "Google (Gemini)"
        }
    }
    var defaultModel: String {
        switch self {
        case .anthropic: "claude-opus-5-5"
        case .openai: "gpt-6.3-astra"
        case .gemini: "gemini-2.5-flash"
        }
    }
    var keyHelp: String {
        switch self {
        case .anthropic: "Create a key at platform.claude.com → API keys."
        case .openai: "Create a key at platform.openai.com → API keys."
        case .gemini: "Create a key at aistudio.google.com → Get API key."
        }
    }
}

/// Settings kept in UserDefaults (the API keys themselves are in the Keychain).
struct AISettings {
    var provider: AIProvider
    var model: String

    static var current: AISettings {
        let d = UserDefaults.standard
        let provider = AIProvider(rawValue: d.string(forKey: "aiProvider") ?? "") ?? .anthropic
        let model = d.string(forKey: "aiModel.\(provider.rawValue)").flatMap { $0.isEmpty ? nil : $0 } ?? provider.defaultModel
        return AISettings(provider: provider, model: model)
    }
}

enum Keychain {
    private static let service = "Film Script OCR"

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        delete(account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8)]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

enum AIError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m } else { return nil } }
}

/// Sends one page image to an AI and gets back Fountain for that page.
enum AIPageReader {
    static func prompt(castNames: [String], previousPage: String) -> String {
        var p = """
        This image is one page of a scanned film screenplay. Transcribe it as Fountain screenplay markup.

        Rules:
        - Scene headings on their own line (INT. / EXT. ...). Leave out scene numbers in the margins.
        - Character cues in capitals on their own line. Remove (CONT'D) and similar; keep (V.O.) and (O.S.).
        - Each speech on ONE line: join the lines of a speech or action paragraph with spaces, no line breaks inside.
        - Parentheticals on their own line, in brackets, between the cue and the speech.
        - Transitions such as CUT TO: on their own line.
        - Song lyrics: one line per sung line, each starting with ~.
        - Two characters speaking at the same time side by side: put ^ after the second character's cue.
        - Leave out page numbers, headers and footers, (MORE), CONTINUED, revision marks and watermarks.
        - Separate elements with one blank line.
        - Copy the words exactly as written. Don't correct, summarise or add anything.
        - Reply with the Fountain text only: no commentary and no code fences.
        """
        if !castNames.isEmpty {
            p += "\n\nCharacter names already in this script (use these spellings): " + castNames.joined(separator: ", ")
        }
        if !previousPage.isEmpty {
            p += "\n\nThe previous page ended like this:\n\(previousPage)\n\nIf this page carries on a speech from there, start with that character's cue again."
        }
        return p
    }

    static func read(jpeg: Data, provider: AIProvider, model: String, key: String,
                     castNames: [String], previousPage: String) async throws -> String {
        let text = prompt(castNames: castNames, previousPage: previousPage)
        let b64 = jpeg.base64EncodedString()
        var request: URLRequest
        let body: [String: Any]
        switch provider {
        case .anthropic:
            request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body = [
                "model": model,
                "max_tokens": 16000,
                "output_config": ["effort": "low"],
                "fallbacks": "default",
                "messages": [["role": "user", "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": b64]],
                    ["type": "text", "text": text],
                ]]],
            ]
        case .openai:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
            body = [
                "model": model,
                "max_completion_tokens": 16000,
                "reasoning_effort": "low",
                "messages": [["role": "user", "content": [
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)", "detail": "high"]],
                    ["type": "text", "text": text],
                ]]],
            ]
        case .gemini:
            let name = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(name):generateContent")!)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            body = ["contents": [["parts": [
                ["inline_data": ["mime_type": "image/jpeg", "data": b64]],
                ["text": text],
            ]]]]
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"
            throw AIError.message(message)
        }

        let out: String
        switch provider {
        case .anthropic:
            if json["stop_reason"] as? String == "refusal" { throw AIError.message("The model declined this page.") }
            let blocks = json["content"] as? [[String: Any]] ?? []
            out = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        case .openai:
            let message = (json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any] ?? [:]
            if let refusal = message["refusal"] as? String, !refusal.isEmpty { throw AIError.message("The model declined this page.") }
            out = message["content"] as? String ?? ""
        case .gemini:
            let parts = (((json["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
            out = parts.compactMap { $0["text"] as? String }.joined()
        }
        let cleaned = stripFences(out)
        guard !cleaned.isEmpty else { throw AIError.message("The AI returned no text.") }
        return cleaned
    }

    static func stripFences(_ s: String) -> String {
        var lines = s.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
        if lines.last?.hasPrefix("```") == true { lines.removeLast() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
