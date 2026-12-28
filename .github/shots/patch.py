"""This build only: launch options that open the Toolbox hub on a given day, on Month, or scrolled down."""
from pathlib import Path

def sub(path, old, new):
    p = Path(path); s = p.read_text(encoding="utf-8")
    assert s.count(old) == 1, (path, s.count(old), old)
    p.write_text(s.replace(old, new), encoding="utf-8")

D = "UserDefaults.standard"
sub("StrandiOS/Toolbox/TBWidgetLink.swift", "    var homeRequested = false\n", f'    var homeRequested = {D}.bool(forKey: "shot.hub")\n')
sub("StrandiOS/Toolbox/TBToolboxHub.swift", "    @State private var span: TBHubSpan = .week\n",
    f'    @State private var span: TBHubSpan = {D}.bool(forKey: "shot.month") ? .month : .week\n')
sub("StrandiOS/Toolbox/TBToolboxHub.swift", "    @State private var picked: String?\n",
    f'    @State private var picked: String? = {D}.string(forKey: "shot.day")\n')
sub("Strand/Screens/ScreenScaffold.swift", "        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)\n",
    "        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)\n"
    f'        .defaultScrollAnchor({D}.bool(forKey: "shot.bottom") ? .bottom : .top)\n')

sub("StrandiOS/App/RootTabView.swift", "    @State private var selectedTab: Int = 0\n", f'    @State private var selectedTab: Int = {D}.integer(forKey: "shot.tab")\n')
sub("StrandiOS/App/RootTabView.swift", "        .task {\n            await repo.refresh()\n",
    "        .task {\n            await repo.refresh()\n"
    f'            if {D}.bool(forKey: "shot.body") {{ openToolbox(.body) }}\n            if {D}.bool(forKey: "shot.food") {{ openToolbox(.food) }}\n')
sub("Strand/AI/AICoach.swift", "    var isConfigured: Bool { provider == .custom ? customConnected : hasKey }", f'    var isConfigured: Bool {{ {D}.integer(forKey: "shot.tab") == 3 || (provider == .custom ? customConnected : hasKey) }}')
sub("Strand/AI/AICoach.swift", "    func loadPersistedMessagesIfNeeded() async {\n", "    func loadPersistedMessagesIfNeeded() async {\n"
    f'        if {D}.bool(forKey: "shot.chat") {{ didLoadPersistedMessages = true; messages = [ChatMessage(role: .user, text: "Can you balance my week? I have trained 4 days already."), ChatMessage(role: .assistant, text: "You are at **-920** of -1,400 kcal with tonight and Sunday left. Eating a little more today still gets you there, and Push will feel better for it.\\n\\n- Protein is on track\\n- Sleep was short on Tuesday")]; return }}\n')
sub("Strand/Liquid/LiquidTodayView.swift", "        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)\n",
    f'        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)\n        .defaultScrollAnchor({D}.bool(forKey: "shot.bottom") ? .bottom : .top)\n')
sub("Strand/Liquid/LiquidCore.swift", "    private(set) var lean: Double = 0\n", f'    private(set) var lean: Double = {D}.double(forKey: "shot.lean")\n')
