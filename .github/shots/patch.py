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
