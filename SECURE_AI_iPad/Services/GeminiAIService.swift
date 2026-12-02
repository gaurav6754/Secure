import Foundation
import UniformTypeIdentifiers

struct AIAttachment: Identifiable, Hashable {
    let id = UUID()
    let fileName: String
    let mimeType: String
    let data: Data
}

/// 100% AI Estimate Generator supporting BOTH Google Gemini (`gemini-2.5-flash`) AND Anthropic Claude (`claude-sonnet-4-5`)
/// Automatically uses API keys synced from your Laptop License Manager (`global_settings`) or entered in Settings.
final class GeminiAIService {
    static let shared = GeminiAIService()
    private init() {}

    func generateEstimate(
        prompt: String,
        attachments: [AIAttachment],
        geminiApiKey: String,
        anthropicApiKey: String = "",
        preferredProvider: String = "gemini",
        existingEstimate: EstimateDocument? = nil
    ) async throws -> EstimateDocument {
        let cleanGemini = geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanClaude = anthropicApiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        let useClaude = (preferredProvider == "claude" && !cleanClaude.isEmpty) || (cleanGemini.isEmpty && !cleanClaude.isEmpty)
        if !useClaude && cleanGemini.isEmpty {
            throw NSError(domain: "GeminiAIService", code: 401, userInfo: [NSLocalizedDescriptionKey: "No Gemini or Claude API key found. Activate your Cloud License to auto-sync keys from your PC License Manager, or paste a key in Settings."])
        }

        let combinedSearchText = prompt + " " + (existingEstimate?.headings.map { $0.text }.joined(separator: " ") ?? "")
        let catalogSummary = buildRelevantCatalogContext(for: combinedSearchText)

        var effectivePrompt = prompt
        if let existing = existingEstimate {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let existingJSON = (try? encoder.encode(existing)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            effectivePrompt = """
            MODIFY THE FOLLOWING EXISTING BIHAR SECURE ESTIMATE ACCORDING TO THE USER'S NEW INSTRUCTION.
            Keep all existing headings, SOR item codes, and measurement rows that the user did NOT ask to remove or change, and apply their requested edits/additions/scaling cleanly.

            CURRENT ESTIMATE JSON:
            \(existingJSON)

            USER MODIFICATION REQUEST:
            \(prompt)
            """
        }

        let systemInstruction = """
        You are SECURE AI, a senior Bihar Gram Panchayat / MGNREGA Civil Engineering Estimation Engine.
        CRITICAL RULES:
        1. Output STRICTLY in ENGLISH only, even if the user prompt is in Hindi, Bhojpuri, Maithili, Bengali, or any Indian language.
        2. Return ONLY valid raw JSON (no markdown fences, no commentary) matching this exact schema:
        {
          "title": "Descriptive English Estimate Title",
          "workCode": "",
          "headings": [
            {
              "text": "HEADING NAME IN CAPS",
              "items": [
                {
                  "code": "54.TM.2.42.A",
                  "description": "Exact SOR item description",
                  "unit": "cum",
                  "rate": 194.4,
                  "measurements": [
                    { "desc": "DRAIN EXCAVATION REACH ONE", "no": "1", "l": "30.480", "b": "0.965", "d": "0.914", "cf": "1.0", "qty": "", "isDeduction": false }
                  ]
                }
              ]
            }
          ],
          "lumpSums": []
        }
        3. Use ONLY real Bihar SECURE Chapter 54 SOR item codes from the catalog provided below (or exact codes from an attached sample PDF / existing estimate).
        4. Make every new estimate LONG, RICH, DETAILED, and TECHNICALLY COMPLETE like a real Bihar MGNREGA sanction-ready Detailed Estimate:
           - Organize into 8 to 14 logical construction-sequence headings (e.g., SITE CLEARANCE, EARTHWORK EXCAVATION, DRESSING AND COMPACTION, LOCAL SAND FILLING, BRICK FLAT SOLING, PLAIN CEMENT CONCRETE BASE, BRICK WORK OR RCC WALLS, RCC COVER SLAB, CENTERING AND SHUTTERING, TMT STEEL REINFORCEMENT, CEMENT PLASTER WITH PUNNING, EARTH BACKFILLING, WORKSITE FACILITIES).
           - Include every legitimate preparatory, structural, shuttering, reinforcement, finishing, curing, backfilling, and worksite facility item (such as 54.1.13 Drinking Water and 54.1.14A MGNREGA Mate) appropriate for the requested structure.
           - Convert all feet/inch inputs accurately into meters (1 ft = 0.3048 m, 1 inch = 0.0254 m) to 3 decimal places, and break long structures into realistic reaches/components (e.g. REACH ONE, REACH TWO, LEFT WALL, RIGHT WALL, BASE SLAB, COVER SLAB) with exact geometric dimensions.
           - Keep all measurement descriptions strictly alphanumeric + spaces only (NO hyphens, NO colons, NO leading digits — always start with a letter so SECURE v2 accepts them without validation popups).
        5. Keep every measurement dimension numeric (no units inside l/b/d/no/cf fields; set cf to "1.0"). Use isDeduction=true for deductions.
        6. IMPORTANT: Always set "lumpSums": [] (empty array) for 100% AI estimates — Lump Sums are handled separately by the engineer on SECURE.

        BIHAR MGNREGA CHAPTER 54 SOR CATALOG:
        \(catalogSummary)
        """

        if useClaude {
            let raw = try await postAnthropic(apiKey: cleanClaude, system: systemInstruction, prompt: effectivePrompt, attachments: attachments)
            var est = try decodeEstimateJSON(raw, sourceName: existingEstimate != nil ? "100% AI Modified (Claude)" : "100% AI (Claude)")
            est.lumpSums = []
            return est
        }

        var parts: [[String: Any]] = [
            ["text": "User Civil Engineering Request:\n\(effectivePrompt)\n\nGenerate the complete, detailed SECURE estimate JSON strictly in English."]
        ]
        for att in attachments {
            parts.append([
                "inline_data": [
                    "mime_type": att.mimeType,
                    "data": att.data.base64EncodedString()
                ]
            ])
        }

        let payload: [String: Any] = [
            "system_instruction": ["parts": [["text": systemInstruction]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": [
                "temperature": 0.25,
                "maxOutputTokens": 16384,
                "responseMimeType": "application/json"
            ]
        ]

        let models = ["gemini-2.5-flash", "gemini-2.0-flash"]
        var lastError: Error = NSError(domain: "GeminiAIService", code: 500, userInfo: [NSLocalizedDescriptionKey: "Gemini request failed."])

        for model in models {
            do {
                let rawJSON = try await postGemini(model: model, apiKey: cleanGemini, payload: payload)
                var est = try decodeEstimateJSON(rawJSON, sourceName: existingEstimate != nil ? "100% AI Modified (\(model))" : "100% AI (\(model))")
                est.lumpSums = []
                return est
            } catch {
                lastError = error
            }
        }

        // Automatic fallback to synced Claude key if Gemini fails
        if !cleanClaude.isEmpty {
            let raw = try await postAnthropic(apiKey: cleanClaude, system: systemInstruction, prompt: effectivePrompt, attachments: attachments)
            var est = try decodeEstimateJSON(raw, sourceName: existingEstimate != nil ? "100% AI Modified (Claude)" : "100% AI (Claude Fallback)")
            est.lumpSums = []
            return est
        }
        throw lastError
    }

    private func postGemini(model: String, apiKey: String, payload: [String: Any]) async throws -> String {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)") else {
            throw NSError(domain: "GeminiAIService", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid Gemini endpoint URL."])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "GeminiAIService", code: 500, userInfo: [NSLocalizedDescriptionKey: "No HTTP response from Gemini."])
        }
        guard (200..<300).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? "Unknown API error"
            throw NSError(domain: "GeminiAIService", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Gemini HTTP \(http.statusCode): \(bodyText.prefix(280))"])
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.compactMap({ $0["text"] as? String }).joined().nilIfEmpty else {
            throw NSError(domain: "GeminiAIService", code: 502, userInfo: [NSLocalizedDescriptionKey: "Gemini returned an empty response."])
        }
        return text
    }

    private func postAnthropic(apiKey: String, system: String, prompt: String, attachments: [AIAttachment]) async throws -> String {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFableAI = trimmedKey.lowercased().hasPrefix("sk-ant-fai-")
        let baseURLString = isFableAI
            ? "https://api.fableaiapi.com"
            : "https://api.anthropic.com"
        guard let url = URL(string: "\(baseURLString)/v1/messages") else {
            throw NSError(domain: "GeminiAIService", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid Claude endpoint URL."])
        }

        // Auto-discover the exact models allowed for this key via GET /v1/models (essential for restricted FableAI keys like "Fable 5.2"!)
        var discoveredModels: [String] = []
        if let modelsURL = URL(string: "\(baseURLString)/v1/models") {
            var mReq = URLRequest(url: modelsURL)
            mReq.httpMethod = "GET"
            mReq.timeoutInterval = 8
            mReq.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            if isFableAI {
                mReq.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            mReq.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if let (mData, mResp) = try? await URLSession.shared.data(for: mReq),
               let mHttp = mResp as? HTTPURLResponse,
               (200..<300).contains(mHttp.statusCode),
               let mJson = try? JSONSerialization.jsonObject(with: mData) as? [String: Any],
               let list = mJson["data"] as? [[String: Any]] {
                let ids = list.compactMap { ($0["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let preferred = ids.filter { $0.lowercased().contains("sonnet") || $0.lowercased().contains("fable") }
                let rest = ids.filter { !preferred.contains($0) }
                discoveredModels = preferred + rest
            }
        }

        var contentBlocks: [[String: Any]] = []
        for att in attachments {
            if att.mimeType == "application/pdf" {
                contentBlocks.append([
                    "type": "document",
                    "source": ["type": "base64", "media_type": "application/pdf", "data": att.data.base64EncodedString()]
                ])
            } else if att.mimeType.hasPrefix("image/") {
                contentBlocks.append([
                    "type": "image",
                    "source": ["type": "base64", "media_type": att.mimeType, "data": att.data.base64EncodedString()]
                ])
            }
        }
        contentBlocks.append(["type": "text", "text": "User Civil Engineering Request:\n\(prompt)\n\nReturn ONLY raw JSON strictly in English."])

        let fallbackModels = [
            "fable-5-2",
            "fable-5.2",
            "claude-fable-5-2",
            "claude-sonnet-4-6",
            "claude-opus-4-6",
            "claude-sonnet-4-5",
            "claude-sonnet-4-5-20250929",
            "claude-sonnet-4-20250514",
            "claude-3-7-sonnet-20250219"
        ]
        var candidateModels: [String] = []
        for m in (discoveredModels + fallbackModels) {
            if !candidateModels.contains(m) {
                candidateModels.append(m)
            }
        }
        var lastError = "Claude API request failed."

        for model in candidateModels {
            let body: [String: Any] = [
                "model": model,
                "max_tokens": 16384,
                "system": system,
                "messages": [["role": "user", "content": contentBlocks]]
            ]

            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 120
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            if isFableAI {
                req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                lastError = "No HTTP response from Claude endpoint."
                continue
            }
            if (200..<300).contains(http.statusCode) {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let content = json["content"] as? [[String: Any]],
                      let text = content.compactMap({ $0["text"] as? String }).joined().nilIfEmpty else {
                    throw NSError(domain: "GeminiAIService", code: 502, userInfo: [NSLocalizedDescriptionKey: "Claude returned an empty response."])
                }
                return text
            }
            let bodyText = String(data: data, encoding: .utf8) ?? "Anthropic error"
            lastError = "Claude API error (\(http.statusCode)): \(bodyText.prefix(240))"
            let low = bodyText.lowercased()
            // Retry next model on 403 model-permission restriction, 404, or model-not-found errors
            if http.statusCode == 403 || http.statusCode == 404 || low.contains("model") || low.contains("not allowed") {
                continue
            }
            break
        }
        throw NSError(domain: "GeminiAIService", code: 500, userInfo: [NSLocalizedDescriptionKey: lastError])
    }

    private func decodeEstimateJSON(_ rawText: String, sourceName: String) throws -> EstimateDocument {
        var cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned.replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            cleaned = cleaned.replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
        }
        if let firstBrace = cleaned.firstIndex(of: "{"), let lastBrace = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }
        guard let data = cleaned.data(using: .utf8) else {
            throw NSError(domain: "GeminiAIService", code: 503, userInfo: [NSLocalizedDescriptionKey: "Failed to encode AI JSON output."])
        }

        struct RawEst: Codable {
            let title: String?
            let workCode: String?
            let headings: [EstimateHeading]?
            let lumpSums: [LumpSumItem]?
        }

        let decoded = try JSONDecoder().decode(RawEst.self, from: data)
        var est = EstimateDocument(
            title: decoded.title ?? "AI Generated Estimate",
            workCode: decoded.workCode ?? "",
            sourceName: sourceName,
            headings: decoded.headings ?? [],
            lumpSums: decoded.lumpSums ?? []
        )

        let map = PDFEstimateParser.shared.catalogByCode
        for hi in est.headings.indices {
            for ii in est.headings[hi].items.indices {
                let code = est.headings[hi].items[ii].code.uppercased()
                if let match = map[code] {
                    if est.headings[hi].items[ii].rate <= 0 { est.headings[hi].items[ii].rate = match.rate }
                    if est.headings[hi].items[ii].unit.isEmpty { est.headings[hi].items[ii].unit = match.unit }
                }
            }
        }
        return est
    }

    private func buildRelevantCatalogContext(for prompt: String) -> String {
        let all = PDFEstimateParser.shared.catalogList
        guard !all.isEmpty else { return "(Catalog not bundled)" }
        let words = Set(prompt.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 3 })

        let coreCodes: Set<String> = [
            "54.2.32", "54.TM.2.42.A", "54.TM.2.43C", "54.2.8.1", "54.1.1A", "54.23.7",
            "54.2.28", "54.2.26", "54.11.72A", "54.11.72", "54.11.73", "54.16.7.1",
            "54.4.1.3", "54.4.3.1", "54.6.1.12A", "54.6.3A", "54.6.18.4A", "54.6.19A",
            "54.5.1.3", "54.5.2.3", "54.5.3", "54.5.9.1", "54.5.9.2", "54.5.9.4", "54.5.9.6",
            "54.5.22.7A", "54.5.22.7B", "54.5.22.7C", "54.5.22.7", "54.13.11.4", "54.13.17.2",
            "54.1.13", "54.1.14A"
        ]
        let scored = all.map { item -> (SORCatalogItem, Int) in
            let hay = "\(item.code) \(item.description) \(item.section)".lowercased()
            var score = coreCodes.contains(item.code.uppercased()) ? 5 : 0
            for w in words where hay.contains(w) { score += 2 }
            if item.code.hasPrefix("54.") { score += 1 }
            return (item, score)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(140)

        return scored.map { item, _ in
            "\(item.code) | \(item.unit) | ₹\(item.rate) | \(item.description.prefix(120))"
        }.joined(separator: "\n")
    }
}

private extension String {
    var nilIfEmpty: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
