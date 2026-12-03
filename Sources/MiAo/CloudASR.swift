// Copyright (c) 2026 FanXeon@Poemcoder with Codex
import Foundation

/// 可选的云端识别配置。存在即优先使用云端 ASR，删除该文件即回退本地 whisper。
/// 路径：~/Library/Application Support/mi-ao/asr.json
struct CloudASRConfig: Decodable {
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
}

enum CloudASR {
    static func transcribe(wavURL: URL, config: CloudASRConfig) throws -> String {
        let audio = try Data(contentsOf: wavURL)
        guard audio.count <= 10 * 1024 * 1024 else {
            throw BridgeError.transcription("云端识别限制 10MB，当前录音过大")
        }
        let dataURI = "data:audio/wav;base64," + audio.base64EncodedString()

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
            "content": [
                [
                    "type": "input_audio",
                    "input_audio": ["data": dataURI],
                ]
            ],
        ])

        var body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "stream": false,
        ]
        var asrOptions: [String: Any] = ["enable_itn": true]
        if let language = config.language, !language.isEmpty {
            asrOptions["language"] = language
        }
        body["asr_options"] = asrOptions

        guard let url = URL(string: config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions")
        else {
            throw BridgeError.transcription("云端识别地址无效：\(config.baseURL)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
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
        guard
            let json = try? JSONSerialization.jsonObject(with: resultData) as? [String: Any]
        else {
            throw BridgeError.transcription("云端识别返回无法解析")
        }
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
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let replacements = config.replacements {
            for (from, to) in replacements where !from.isEmpty {
                output = output.replacingOccurrences(of: from, with: to)
            }
        }
        return output
    }
}