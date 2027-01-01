import Foundation

@main enum ProgramStatusTests {
    static func main() {
        func parse(_ raw: String) -> ProgramStatus? { ProgramStatus.parse(Array(raw.utf8)[...]) }
        let report = parse("state=blocked:app=claude-code:kind=question:progress=40:msg=SGk=:title=YeKArmI")
        precondition(report?.label == "Has a question" && report?.application == "Claude Code")
        precondition(report?.progress == 40 && report?.message == "Hi" && report?.title == "ab")
        precondition(parse("state=idle:state=done:unknown=foo:kind=auth:progress=1") == .init(state: .done))
        precondition(parse("state=error:id=child/run") == nil)
        precondition(parse("state=done:app=codex:app=no@name")?.application == "Codex")
        precondition(parse("state=working:progress=101")?.progress == nil)
        for bad in ["state=other", "state=error;garbage", "state=done:msg=AA==", "state=done:title=Zw===",
                    "state=done:msg=YQ==A", "state=done:title=/w==", "state=idle:app=a/b",
                    "state=working:app=" + String(repeating: "a", count: 33),
                    "state=done:msg=" + String(repeating: "a", count: 4100)] {
            precondition(parse(bad) == nil)
        }
        precondition(ProgramStatus.progressReport("4;2;30")?.state == .error)
        precondition(ProgramStatus.progressReport("4;1;90")?.progress == 90)
        precondition(ProgramStatus.progressReport("notify;test") == nil)
        precondition(ProgramStatus.infer("OpenAI Codex\nWould you like to run the following command?",
                                         title: "", hint: nil, prior: .working)?.kind == "permission")
        precondition(ProgramStatus.infer("esc to interrupt", title: "", hint: nil, prior: nil) == nil)
        precondition(ProgramStatus.infer("? for shortcuts", title: "Claude Code", hint: nil, prior: .working)?.state == .done)
        print("PASS: OSC 7501 fields, safety limits, progress reports and agent fallback")
    }
}
