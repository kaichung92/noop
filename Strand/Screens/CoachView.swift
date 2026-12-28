import SwiftUI
import MarkdownUI
import StrandDesign

/// Coach, the one feature in NOOP that talks to the network.
///
/// It is strictly opt-in and bring-your-own-key: the user pastes their own OpenAI
/// or Anthropic API key (stored in the macOS Keychain by `AICoachEngine`), and only
/// a compact text summary of their metrics plus their question ever leaves the Mac.
/// Nothing is sent until a key is saved and a question asked.
///
/// This screen compiles against `AICoachEngine`'s public API (the macos-core agent's
/// contract): `hasKey`, `provider` / `provider.modelOptions`, `model`, `messages`,
/// `sending`, `errorText`, `setKey(_:)`, `clearKey()`, and `send(_:)`.
struct CoachView: View {
    @EnvironmentObject var coach: AICoachEngine
    /// K8: used by "Save to Journal" — saves the coach advice as a journal entry with the text
    /// in the notes field, so it appears alongside other journal entries in Insights.
    @EnvironmentObject var repo: Repository

    /// Draft text in the composer (the question being typed). Held in a plain `@State` reference that
    /// this view does NOT observe: only `CoachComposerBar` (and the token estimate) watch it, so a
    /// keystroke redraws the composer alone instead of the whole screen (transcript Markdown, action
    /// cards and the data-derived suggestions were all being rebuilt per key). Persistence (K15) lives
    /// in `CoachComposerDraft`.
    @State private var composerDraft = CoachComposerDraft()
    /// Pending key text in the setup card (never persisted here, handed to `setKey`).
    @State private var keyDraft: String = ""
    /// The replacement key, typed into the editor a rejection or Update key opens. Separate from
    /// `keyDraft` so the
    /// setup card's own field is untouched, and cleared on save so a secret does not sit in view state
    /// after it has been stored. Twin of the Kotlin `keyFix`.
    @State private var keyFix: String = ""
    @State private var showKeyEditor = false
    /// Whether the model selector is in free-text "Custom…" mode.
    @State private var customModel: Bool = false
    /// The id typed in the "Custom…" field.
    @State private var customModelDraft: String = ""
    #if os(iOS)
    /// iPhone (fork): the message box is a UIKit text view, which SwiftUI focus can't drive, so focus is
    /// plain state the text view follows and reports back to.
    @State private var composerFocused = false
    /// Set where Coach shows full screen, with no tab bar: closes it.
    @Environment(\.tbCloseCoach) private var closeCoach
    #else
    @FocusState private var composerFocused: Bool
    #endif

    /// K2: confirmation gate for the destructive "Clear conversation" toolbar action.
    @State private var showClearConfirm = false
    /// #2243: the coach settings, presented as a sheet. See `CoachSettingsView` for why a sheet
    /// rather than a push.
    @State private var showSettings = false

    /// Sentinel tag for the "Custom…" entry in the model Picker.
    private let customModelTag = "__custom__"

    /// Contextual suggestion chips, derived from today's bands by `AICoachEngine.suggestions`
    /// (→ `CoachSuggestions`). Falls back to a stable generic set when there is no data. Recomputed
    /// on each body evaluation so a fresh sync immediately updates the chips.
    private var suggestions: [String] {
        var out = CoachContextExtras.suggestions() + coach.suggestions
        var seen = Set<String>()
        out = out.filter { seen.insert($0).inserted }
        return out
    }

    /// Follow-ups after a reply. Fork: the questions the reply itself suggests come first. On iOS the
    /// rest of the row is the same data-driven questions shown before a conversation, in place of the
    /// fixed list; macOS, whose replies carry no suggestions, keeps the fixed list.
    private var followUps: [String] {
        var own: [String] = []
        if let last = coach.messages.last, last.role == .assistant {
            own = Array(CoachActionText.split(last.text).followUps.prefix(4))
        }
        #if os(iOS)
        let rest = suggestions
        #else
        let rest = AICoachEngine.followUpSuggestions + CoachContextExtras.followUps()
        #endif
        var seen = Set<String>()
        return (own + rest).filter { seen.insert($0.lowercased()).inserted }
    }

    #if os(iOS)
    /// iPhone (fork): no subtitle, so the conversation gets the room.
    private static let subtitleText: LocalizedStringKey? = nil
    #else
    private static let subtitleText: LocalizedStringKey? =
        "Ask about your charge, effort, rest and workouts, grounded in your own numbers."
    #endif

    /// iPhone (fork): once connected, Coach is a fixed chat screen like a messaging app. The page itself
    /// does not scroll; only the conversation does, and the suggestions and the composer stay pinned at
    /// the bottom, riding up with the keyboard. Setup, and macOS, keep the scrolling scaffold.
    @ViewBuilder
    private var screen: some View {
        #if os(iOS)
        if coach.isConfigured {
            chatScreen
        } else {
            scaffold
        }
        #else
        scaffold
        #endif
    }

    #if os(iOS)
    private var chatScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            chatHeader
            transcript
                .frame(maxHeight: .infinity)
            if let error = coach.errorText, !error.isEmpty {
                errorBanner(error)
            }
            if coach.keyRejected || showKeyEditor { keyRepairPanel }
            if showFollowUpChips {
                followUpChips
            } else if !emptySuggestionsInCard {
                suggestionChips
            }
            composer
        }
        .padding(.horizontal, NoopMetrics.screenHPadding)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                StrandPalette.surfaceBase
                liquidScaffoldSky()
            }
            .ignoresSafeArea()
        }
        .onAppear { if closeCoach != nil { TBTabBarVisibility.shared.hide("coach") } }
        .onDisappear { TBTabBarVisibility.shared.show("coach") }
    }

    /// Coach's name on the left; everything about the connection behind •••, and the way out, on the right.
    private var chatHeader: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                TBCoachOrb(size: 30)
                Text("Coach").font(.system(size: 17, weight: .semibold)).foregroundStyle(StrandPalette.textPrimary)
            }
            .padding(.leading, 7)
            .padding(.trailing, 16)
            .frame(height: 44)
            .background(StrandPalette.surfaceOverlay.opacity(0.8), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            connectionMenu
            if let closeCoach {
                Button {
                    composerFocused = false
                    closeCoach()
                } label: {
                    headerCircle("xmark")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Coach")
            }
        }
    }

    private func headerCircle(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(StrandPalette.textPrimary)
            .frame(width: 44, height: 44)
            .background(StrandPalette.surfaceOverlay.opacity(0.8), in: Circle())
            .contentShape(Circle())
    }
    #endif

    private var scaffold: some View {
        ScreenScaffold(title: "Coach",
                       subtitle: Self.subtitleText,
                       // Liquid finish: the same full-bleed day-of-sky backdrop Today + the other liquid
                       // tabs carry, so Coach sits in one atmosphere. Static + non-interactive; the frosted
                       // message/setup cards below sit on the opaque canvas and stay legible.
                       topBackground: liquidScaffoldSky()) {
            if coach.isConfigured {
                connectedHeader
                transcript
                if let error = coach.errorText, !error.isEmpty {
                    errorBanner(error)
                }
                if coach.keyRejected || showKeyEditor { keyRepairPanel }
                // K7: show follow-up chips after each assistant reply (when the transcript is
                // non-empty and the last message is from the assistant and not mid-send);
                // otherwise show the initial contextual chips.
                if showFollowUpChips {
                    followUpChips
                } else if !emptySuggestionsInCard {
                    suggestionChips
                }
                composer
                // K12: show a rough token estimate when the draft is non-empty.
                CoachTokenEstimate(draft: composerDraft)
                #if os(macOS)
                privacyFootnote
                #endif
            } else {
                setupCard
            }
        }
    }

    var body: some View {
        screen
        // macOS only. On iOS these actions live in `connectionMenu` instead, because this bar is hidden for
        // a primary tab root and VISIBLE in the pillar sheet, so leaving them here would render nothing
        // on the Coach tab and a duplicate of the menu in the sheet. One control per platform, reachable
        // in both of iOS's presentations. The `#if` sits on the CHAIN rather than inside the builder:
        // `ToolbarContentBuilder` is not relied on to accept an empty body, and the one other
        // conditional toolbar here (CoupledView) always yields an item on both platforms. (#2206)
        #if os(macOS)
        .toolbar {
            if coach.isConfigured {
                ToolbarItem {
                    Button {
                        toggleKeyEditor()
                    } label: {
                        Label("Update key", systemImage: "key.fill")
                    }
                }
                // K2: wipe the persisted + in-memory conversation. Confirmed, since it's destructive.
                ToolbarItem {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("Clear conversation", systemImage: "trash")
                    }
                    .help("Clear the saved conversation")
                    .accessibilityLabel("Clear conversation")
                    .disabled(coach.messages.isEmpty)
                }
                ToolbarItem {
                    Button(role: .destructive) {
                        coach.disconnect()
                        keyDraft = ""
                    } label: {
                        Label("Disconnect", systemImage: "gearshape")
                    }
                    .help("Forget the saved key and disconnect")
                    .accessibilityLabel("Disconnect provider")
                }
            }
        }
        #endif
        // #2243: coach settings. `repo` rides along because the scaffold's environment is not
        // inherited by a sheet's own view tree.
        .sheet(isPresented: $showSettings) {
            CoachSettingsView()
                .environmentObject(coach)
                .environmentObject(repo)
        }
        .confirmationDialog(
            "Clear conversation?",
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear", role: .destructive) { coach.clearConversation() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the saved conversation from this device. Coach history is your own notes, not medical advice.")
        }
        // K2 + K5 ordering matters and every step gates on an EMPTY transcript, so this is ONE `.task`
        // running sequentially (separate `.task`s can interleave at their await points on the same
        // actor): restore whatever the prior launch persisted, THEN surface a brief the scheduled
        // notification already generated (if any), THEN the interactive first-open brief — so
        // `startBriefIfNeeded` only ever runs over the network when BOTH of the above left the
        // transcript genuinely empty.
        .task {
            await coach.loadPersistedMessagesIfNeeded()
            coach.retireStaleConversationIfNeeded()
            // Gated on the transcript BEFORE consuming. `consumeStoredBrief()` clears the unconsumed
            // flag, and `surfaceScheduledBrief` then drops the text if a transcript exists, so a brief
            // that arrived on a day with a conversation already open was consumed and thrown away, gone
            // for good. Android checked first and so only ever failed to SHOW it (#2087).
            if coach.messages.isEmpty, let stored = CoachBriefScheduler.consumeStoredBrief() {
                coach.surfaceScheduledBrief(stored)
            }
            CoachBriefScheduler.activateIfEnabled { await coach.generateBrief() }
            await coach.startBriefIfNeeded()
        }
        // #1862: a question handed over by the Today launcher sheet. Cleared BEFORE sending so a view
        // rebuild mid-flight cannot send it twice, and gated on `isConfigured` so an unconfigured handoff
        // (which the launcher does not produce, but a future caller might) degrades to showing setup
        // rather than a failed request.
        .task(id: coach.pendingPrompt) {
            guard let prompt = coach.pendingPrompt, !prompt.isEmpty else { return }
            coach.pendingPrompt = nil
            guard coach.isConfigured else { return }
            await coach.send(prompt)
        }
        // K14: haptic feedback when a reply arrives (sending goes true → false).
        .onChangeCompat(of: coach.sending) { isSending in
            if !isSending && !coach.messages.isEmpty {
                triggerReplyHaptic()
            }
        }
        // A consent toggle AFTER the initial load re-checks the brief (the original `.task(id:)`
        // behaviour); the guard inside `startBriefIfNeeded` (messages.isEmpty) keeps this a no-op once
        // a conversation exists.
        .onChangeCompat(of: coach.dataConsent) { _ in
            Task { await coach.startBriefIfNeeded() }
        }
    }

    // MARK: - Setup (no key yet)

    private var setupCard: some View {
        StrandCard(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(StrandPalette.accent)
                        .accessibilityHidden(true)
                    Text("Connect a provider")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                }

                Text("Coach uses your own API key. Pick a provider, paste a key, and choose a model. Your key is stored securely in the Keychain and never leaves \(Platform.deviceNounPhrase) except as the request you make.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Provider
                VStack(alignment: .leading, spacing: 6) {
                    Text("Provider").strandOverline()
                    Picker("Provider", selection: $coach.provider) {
                        ForEach(AIProvider.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Provider")
                }

                // Server URL (Custom / local LLM only)
                if coach.provider == .custom {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Server URL").strandOverline()
                        TextField("http://localhost:11434/v1", text: $coach.customBaseURL)
                            .textFieldStyle(.plain)
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                            .disableAutocorrection(true)
                            .accessibilityLabel("Server URL")
                        Text("Any OpenAI-compatible server: Ollama, LM Studio, llama.cpp, or your own gateway. Stays on your network; nothing leaves \(Platform.deviceNounPhrase).")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Key header").strandOverline()
                        Picker("Key header", selection: $coach.customAuthHeader) {
                            ForEach(CustomAIAuthHeader.allCases) { header in
                                Text(header.displayName).tag(header)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .accessibilityLabel("Key header")
                        Text("Use Bearer for most local servers; use x-api-key for gateways that require the key in that header.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Model
                modelSelector

                // Key
                VStack(alignment: .leading, spacing: 6) {
                    Text(coach.provider == .custom ? "API key (optional)" : "API key").strandOverline()
                    SecureField(coach.provider == .custom
                                ? "Only if your server requires one"
                                : "Paste your \(coach.provider.displayName) API key", text: $keyDraft)
                        .textFieldStyle(.plain)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                        .onSubmit { coach.provider == .custom ? connectCustom() : saveKey() }
                        .accessibilityLabel("API key")
                }

                HStack {
                    if coach.provider == .custom {
                        NoopButton("Connect", systemImage: "link", kind: .primary, action: connectCustom)
                            .disabled(coach.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        NoopButton("Save key", systemImage: "key.fill", kind: .primary, action: saveKey)
                            .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Spacer()
                }

                // Whatever the last attempt from THIS card ran into. The setup card had no error line
                // at all, so every way it can fail before a key is committed failed silently: a Refresh
                // the provider turned away, a Connect to a server that wants auth. The wearer saw a
                // button do nothing. No repair affordance beside it, unlike the chat: the key field is
                // already on screen, which is the whole point of the card.
                if let error = coach.errorText, !error.isEmpty {
                    errorBanner(error)
                }

                Divider().overlay(StrandPalette.hairline)
                privacyFootnote
            }
        }
    }

    /// Model selector: a Picker over `coach.availableModels` with a free-text "Custom…" path and a
    /// "Refresh models" button that fetches the provider's live list.
    private var modelSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Model").strandOverline()
                Spacer()
                Button {
                    Task { await coach.refreshModels() }
                } label: {
                    Label("Refresh models", systemImage: "arrow.clockwise")
                        .font(StrandFont.footnote)
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.plain)
                .foregroundStyle(StrandPalette.accent)
                .disabled(!coach.hasKey)
                .help("Fetch the available models from \(coach.provider.displayName) using your saved key")
                .accessibilityLabel("Refresh models from provider")
            }

            Picker("Model", selection: modelPickerSelection) {
                ForEach(coach.availableModels, id: \.self) { m in
                    Text(m).tag(m)
                }
                Divider()
                Text("Custom…").tag(customModelTag)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .accessibilityLabel("Model")

            if customModel {
                HStack(spacing: 8) {
                    TextField("Enter a model id", text: $customModelDraft)
                        .textFieldStyle(.plain)
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                        .onSubmit(applyCustomModel)
                        .accessibilityLabel("Custom model id")

                    Button("Use", action: applyCustomModel)
                        .buttonStyle(NoopButtonStyle(.secondary))
                        .disabled(customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Use custom model")
                }
            }
        }
    }

    /// Bridges the model Picker to `coach.model`, with a "Custom…" sentinel that opens the free-text
    /// field instead of selecting a real id.
    private var modelPickerSelection: Binding<String> {
        Binding(
            get: { customModel ? customModelTag : coach.model },
            set: { newValue in
                if newValue == customModelTag {
                    customModel = true
                    if customModelDraft.isEmpty { customModelDraft = coach.model }
                } else {
                    customModel = false
                    coach.model = newValue
                }
            }
        )
    }

    private func applyCustomModel() {
        let trimmed = customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coach.setCustomModel(trimmed)
        customModel = false
    }

    // MARK: - Connected state

    private var connectedHeader: some View {
        HStack(spacing: 10) {
            StatePill("\(coach.provider.displayName) · \(coach.model)", tone: .accent, showsDot: true)
            Spacer()
            if coach.sending {
                StatePill("Thinking", tone: .accent, pulsing: true)
            }
            // #2243: the way through to what used to be stacked under this header.
            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Coach settings"))
            #if os(iOS)
            connectionMenu
            #endif
        }
    }

    #if os(iOS)
    /// #2206: the same connection actions the toolbar above carries, drawn where iPhone can reach them.
    ///
    /// `RootTabView.tab(...)` wraps every primary tab root in a NavigationStack and applies
    /// `.toolbar(.hidden, for: .navigationBar)`, because each screen draws its own in-content header.
    /// So Clear conversation and Disconnect were being placed into a bar this platform never shows, and
    /// rendered nowhere. At the time, Disconnect was the only route back to the setup card: `isConfigured`
    /// gates that card away the moment a key is saved. The
    /// result was a key that could be set once and then never changed, with reinstalling the app the
    /// only way out, which on an offline-first app costs the wearer their entire history.
    ///
    /// macOS keeps the toolbar and does not get this, so its behaviour is untouched. On iOS the toolbar
    /// route is withdrawn rather than kept alongside: CoachView is presented twice on this platform, as
    /// a primary tab whose bar is hidden and as a pillar sheet whose bar is NOT (it draws a Done button
    /// and only hides the bar's background). Keeping both would render nothing on the tab and two of
    /// everything in the sheet. One control, reachable in both presentations.
    ///
    /// A menu rather than a bare button because it needs two taps to reach a destructive action,
    /// matching the protection the toolbar's separation gives, and because both actions belong to the
    /// same connection.
    ///
    /// Worth knowing before changing `disconnect()`: neither `hasKey` nor `isConfigured` is published,
    /// since `hasKey` reads the Keychain on each evaluation. The setup card reappears because
    /// `disconnect()` ALSO assigns the published `messages`, which is what re-evaluates the body. A
    /// future disconnect that stopped clearing the transcript would clear the key and leave this screen
    /// showing a chat for a connection that no longer exists. macOS has depended on the same coupling
    /// since its toolbar button existed, so this is a latent edge being written down, not a new one.
    private var connectionMenu: some View {
        Menu {
            Button {
                showSettings = true
            } label: {
                Label("Coach settings", systemImage: "slider.horizontal.3")
            }
            Button {
                toggleKeyEditor()
            } label: {
                Label("Update key", systemImage: "key.fill")
            }
            Button {
                showClearConfirm = true
            } label: {
                Label("Clear conversation", systemImage: "trash")
            }
            .disabled(coach.messages.isEmpty)
            Button(role: .destructive) {
                coach.disconnect()
                keyDraft = ""
            } label: {
                Label("Disconnect", systemImage: "gearshape")
            }
        } label: {
            headerCircle("ellipsis")
        }
        .accessibilityLabel("Connection")
    }
    #endif

    #if os(iOS)
    /// iPhone (fork): the conversation takes every point the chat screen leaves it, straight on the page. A
    /// short one sits at the bottom by the composer; a long one scrolls.
    private var transcript: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if coach.messages.isEmpty {
                            emptyTranscript
                        } else {
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(coach.messages) { message in
                                    bubble(message).id(message.id)
                                }
                                if coach.sending {
                                    typingIndicator.id("typing")
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .bottomLeading)
                }
                .scrollIndicators(.hidden)
                // #697 parity: no sideways rubber-band on a vertical scroll. (#1532 follow-up) The
                // vertical axis always bounces, so a swipe down closes the keyboard even when the
                // whole conversation fits.
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .onChangeCompat(of: coach.messages.count) { _ in scrollToEnd(proxy) }
                .onChangeCompat(of: coach.sending) { _ in scrollToEnd(proxy) }
                // The keyboard shrinks the space; keep the latest message in view.
                .onChangeCompat(of: geo.size.height) { _ in scrollToEnd(proxy) }
            }
        }
        // A tap anywhere in the conversation closes the keyboard. Simultaneous, so buttons in it still work.
        .simultaneousGesture(TapGesture().onEnded { composerFocused = false })
    }
    #else
    private var transcript: some View {
        StrandCard(padding: 16) {
            if coach.messages.isEmpty {
                emptyTranscript
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        // Lazy so off-screen bubbles aren't all resident/laid-out at once; with the
                        // `maxStoredMessages` cap the transcript is already bounded, this keeps render cost flat.
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(coach.messages) { message in
                                bubble(message).id(message.id)
                            }
                            if coach.sending {
                                typingIndicator.id("typing")
                            }
                        }
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 220, maxHeight: 460)
                    .onChangeCompat(of: coach.messages.count) { _ in
                        scrollToEnd(proxy)
                    }
                    .onChangeCompat(of: coach.sending) { _ in
                        scrollToEnd(proxy)
                    }
                }
            }
        }
    }
    #endif

    /// iPhone (fork): with no conversation yet, the suggestions sit in the card as a list instead of the
    /// chip row under it.
    private var emptySuggestionsInCard: Bool {
        #if os(iOS)
        return coach.messages.isEmpty
        #else
        return false
        #endif
    }

    @ViewBuilder
    private var emptyTranscript: some View {
        #if os(iOS)
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            TBCoachOrb(size: 84, glow: 24).padding(.bottom, 14)
            Text("What’s on your mind?")
                .font(.system(size: 26, weight: .bold)).foregroundStyle(StrandPalette.textPrimary)
            // Only true once the data switch in Coach settings is on.
            if coach.dataConsent {
                Text("I can see your food, training, sleep and weight.")
                    .font(.system(size: 15)).foregroundStyle(StrandPalette.textSecondary)
            }
            Spacer(minLength: 24)
            ForEach(Array(suggestions.prefix(4)), id: \.self) { prompt in
                Button {
                    send(prompt)
                } label: {
                    HStack(spacing: 10) {
                        Text(prompt).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 54)
                    .background(NoopPanelSurface(cornerRadius: 22))
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(coach.sending)
                .accessibilityLabel("Suggested prompt: \(prompt)")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        #else
        VStack(alignment: .leading, spacing: 8) {
            Text("Ask your first question")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
            Text("Coach reads a summary of your last two weeks plus 30-day averages and recent workouts, then answers in plain language. Try a suggestion below.")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
        #endif
    }

    @ViewBuilder
    private func bubble(_ message: ChatMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.surfaceBase)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    #if os(iOS)
                    .background(StrandPalette.accent, in: UnevenRoundedRectangle(
                        topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 6,
                        topTrailingRadius: 22, style: .continuous))
                    #else
                    .background(StrandPalette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    #endif
                    .frame(maxWidth: 520, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You said: \(message.text)")
        case .assistant:
            // LLM replies arrive as Markdown (bold, lists, headings, tables),             // rendered with the chat-bubble-sized Strand theme. User bubbles stay
            // verbatim `Text` so typed `*`/`#` never turn into surprise formatting.
            // The reply sits on a frosted Charge-tinted surface, a card, not a flat box.
            // K8: context menu (long-press / right-click) with Copy, Share, and Save actions.
            // Fork: proposed changes arrive as fenced blocks after the text. They are cut from what is
            // shown and drawn as cards under the reply, once it has finished arriving.
            let parts = CoachActionText.split(message.text)
            let isLatest = message.id == coach.messages.last?.id
            VStack(alignment: .leading, spacing: 8) {
            if !parts.text.isEmpty {
            HStack {
                Markdown(parts.text)
                    .markdownTheme(.strand)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    // Fork: on the iPhone the answer sits straight on the page, easier to read.
                    #if !os(iOS)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frostedCardSurface(tint: StrandPalette.chargeColor, cornerRadius: 16)
                    #endif
                    .frame(maxWidth: 560, alignment: .leading)
                    // K8: Copy / Share / Save context menu on assistant replies.
                    .contextMenu {
                        Button {
                            #if os(macOS)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(parts.text, forType: .string)
                            #else
                            UIPasteboard.general.string = parts.text
                            #endif
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        ShareLink(item: parts.text) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            saveAdvice(parts.text)
                        } label: {
                            Label("Save to Journal", systemImage: "square.and.pencil")
                        }
                    }
                #if os(iOS)
                Spacer(minLength: 0)
                #else
                Spacer(minLength: 48)
                #endif
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Coach said: \(parts.text)")
            }
            if let card = CoachContextExtras.actionCard, !parts.blocks.isEmpty, !(isLatest && coach.sending) {
                ForEach(Array(parts.blocks.enumerated()), id: \.offset) { i, json in
                    card(CoachActionBlock(json: json, key: "\(message.id.uuidString)-\(i)", isLatest: isLatest))
                }
            }
            }
        }
    }

    private var typingIndicator: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(StrandPalette.accent)
            Text("Coach is thinking…")
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
            Spacer(minLength: 0)
        }
        #if !os(iOS)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frostedCardSurface(tint: StrandPalette.chargeColor, cornerRadius: 16)
        #endif
        .frame(maxWidth: 320, alignment: .leading)
        .accessibilityLabel("Coach is thinking")
    }

    private func errorBanner(_ message: String) -> some View {
        StrandCard(padding: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(StrandPalette.statusCritical)
                    .accessibilityHidden(true)
                Text(message)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }

    /// The inline replacement-key editor, shown after a rejection or an Update key action.
    ///
    /// Saving goes through `setKey`, which replaces the stored key and leaves the transcript alone. The
    /// existing route was the Disconnect button, which also wipes the conversation and un-commits a
    /// custom provider: far more than correcting a typo asks for, and named for an outcome the wearer
    /// is trying to avoid. Twin of the Kotlin editor in `CoachChat`.
    private var keyRepairPanel: some View {
        StrandCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                if coach.keyRejected {
                    Text("Paste the corrected key. Your conversation is kept.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                SecureField("Paste your \(coach.provider.displayName) API key", text: $keyFix)
                    .textFieldStyle(.plain)
                    .font(StrandFont.body)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StrandPalette.hairline, lineWidth: 1))
                    .onSubmit(saveRepairedKey)
                    .accessibilityLabel(coach.keyRejected ? Text("Corrected API key") : Text("API key"))
                HStack {
                    NoopButton("Update key", systemImage: "key.fill", kind: .primary, action: saveRepairedKey)
                        .disabled(keyFix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer()
                    if showKeyEditor && !coach.keyRejected {
                        Button("Cancel") { toggleKeyEditor() }
                    }
                }
            }
        }
    }

    /// Store the corrected key and drop it from view state. `setKey` clears the error and the rejection
    /// flag, which is what closes this panel.
    private func saveRepairedKey() {
        let trimmed = keyFix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coach.setKey(trimmed)
        guard coach.errorText == nil else { return }
        keyFix = ""
        showKeyEditor = false
    }

    private func toggleKeyEditor() {
        showKeyEditor.toggle()
        if !showKeyEditor { keyFix = "" }
    }

    private var suggestionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { prompt in
                    Button {
                        send(prompt)
                    } label: {
                        chipLabel(prompt)
                    }
                    // Liquid tap response: the physical settle-inward every tappable liquid
                    // affordance gets, replacing the flat `.plain` press.
                    .buttonStyle(LiquidPressStyle())
                    .disabled(coach.sending)
                    .accessibilityLabel("Suggested prompt: \(prompt)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func chipLabel(_ prompt: String) -> some View {
        #if os(iOS)
        Text(prompt)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(StrandPalette.surfaceOverlay.opacity(0.8), in: Capsule(style: .continuous))
        #else
        Text(prompt)
            .font(StrandFont.captionNumber)
            .foregroundStyle(StrandPalette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(StrandPalette.surfaceInset, in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(StrandPalette.hairline, lineWidth: 1))
        #endif
    }

    /// K7: True when follow-up chips should show instead of the initial contextual chips —
    /// i.e. the transcript is non-empty, the last message is from the assistant, and a reply
    /// is not currently in flight.
    private var showFollowUpChips: Bool {
        guard let last = coach.messages.last, !coach.sending else { return false }
        return last.role == .assistant
    }

    /// K7: Follow-up suggestion chips shown after each assistant reply, so the user can dig
    /// deeper without typing. Uses the static `AICoachEngine.followUpSuggestions` list.
    private var followUpChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(followUps, id: \.self) { prompt in
                    Button {
                        send(prompt)
                    } label: {
                        chipLabel(prompt)
                    }
                    .buttonStyle(LiquidPressStyle())
                    .disabled(coach.sending)
                    .accessibilityLabel("Follow-up prompt: \(prompt)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    /// The input bar. Its own view so typing redraws only it; see `composerDraft`.
    private var composer: some View {
        CoachComposerBar(draft: composerDraft, isFocused: $composerFocused, onSend: send)
    }

    private var privacyFootnote: some View {
        Label {
            Text(coach.provider == .custom
                 ? "Coach talks only to the server URL you set. Point it at a local model (Ollama, LM Studio, llama.cpp) to keep everything on your own machine. Nothing is sent until you ask."
                 : "This is the only feature that leaves \(Platform.deviceNounPhrase). It sends a summary of your metrics to \(coach.provider.displayName) using your own key. Nothing is sent until you ask.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "lock.shield")
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Actions

    private func saveKey() {
        let trimmed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coach.setKey(trimmed)
        keyDraft = ""
    }

    /// Commit the Custom (local) provider: save an optional key, then connect on the entered URL.
    private func connectCustom() {
        let trimmed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            coach.setKey(trimmed)
            keyDraft = ""
        }
        coach.connectCustom()
    }

    private func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !coach.sending else { return }
        composerDraft.text = ""
        composerFocused = false
        Task { await coach.send(trimmed) }
    }

    /// K14: Trigger a subtle haptic when the Coach reply arrives. On iOS, a light impact feedback.
    /// macOS doesn't have an equivalent simple API, so it's a no-op there.
    private func triggerReplyHaptic() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    /// K8: Save a coach reply to the journal as a note, so it appears alongside other journal
    /// entries in Insights and can be reviewed later. Uses the existing journal API with a
    /// fixed question ("Coach advice") and the reply text in the notes field.
    private func saveAdvice(_ text: String) {
        let day = Repository.localDayKey(Date())
        Task {
            await repo.saveJournalAnswer(
                day: day,
                question: "Coach advice",
                answeredYes: true,
                notes: text
            )
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(StrandMotion.fade) {
            if coach.sending {
                proxy.scrollTo("typing", anchor: .bottom)
            } else if let last = coach.messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

/// The composer's text. A reference, so `CoachView` can clear it after a send without observing it;
/// only the views that draw it subscribe. K15: persisted to UserDefaults so it survives an app
/// relaunch, keyed identically to the Android twin.
final class CoachComposerDraft: ObservableObject {
    static let key = "coach.composerDraft"
    @Published var text: String = UserDefaults.standard.string(forKey: CoachComposerDraft.key) ?? "" {
        didSet { if text != oldValue { save() } }
    }
    private var pendingSave: Task<Void, Never>?

    /// Saved once typing pauses: a UserDefaults write notifies every listener in the app, too much work to do
    /// for each letter. Clearing it saves at once, so a sent message never comes back.
    private func save() {
        pendingSave?.cancel()
        guard !text.isEmpty else {
            UserDefaults.standard.set("", forKey: Self.key)
            return
        }
        let text = text
        pendingSave = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            UserDefaults.standard.set(text, forKey: Self.key)
        }
    }
}

/// Coach's input row: the field, voice input and Send. Split out of `CoachView` so a keystroke (or a
/// voice partial) redraws this row only, not the transcript and suggestions above it.
private struct CoachComposerBar: View {
    @EnvironmentObject var coach: AICoachEngine
    #if os(iOS)
    /// Not observed: only the text and Send follow it. Redrawing the whole row for each letter also rebuilt
    /// the model menu, which holds the provider's full list, and typing lagged.
    let draft: CoachComposerDraft
    @Binding var isFocused: Bool
    #else
    @ObservedObject var draft: CoachComposerDraft
    var isFocused: FocusState<Bool>.Binding
    #endif
    let onSend: (String) -> Void

    // K4: on-device voice input for the composer (iOS only). macOS gets a no-op stub via
    // `#if os(iOS)` guards — the shared file keeps compiling for both targets.
    #if os(iOS)
    @StateObject private var voiceInput = CoachVoiceInput()
    #endif

    #if os(iOS)
    /// iPhone (fork): one rounded box: the message on top; the model, voice and Send in a row under it.
    var body: some View {
        VStack(spacing: 4) {
            CoachComposerField(draft: draft, isFocused: $isFocused)
            HStack(spacing: 8) {
                CoachModelChip()
                Spacer(minLength: 0)
                if isFocused {
                    // While typing, a button puts the keyboard away.
                    Button {
                        isFocused = false
                    } label: {
                        roundIcon("keyboard.chevron.compact.down")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide keyboard")
                }
                micButton
                CoachSendButton(draft: draft, onSend: onSend)
            }
        }
        .padding(10)
        .background(NoopPanelSurface(cornerRadius: 28, elevated: true))
    }

    private func roundIcon(_ name: String, tint: Color = StrandPalette.textPrimary) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 38, height: 38)
            .background(StrandPalette.surfaceOverlay, in: Circle())
            .contentShape(Circle())
    }

    #else
    /// The input bar, a frosted overlay surface holding the field + Send, so the composer reads as a
    /// distinct docked surface above the canvas rather than two floating controls.
    var body: some View {
        HStack(alignment: composerRowAlignment, spacing: 10) {
            composerField

            // Docked icon-only send affordance: a crisp accent-filled square sized to the
            // composer row (not the full 48pt control height), so it routes through the same
            // token fill/label colours as the button system without overpowering the field.
            Button {
                onSend(draft.text)
            } label: {
                Group {
                    if coach.sending {
                        ProgressView().controlSize(.small).tint(StrandPalette.goldDeepText)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
                .frame(width: 44, height: 38)
                .foregroundStyle(StrandPalette.goldDeepText)
                .background(StrandPalette.accent,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(coach.sending || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Send")
        }
        .padding(8)
        .background(NoopPanelSurface(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(StrandPalette.hairline, lineWidth: 1))
    }
    #endif

    #if os(macOS)
    private var composerRowAlignment: VerticalAlignment { .bottom }

    private var composerField: some View {
        TextField("Ask Coach about your data…", text: $draft.text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1...5)
            .focused(isFocused)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isFocused.wrappedValue ? StrandPalette.focusRing : StrandPalette.hairline, lineWidth: 1))
            .onSubmit { onSend(draft.text) }
            .accessibilityLabel("Question")
    }
    #endif

    // MARK: - K4: Voice input (iOS only)

    #if os(iOS)
    /// Mic button: starts/stops on-device speech recognition. Disabled when the locale lacks
    /// on-device support or permission is denied; tapping when permission is not yet determined
    /// triggers the system prompt.
    private var micButton: some View {
        Button {
            toggleVoice()
        } label: {
            if voiceInput.isRecording {
                roundIcon("stop.fill", tint: StrandPalette.statusCritical)
            } else {
                roundIcon("mic.fill", tint: canUseVoice ? StrandPalette.textPrimary : StrandPalette.textTertiary)
            }
        }
        .buttonStyle(.plain)
        .disabled(!micButtonEnabled)
        .help(voiceInput.statusMessage ?? "Ask out loud")
        .accessibilityLabel(voiceInput.isRecording ? "Stop voice input" : "Voice input")
        .accessibilityHint(voiceInput.statusMessage ?? "Transcribes your question on-device")
        .task {
            // Pre-check on appear so the button reflects the right state without a tap.
            if voiceInput.authorization == .notDetermined {
                voiceInput.requestAuthorization { _ in }
            }
        }
    }

    /// Whether the mic button is tappable: not while sending, and only if voice is either
    /// already usable or permission hasn't been asked yet (first tap triggers the prompt).
    private var canUseVoice: Bool { voiceInput.canUseVoice }
    private var micButtonEnabled: Bool {
        !coach.sending && (canUseVoice || voiceInput.authorization == .notDetermined)
    }

    private func toggleVoice() {
        if voiceInput.isRecording {
            voiceInput.stopTranscribing { finalText in
                let trimmed = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    // Append to the draft (not replace) so a user can speak into existing text.
                    draft.text = draft.text.isEmpty ? trimmed : "\(draft.text) \(trimmed)"
                }
            }
        } else {
            // First tap with undetermined permission triggers the system prompt; if granted,
            // start transcribing immediately on the next tap. If already authorized, start now.
            if voiceInput.authorization == .notDetermined {
                voiceInput.requestAuthorization { state in
                    if state == .authorized {
                        voiceInput.startTranscribing { partial in
                            draft.text = partial
                        }
                    }
                }
            } else {
                voiceInput.startTranscribing { partial in
                    draft.text = partial
                }
            }
        }
    }
    #endif
}

#if os(iOS)
/// iPhone (fork): the message box grows from one line to five as you type, then scrolls inside, so
/// long text stays readable. A UIKit text view, because SwiftUI's growing field (`axis: .vertical`)
/// sometimes drew its text invisibly, leaving only the cursor. Return starts a new line; the arrow
/// sends.
private struct CoachComposerField: View {
    @ObservedObject var draft: CoachComposerDraft
    @Binding var isFocused: Bool

    var body: some View {
        CoachComposerTextView(text: $draft.text, focused: $isFocused)
            .overlay(alignment: .topLeading) {
                if draft.text.isEmpty {
                    Text("Ask about your data")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .padding(.horizontal, CoachComposerTextView.inset.left)
                        .padding(.top, CoachComposerTextView.inset.top)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 38)
            .accessibilityLabel("Question")
    }
}

/// iPhone (fork): the model answering, one tap to change. Typing another model's name stays in Coach settings.
private struct CoachModelChip: View {
    @EnvironmentObject var coach: AICoachEngine

    var body: some View {
        Menu {
            Picker("Model", selection: Binding(get: { coach.model }, set: { coach.model = $0 })) {
                ForEach(modelChoices, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            Text(coach.model)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .frame(maxWidth: 190)
                .fixedSize(horizontal: false, vertical: true)
                .background(StrandPalette.surfaceOverlay, in: Capsule())
        }
        .disabled(coach.sending)
        .accessibilityLabel("Model: \(coach.model)")
    }

    /// The provider's models, with the one in use first when it was typed in by hand.
    private var modelChoices: [String] {
        coach.availableModels.contains(coach.model) ? coach.availableModels : [coach.model] + coach.availableModels
    }
}

/// iPhone (fork): Send, lit once there is something to send.
private struct CoachSendButton: View {
    @EnvironmentObject var coach: AICoachEngine
    @ObservedObject var draft: CoachComposerDraft
    let onSend: (String) -> Void

    var body: some View {
        let ready = !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            onSend(draft.text)
        } label: {
            Group {
                if coach.sending {
                    ProgressView().controlSize(.small).tint(StrandPalette.textSecondary)
                } else {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold))
                }
            }
            .frame(width: 38, height: 38)
            .foregroundStyle(ready ? StrandPalette.surfaceBase : StrandPalette.textSecondary)
            .background(ready ? StrandPalette.accent : StrandPalette.surfaceOverlay, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(coach.sending || !ready)
        .accessibilityLabel("Send")
    }
}
#endif

/// K12: the token estimate under the composer, shown when the draft is non-empty. Its own view for the
/// same reason as `CoachComposerBar`.
private struct CoachTokenEstimate: View {
    @EnvironmentObject var coach: AICoachEngine
    @ObservedObject var draft: CoachComposerDraft

    var body: some View {
        if !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let tokens = coach.estimatedTokens(forDraft: draft.text) {
            tokenEstimateBar(tokens)
        }
    }

    /// K12: A subtle token estimate shown below the composer when the draft is non-empty.
    /// Uses the ~4 chars/token heuristic — an estimate only, not an exact tokenizer count.
    private func tokenEstimateBar(_ tokens: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "speedometer")
                .font(.system(size: 10))
                .foregroundStyle(StrandPalette.textTertiary)
            Text("~\(tokens) tokens")
                .font(StrandFont.captionNumber)
                .foregroundStyle(StrandPalette.textTertiary)
            if tokens > 8000 {
                Text("· may exceed small context windows")
                    .font(StrandFont.captionNumber)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .padding(.top, 2)
    }
}

#if os(iOS)
/// iPhone (fork): Coach's message box. Grows with its text up to five lines, then scrolls inside. Its
/// text, cursor and font are set on the UIKit view directly, so it can't end up drawing invisible text.
private struct CoachComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool

    static let inset = UIEdgeInsets(top: 9, left: 12, bottom: 9, right: 12)
    static let maxLines: CGFloat = 5

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        let body = UIFont.preferredFont(forTextStyle: .body)
        view.font = body.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 0) } ?? body
        view.adjustsFontForContentSizeCategory = true
        view.textColor = UIColor(StrandPalette.textPrimary)
        view.tintColor = UIColor(StrandPalette.accent)
        view.textContainerInset = Self.inset
        view.textContainer.lineFragmentPadding = 0
        // Always scrollable: the height is set from the text (below), so up to five lines it never needs
        // to scroll, and past five it already can. Switching scrolling on and off mid-layout clipped the
        // last line and lost the cursor.
        view.isScrollEnabled = true
        view.alwaysBounceVertical = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            view.text = text
            // Set from outside (cleared after sending, or a suggestion): show its start.
            view.setContentOffset(.zero, animated: false)
        }
        if focused, !view.isFirstResponder {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !focused, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    /// As tall as the text, up to `maxLines`; past that the view scrolls. Takes whatever width it is
    /// offered; asked without one (SwiftUI measuring), it answers with its current width so the row
    /// does not shrink it.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        let offered = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let width = offered ?? (view.bounds.width > 0 ? view.bounds.width : 240)
        let fit = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let lineHeight = view.font?.lineHeight ?? 20
        let limit = lineHeight * Self.maxLines + Self.inset.top + Self.inset.bottom
        let minimum = lineHeight + Self.inset.top + Self.inset.bottom
        return CGSize(width: width, height: min(max(fit, minimum), limit).rounded(.up))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CoachComposerTextView
        init(_ parent: CoachComposerTextView) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            // Keep the cursor in sight once the text is taller than the box (after the resize lands).
            DispatchQueue.main.async { view.scrollRangeToVisible(view.selectedRange) }
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            if !parent.focused { parent.focused = true }
        }

        func textViewDidEndEditing(_ view: UITextView) {
            if parent.focused { parent.focused = false }
        }
    }
}
#endif
