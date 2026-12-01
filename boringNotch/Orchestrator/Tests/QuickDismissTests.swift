import Foundation

/// Deploy banner × : the POST, the optimistic hide and the restore on failure. Synthetic data only.
func runQuickDismissTests() {
    func dep(_ project: String, _ state: String) -> Deploy {
        try! JSONDecoder().decode(Deploy.self, from: Data(#"{"project":"\#(project)","state":"\#(state)","sha":"abc"}"#.utf8))
    }
    let b = URL(string: "http://127.0.0.1:1")!
    let r = OrchestratorPost.dismissDeploy("app").request(base: b)!
    precondition(r.url!.path == "/api/deploys/dismiss" && r.httpMethod == "POST" && r.value(forHTTPHeaderField: "x-orch") == "1")
    precondition(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
    precondition(try! JSONDecoder().decode([String: String].self, from: r.httpBody!) == ["project": "app"])
    precondition(OrchestratorPost.dismissDeploy("").request(base: b) == nil)

    // Every state gets the control's effect: the project is hidden from polls/SSE while the POST is out.
    let all = ["live", "failed", "unknown", "building"].map { dep($0, $0) }
    for d in all { precondition(deploysHiding(all, hidden: [d.project]).map(\.project) == all.map(\.project).filter { $0 != d.project }) }
    precondition(deploysHiding(all, hidden: []) == all)
    // Failure: it comes back, once, unless serve already re-sent it.
    precondition(deploysRestoring(all[0], into: []) == [all[0]])
    precondition(deploysRestoring(all[0], into: all) == all)
}

/// ORCH_DISMISS_MOCK=1 vs Tests/dismiss-mock.py on 47999: 200 for project "ok", 500 otherwise, 400 without x-orch.
func runQuickDismissMock() async {
    let b = URL(string: "http://127.0.0.1:47999")!
    let ses = URLSession(configuration: .ephemeral)
    var code = try! await sendOrchestratorPost(.dismissDeploy("ok"), base: b, session: ses)
    precondition(code == 200)
    code = try! await sendOrchestratorPost(.dismissDeploy("bad"), base: b, session: ses)
    precondition(code == 500)
    var bare = OrchestratorPost.dismissDeploy("ok").request(base: b)!
    bare.setValue(nil, forHTTPHeaderField: "x-orch")
    let (_, resp) = try! await ses.data(for: bare)
    precondition((resp as! HTTPURLResponse).statusCode == 400)
}
