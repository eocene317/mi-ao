// Copyright (c) 2026 FanXeon@Poemcoder with Codex
import Foundation

/// 可选的云端识别配置。存在即优先使用云端 ASR，删除该文件即回退本地 whisper。
/// 路径：~/Library/Application Support/mi-ao/asr.json
struct CloudASRConfig: Decodable {
    let api: String?
    let baseURL: String
    let apiKey: String
    let model: String
    let language: String?
    let context: String?
    let replacements: [String: String]?

    static var fileURL: URL {
        FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/mi-ao/asr.json")
    }

    static func load() -> CloudASRConfig? {
        guard let data = try? Data(contentsOf: fileURL),
            let config = try? JSONDecoder().decode(CloudASRConfig.self, from: data),
            !config.apiKey.isEmpty,
            !config.model.isEmpty,
            !config.baseURL.isEmpty
        else { return nil }
        return config
    }

    var usesDashScopeMultimodal: Bool {
        api == "dashscope-multimodal" || model.hasPrefix("fun-asr")
    }
}

enum CloudASR {
    static func transcribe(wavURL: URL, config: CloudASRConfig) throws -> String {
        let audio = try Data(contentsOf: wavURL)
        guard audio.count <= 10 * 1024 * 1024 else {
            throw BridgeError.transcription("云端识别限制 10MB，当前录音过大")
        }
        let dataURI = "data:audio/wav;base64," + audio.base64EncodedString()

        if config.usesDashScopeMultimodal {
            return try transcribeDashScope(
                dataURI: dataURI,
                config: config,
                url: config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    + "/services/aigc/multimodal-generation/generation"
            )
        }

        return try transcribeOpenAICompatible(
            dataURI: dataURI,
            config: config,
            url: config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions"
        )
    }

    /// 阿里云百炼原生多模态接口：fun-asr-flash 系列，中英混说更稳。
    private static func transcribeDashScope(
        dataURI: String,
        config: CloudASRConfig,
        url: String
    ) throws -> String {
        var messages: [[String: Any]] = []
        if let context = config.context, !context.isEmpty {
            messages.append([
                "role": "user",
                "content": [["type": "input_text", "text": String(context.prefix(400))]],
            ])
        }
        messages.append([
            "role": "user",
            "content": [["type": "input_audio", "input_audio": ["data": dataURI]]],
        ])
        let body: [String: Any] = [
            "model": config.model,
            "input": ["messages": messages],
            "parameters": ["format": "wav", "sample_rate": "16000"],
        ]
        let json = try post(body, to: url, apiKey: config.apiKey)

        if let output = json["output"] as? [String: Any],
            let text = output["text"] as? String
        {
            return applyReplacements(text, config)
        }
        if let sentence = json["output"] as? [String: Any],
            let text = sentence["sentence"] as? [String: Any],
            let value = text["text"] as? String
        {
            return applyReplacements(value, config)
        }
        if let message = json["message"] as? String {
            throw BridgeError.transcription("云端识别失败：\(message)")
        }
        throw BridgeError.transcription("云端识别没有返回文本")
    }

    /// OpenAI 兼容接口：qwen3-asr-flash / 其他 chat/completions 风格的 ASR。
    private static func transcribeOpenAICompatible(
        dataURI: String,
        config: CloudASRConfig,
        url: String
    ) throws -> String {
        var messages: [[String: Any]] = []
        if let context = config.context, !context.isEmpty {
            // qwen3-asr-flash 的 system 消息只接受内容数组；纯字符串会返回 400。
            messages.append([
                "role": "system",
                "content": [["type": "text", "text": context]],
            ])
        }
        messages.append([
            "role": "user",
            "content": [["type": "input_audio", "input_audio": ["data": dataURI]]],
        ])

        var asrOptions: [String: Any] = ["enable_itn": true]
        if let language = config.language, !language.isEmpty {
            asrOptions["language"] = language
        }
        let body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "stream": false,
            "asr_options": asrOptions,
        ]
        let json = try post(body, to: url, apiKey: config.apiKey)

        if let error = json["error"] as? [String: Any],
            let message = error["message"] as? String
        {
            throw BridgeError.transcription("云端识别失败：\(message)")
        }
        guard
            let choices = json["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let text = message["content"] as? String
        else {
            throw BridgeError.transcription("云端识别没有返回文本")
        }
        return applyReplacements(text, config)
    }

    private static func post(_ body: [String: Any], to urlString: String, apiKey: String) throws -> [String: Any] {
        guard let url = URL(string: urlString) else {
            throw BridgeError.transcription("云端识别地址无效：\(urlString)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let semaphore = DispatchSemaphore(value: 0)
        var resultData: Data?
        var resultError: Error?
        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                resultError = error
                return
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                resultError = BridgeError.transcription("云端识别失败 HTTP \(http.statusCode)：\(text)")
                return
            }
            resultData = data
        }.resume()
        _ = semaphore.wait(timeout: .now() + 35)

        if let resultError { throw resultError }
        guard let resultData else {
            throw BridgeError.transcription("云端识别超时")
        }
        guard let json = try? JSONSerialization.jsonObject(with: resultData) as? [String: Any] else {
            throw BridgeError.transcription("云端识别返回无法解析")
        }
        return json
    }

    private static func applyReplacements(_ text: String, _ config: CloudASRConfig) -> String {
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let replacements = config.replacements {
            for (from, to) in replacements where !from.isEmpty {
                output = output.replacingOccurrences(of: from, with: to)
            }
        }
        return output
    }
}