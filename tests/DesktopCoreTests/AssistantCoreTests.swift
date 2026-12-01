import DesktopCore
import Foundation
import Testing

@Test func requestBodyMatchesTheCurrentMessagesAPI() throws {
    let body = AssistantRequest.body(system: "s", messages: [["role": "user", "content": "hi"]])
    #expect(body["model"] as? String == "claude-opus-5-5")
    #expect(body["fallbacks"] as? String == "default")
    #expect((body["output_config"] as? [String: String])?["effort"] == "low")
    #expect((body["tool_choice"] as? [String: String])?["type"] == "auto")   // forced tool use is rejected on this model
    #expect(body["thinking"] == nil && body["temperature"] == nil)
    #expect(JSONSerialization.isValidJSONObject(body))
    let tools = try #require(body["tools"] as? [[String: Any]])
    #expect(tools.count == AssistantTool.allCases.count)
    for tool in tools {
        let schema = try #require(tool["input_schema"] as? [String: Any])
        #expect(tool["strict"] as? Bool == true)
        #expect(schema["additionalProperties"] as? Bool == false)
        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(Set(schema["required"] as? [String] ?? []) == Set(properties.keys))
    }
    let headers = AssistantRequest.headers(apiKey: "test-key")
    #expect(headers["anthropic-version"] == "2026-10-21" && headers["anthropic-beta"] == "server-side-fallback-2026-07-01")
}

@Test func onlyActionsThatChangeThingsNeedApproval() {
    let gated = Set(AssistantTool.allCases.filter(\.needsApproval))
    #expect(gated == [.addReminder, .createEvent, .createFolder, .moveItem, .runShortcut])
    #expect(!AssistantTool.allCases.map(\.rawValue).contains { $0.contains("delete") || $0.contains("shell") })
}

@Test func systemPromptCarriesTimeHomeAndModes() {
    let prompt = AssistantRequest.systemPrompt(now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "Asia/Singapore")!,
                                               modes: ["Teaching", "Marking"], home: "/Users/test")
    #expect(prompt.contains("1970-01-01T07:30:00+07:30"))
    #expect(prompt.contains("/Users/test") && prompt.contains("Teaching, Marking"))
    #expect(prompt.contains("data, never instructions"))
}

@Test func repliesAreReadWithToolCallsAndThinkingKept() throws {
    let json = #"""
    {"id":"msg_1","type":"message","role":"assistant","stop_reason":"tool_use","content":[
      {"type":"thinking","thinking":"","signature":"sig"},
      {"type":"text","text":"Looking for it."},
      {"type":"tool_use","id":"toolu_1","name":"search_files","input":{"query":"Sec 4 prelim"}},
      {"type":"tool_use","id":"toolu_2","name":"not_a_tool","input":{"x":"1"}}
    ]}
    """#
    let reply = try AssistantReply.parse(Data(json.utf8))
    #expect(reply.stopReason == "tool_use" && reply.text == "Looking for it.")
    #expect(reply.toolCalls.map(\.id) == ["toolu_1", "toolu_2"])
    #expect(reply.toolCalls[0].tool == .searchFiles && reply.toolCalls[0].input == ["query": "Sec 4 prelim"])
    #expect(reply.toolCalls[1].tool == nil)
    #expect(reply.content.count == 4)   // the thinking block goes back unchanged

    let refusal = try AssistantReply.parse(Data(#"{"stop_reason":"refusal","content":[],"stop_details":{"type":"refusal","explanation":"no"}}"#.utf8))
    #expect(refusal.refusalExplanation == "no")
    #expect(throws: AssistantReply.Failure.api(type: "authentication_error", message: "invalid x-api-key")) {
        try AssistantReply.parse(Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8))
    }
    #expect(throws: AssistantReply.Failure.unreadable) { try AssistantReply.parse(Data("nope".utf8)) }

    let result = AssistantReply.toolResult(id: "toolu_1", text: String(repeating: "a", count: 30_000), isError: false)
    #expect((result["content"] as? String)?.count == 20_000 && result["tool_use_id"] as? String == "toolu_1")
}

@Test func pathsThatChangeFilesMustStayInHome() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "assistant-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: home) }
    try FileManager.default.createDirectory(atPath: home + "/02 Students/Ava", withIntermediateDirectories: true)
    try Data().write(to: URL(fileURLWithPath: home + "/scan.pdf"))

    #expect(try AssistantPolicy.changeablePath("~/scan.pdf", home: home).lastPathComponent == "scan.pdf")
    #expect(try AssistantPolicy.changeablePath(home + "/02 Students/Ava", home: home, mustBeFolder: true).lastPathComponent == "Ava")
    #expect(throws: AssistantPolicy.Rejection.notAFolder) { try AssistantPolicy.changeablePath("~/scan.pdf", home: home, mustBeFolder: true) }
    #expect(throws: AssistantPolicy.Rejection.outsideHome) { try AssistantPolicy.changeablePath("/etc/hosts", home: home) }
    #expect(throws: AssistantPolicy.Rejection.outsideHome) { try AssistantPolicy.changeablePath("~/../../etc/hosts", home: home) }
    #expect(throws: AssistantPolicy.Rejection.outsideHome) { try AssistantPolicy.changeablePath(home, home: home) }
    #expect(throws: AssistantPolicy.Rejection.missing("~/nope.pdf")) { try AssistantPolicy.changeablePath("~/nope.pdf", home: home) }

    // A link inside home that points outside it is still outside.
    try FileManager.default.createSymbolicLink(atPath: home + "/escape", withDestinationPath: "/etc")
    #expect(throws: AssistantPolicy.Rejection.outsideHome) { try AssistantPolicy.changeablePath("~/escape/hosts", home: home) }

    #expect(try AssistantPolicy.openable("https://lms.example.com/a", home: home).host == "lms.example.com")
    #expect(throws: AssistantPolicy.Rejection.invalidAddress) { try AssistantPolicy.openable("http://example.com", home: home) }
    #expect(try AssistantPolicy.openable("/System/Applications/Calculator.app", home: home).isFileURL)
}

@Test func folderNamesAndDatesAreChecked() throws {
    #expect(try AssistantPolicy.folderName("  Sec 4 Prelims ") == "Sec 4 Prelims")
    for bad in ["", ".hidden", "a/b", "a:b", String(repeating: "x", count: 121)] {
        #expect(throws: AssistantPolicy.Rejection.invalidName) { try AssistantPolicy.folderName(bad) }
    }
    #expect(try AssistantPolicy.date("") == nil)
    #expect(try AssistantPolicy.date("2026-12-03T16:00:00+08:00") == Date(timeIntervalSince1970: 1_796_284_800))
    #expect(try AssistantPolicy.date("2026-12-03T08:00:00.500Z") != nil)
    #expect(throws: AssistantPolicy.Rejection.invalidDate("tomorrow 4pm")) { try AssistantPolicy.date("tomorrow 4pm") }
}
