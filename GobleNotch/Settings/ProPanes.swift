import AppKit
import SwiftUI

// MARK: - Goble Pro (licence, trial, what's included, sync)

struct ProPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var key = ""
    @State private var resetCode = ""
    @State private var resendEmail = ""
    @State private var showResend = false

    var body: some View {
        @Bindable var s = env.settings
        let pro = env.pro
        Form {
            // Everything free (ProStore.everythingFree): no plan, trial, buy or licence UI; only Sync stays.
            if !ProStore.everythingFree {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(ProBadge.honey)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pro.license != nil ? "Goble \(pro.license!.planTitle)" : "Goble Pro").font(.title3.weight(.semibold))
                            Text(pro.statusLine).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if pro.canStartTrial {
                            Button("Try free for 14 days") {
                                pro.startTrial()
                                env.proStatusChanged()
                            }
                            .buttonStyle(.borderedProminent).tint(ProBadge.honey).foregroundStyle(.black)
                        }
                    }
                    Hint("Everything you can do by hand stays free, forever: unlimited compress and convert, Shelf, Clipboard, Music, Today, Mirror and the rest. Pro adds new superpowers on top, for a one-time price.")
                }

                Section {
                    ForEach(ProFeature.allCases) { f in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: f.symbol).frame(width: 20).foregroundStyle(ProBadge.honey)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.title).font(.body.weight(.medium))
                                Text(f.blurb).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if pro.has(f) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        }
                    }
                } header: { Text("What's in Pro") }

                if let lic = pro.license {
                    Section {
                        LabeledContent("Plan", value: lic.planTitle)
                        LabeledContent("Email", value: lic.email)
                        LabeledContent("Key", value: "•••• \(lic.keyHint)")
                        LabeledContent("Macs", value: "\(lic.seats) per licence")
                        HStack {
                            Spacer()
                            Button("Move to another Mac…") {
                                Task { await pro.deactivate(); env.proStatusChanged() }
                            }
                            .disabled(pro.busy)
                        }
                        Hint("Frees this Mac's seat so you can activate the key on another Mac. Pro turns off here.")
                        if !lic.isSupporter {
                            Link(destination: ProStore.buySupporterGlobalURL) {
                                Label("Become a Supporter · $29", systemImage: "heart")
                            }
                            Hint("Supporter covers 5 Macs and adds a golden Pip and your name in the credits.")
                        }
                        if let notice = pro.notice {
                            Text(notice).font(.caption).foregroundStyle(.orange)
                        }
                    } header: { Text("Licence") }
                } else {
                    Section {
                        if let notice = pro.notice {
                            Label(notice, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                        }
                        HStack {
                            Link(destination: ProStore.buyGlobalURL) {
                                Label("Buy Pro · $12", systemImage: "creditcard")
                            }
                            Spacer()
                            Link(destination: ProStore.buySupporterGlobalURL) {
                                Label("Become a Supporter · $29", systemImage: "heart")
                            }
                            if ProStore.mayarEnabled {
                                Link(destination: ProStore.buyIndonesiaURL) {
                                    Label("Beli Pro · Rp 99.000 (QRIS)", systemImage: "qrcode")
                                }
                            }
                        }
                        Hint("One-time payment by card (via Creem), yours forever. Pro covers 2 Macs. Supporter covers 5 Macs and adds a golden Pip and your name in the credits. QRIS (Rupiah) coming soon.")
                        HStack {
                            TextField("Licence key", text: $key, prompt: Text("Paste the key from your receipt email"))
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(activate)
                            Button(pro.busy ? "Checking…" : "Activate", action: activate)
                                .disabled(pro.busy || key.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if let error = pro.lastError {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                        if let info = pro.info {
                            Text(info).font(.caption).foregroundStyle(.secondary)
                        }
                        if pro.resetCodeSent {
                            HStack {
                                TextField("Reset code", text: $resetCode, prompt: Text("Code from the email, e.g. 7K2M-QX9P"))
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit(freeMacs)
                                Button("Free my Macs", action: freeMacs)
                                    .disabled(pro.busy || resetCode.trimmingCharacters(in: .whitespaces).isEmpty)
                                Button("Cancel") { resetCode = ""; pro.cancelReset() }.buttonStyle(.link)
                            }
                        } else if pro.offerReset {
                            HStack {
                                Button("Free my Macs…") { Task { await pro.requestReset(key: key) } }
                                    .disabled(pro.busy || key.trimmingCharacters(in: .whitespaces).isEmpty)
                                Spacer()
                            }
                            Hint("Lost a Mac or can't open it? We'll email a one-time code to the address that bought this key. The code frees every Mac on the key, then this Mac activates.")
                        }
                        Hint("Activation checks the key once. Goble then renews it quietly about once a month, and keeps Pro on for two weeks if it can't reach the server.")
                    } header: { Text("Get Pro") }

                    Section {
                        DisclosureGroup("Lost your key?", isExpanded: $showResend) {
                            HStack {
                                TextField("Email", text: $resendEmail, prompt: Text("The email you bought with"))
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit(sendKey)
                                Button("Email my key", action: sendKey)
                                    .disabled(pro.busy || !resendEmail.contains("@"))
                            }
                            Hint("We'll send every Goble Pro key bought with that address.")
                        }
                    }
                }
            }

            Section {
                ProGate(feature: .sync) {
                    Toggle("Sync settings between my Macs", isOn: $s.syncEnabled)
                        .onChange(of: s.syncEnabled) { _, _ in env.sync.reconcile() }
                }
                Hint("Pet, glass theme, pages, widgets, Shake-to-Act bubbles and presets follow you through iCloud Drive (folder “Goble Notch”). Watch folders stay per Mac.")
                if !env.sync.status.isEmpty {
                    Text(env.sync.status).font(.caption).foregroundStyle(.orange)
                }
                if let last = env.sync.lastSync {
                    LabeledContent("Last synced") { Text(last, style: .relative) }
                }
            } header: { Text("Sync") }

            if !ProStore.everythingFree && !ProStore.supporters.isEmpty {
                Section {
                    Text(ProStore.supporters.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                } header: { Text("Thank you, supporters 💛") }
            }

            #if DEBUG
            if !ProStore.everythingFree {
                Section {
                    Toggle("Simulate the free version", isOn: Binding(
                        get: { UserDefaults.standard.bool(forKey: "pro.simulateFree") },
                        set: { UserDefaults.standard.set($0, forKey: "pro.simulateFree"); env.proStatusChanged() }))
                    Hint("Debug builds have Pro on. Turn this on to see the free app and the Pro locks.")
                } header: { Text("Developer") }
            }
            #endif
        }
    }

    private func activate() {
        let k = key
        Task {
            await env.pro.activate(key: k)
            if env.pro.license != nil { key = ""; env.proStatusChanged() }
        }
    }

    private func freeMacs() {
        let k = key, c = resetCode
        Task {
            await env.pro.reset(key: k, code: c)
            if env.pro.license != nil { key = ""; resetCode = ""; env.proStatusChanged() }
        }
    }

    private func sendKey() {
        let e = resendEmail
        Task { await env.pro.resend(email: e) }
    }
}

// MARK: - Automations (presets + watch folders)

struct AutomationsPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var editing: CompressionPreset?

    var body: some View {
        @Bindable var s = env.settings
        Form {
            if !env.pro.has(.automations) {
                Section { ProBanner(feature: .automations) }
            }
            Section {
                ForEach(s.presets) { preset in
                    HStack {
                        Label(preset.name, systemImage: preset.symbol)
                        Text(preset.summary).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if preset.showInShake {
                            Text("Shake bubble").font(.caption2).foregroundStyle(.secondary)
                        }
                        Button("Edit") { editing = preset }
                        Button(role: .destructive) { s.presets.removeAll { $0.id == preset.id } } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Button("Add preset") {
                        editing = CompressionPreset(name: "New preset", targetMB: 8)
                    }
                    Spacer()
                    Button("Restore the built-in presets") {
                        let mine = s.presets.filter { p in !CompressionPreset.builtIns.contains { $0.id == p.id } }
                        s.presets = CompressionPreset.builtIns + mine
                    }
                    .buttonStyle(.link)
                }
            } header: {
                Text("Presets")
            } footer: {
                Hint("Presets show up as Shake-to-Act bubbles, in watch folders and in the Shortcuts app (“Compress Files with Goble Notch”).")
            }
            .disabled(!env.pro.has(.automations))

            Section {
                ForEach($s.watchFolders) { $folder in
                    HStack {
                        Toggle("", isOn: $folder.enabled).labelsHidden()
                        Image(systemName: "folder")
                        Text(folder.displayName).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Picker("", selection: $folder.presetID) {
                            Text("Compress").tag(UUID?.none)
                            ForEach(s.presets) { Text($0.name).tag(UUID?.some($0.id)) }
                        }
                        .labelsHidden().frame(width: 140)
                        Toggle("Replace original", isOn: $folder.replaceOriginal).toggleStyle(.checkbox)
                        Button(role: .destructive) { s.watchFolders.removeAll { $0.id == folder.id } } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Button("Watch Screenshots") {
                        add(WatchFolder.screenshotsFolder)
                    }
                    .disabled(s.watchFolders.contains { $0.path == WatchFolder.screenshotsFolder.path })
                    Button("Add folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.prompt = "Watch"
                        if panel.runModal() == .OK, let url = panel.url { add(url) }
                    }
                    Spacer()
                    if env.automations.processed > 0 {
                        Text("\(env.automations.processed) files · saved \(env.automations.savedBytes.formattedBytes)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Watch folders")
            } footer: {
                Hint("New images, videos and PDFs saved into these folders get compressed automatically. “Replace original” keeps one file with the same name and moves the big one to the Trash.")
            }
            .disabled(!env.pro.has(.automations))
        }
        .onChange(of: s.watchFolders) { _, _ in env.automations.reconcile() }
        .sheet(item: $editing) { preset in
            PresetEditor(preset: preset) { saved in
                if let i = s.presets.firstIndex(where: { $0.id == saved.id }) { s.presets[i] = saved }
                else { s.presets.append(saved) }
                editing = nil
            } cancel: { editing = nil }
        }
    }

    private func add(_ url: URL) {
        guard !env.settings.watchFolders.contains(where: { $0.path == url.path }) else { return }
        env.settings.watchFolders.append(WatchFolder(path: url.path))
    }
}

private struct PresetEditor: View {
    @State var preset: CompressionPreset
    let save: (CompressionPreset) -> Void
    let cancel: () -> Void

    var body: some View {
        Form {
            TextField("Name", text: $preset.name)
            Toggle("Keep it under a size", isOn: Binding(
                get: { preset.targetMB != nil }, set: { preset.targetMB = $0 ? (preset.targetMB ?? 10) : nil }))
            if preset.targetMB != nil {
                Stepper(value: Binding(get: { preset.targetMB ?? 10 }, set: { preset.targetMB = $0 }), in: 0.5...500, step: 0.5) {
                    Text("Under \((preset.targetMB ?? 10).formatted()) MB")
                }
            }
            Toggle("Limit the size in pixels", isOn: Binding(
                get: { preset.maxDimension != nil }, set: { preset.maxDimension = $0 ? (preset.maxDimension ?? 1920) : nil }))
            if preset.maxDimension != nil {
                Picker("Long edge", selection: Binding(get: { preset.maxDimension ?? 1920 }, set: { preset.maxDimension = $0 })) {
                    ForEach([640, 1080, 1280, 1600, 1920, 2560, 3840], id: \.self) { Text("\($0) px").tag($0) }
                }
            }
            Picker("Image format", selection: $preset.format) {
                Text("Keep (JPEG)").tag(String?.none)
                ForEach(["jpg", "webp", "heic", "png"], id: \.self) { Text($0.uppercased()).tag(String?.some($0)) }
            }
            LabeledContent("Works on") {
                HStack {
                    ForEach(["image", "video", "pdf"], id: \.self) { kind in
                        Toggle(kind == "pdf" ? "PDFs" : kind.capitalized + "s", isOn: Binding(
                            get: { preset.kinds.contains(kind) },
                            set: { on in
                                if on { preset.kinds.append(kind) } else { preset.kinds.removeAll { $0 == kind } }
                            }))
                        .toggleStyle(.checkbox)
                    }
                }
            }
            Toggle("Show as a Shake-to-Act bubble", isOn: $preset.showInShake)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(preset) }.keyboardShortcut(.defaultAction)
                    .disabled(preset.name.trimmingCharacters(in: .whitespaces).isEmpty || preset.kinds.isEmpty)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }
}

// MARK: - Agent Island

struct AgentsPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var refresh = 0

    var body: some View {
        @Bindable var s = env.settings
        let hub = env.agents
        Form {
            if !env.pro.has(.agents) {
                Section { ProBanner(feature: .agents) }
            }
            Section {
                Toggle("Agent Island", isOn: $s.agentsEnabled)
                    .onChange(of: s.agentsEnabled) { _, on in
                        if !on { hub.disconnectClaude(); hub.disconnectCodex() }
                        hub.reconcile()
                        refresh += 1
                    }
                Hint("Shows Claude Code and Codex sessions in the notch, lets you Allow or Deny their requests, and chimes when they finish. Everything stays on this Mac (127.0.0.1).")
                if hub.running, let port = hub.port {
                    LabeledContent("Listening") { Text("127.0.0.1:\(String(port))").monospaced() }
                }
            }
            .disabled(!env.pro.has(.agents))

            if s.agentsEnabled && env.pro.has(.agents) {
                Section {
                    agentRow("Claude Code", available: AgentHooks.claudeAvailable, connected: AgentHooks.claudeConnected,
                             location: "~/.claude/settings.json → hooks",
                             connect: hub.connectClaude, disconnect: hub.disconnectClaude)
                    agentRow("Codex CLI", available: AgentHooks.codexAvailable, connected: AgentHooks.codexConnected,
                             location: "~/.codex/config.toml → notify",
                             connect: hub.connectCodex, disconnect: hub.disconnectCodex)
                    if let error = hub.lastError {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                    Hint("Goble adds its own entries and leaves yours alone. A backup of each file is saved next to it the first time. Restart running agents after connecting.")
                } header: { Text("Agents") }
                .id(refresh)

                Section {
                    Toggle("Open the notch when an agent asks", isOn: $s.agentAutoOpen)
                    LabeledContent("Wait in the notch for") {
                        Picker("", selection: $s.agentWaitSeconds) {
                            ForEach([15.0, 30, 45, 90, 180], id: \.self) { Text("\(Int($0)) s").tag($0) }
                        }
                        .labelsHidden().frame(width: 90)
                    }
                    Hint("No answer by then and the question goes back to the agent's own terminal prompt, so nothing ever gets stuck.")
                    Toggle("Sounds", isOn: $s.agentSounds)
                } header: { Text("Permission requests") }
            }
        }
    }

    private func agentRow(_ name: String, available: Bool, connected: Bool, location file: String,
                          connect: @escaping () -> Void, disconnect: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: connected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(connected ? .green : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(available ? file : "Not installed on this Mac").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if connected {
                Button("Disconnect") { disconnect(); refresh += 1 }
            } else {
                Button("Connect") { connect(); refresh += 1 }.disabled(!available)
            }
        }
    }
}

/// Banner at the top of a Pro settings pane while Pro is off.
private struct ProBanner: View {
    let feature: ProFeature
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: feature.symbol).foregroundStyle(ProBadge.honey)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { Text(feature.title).font(.body.weight(.semibold)); ProBadge() }
                Text(feature.blurb).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if env.pro.canStartTrial {
                Button("Try free for 14 days") { env.pro.startTrial(); env.proStatusChanged() }
            } else {
                Button("See Goble Pro") { env.openSettings(.pro) }
            }
        }
    }
}
