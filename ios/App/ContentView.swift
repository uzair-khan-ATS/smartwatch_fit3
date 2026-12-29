import Fit3Kit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var band: BandManager
    @State private var showScanner = false
    @State private var title = "Hello from iPhone"
    @State private var message = "Custom notification from Fit3 Link"
    @AppStorage("calls.enabled") private var callsEnabled = true
    @AppStorage("calls.missed") private var missedEnabled = true
    @State private var keepAlive = KeepAlive.shared.enabled
    @AppStorage("music.enabled") private var musicEnabled = true
    @State private var musicAuthorized = MusicBridge.shared.authorized
    @ObservedObject private var health = HealthSync.shared
    @ObservedObject private var weather = WeatherService.shared
    @AppStorage("health.appleHealth") private var appleHealth = false
    @AppStorage("weather.enabled") private var weatherEnabled = true
    @AppStorage("weather.city") private var weatherCity = ""

    var body: some View {
        NavigationStack {
            List {
                Section { statusRow }

                if !band.hasBand {
                    Section {
                        Button("Find my Galaxy Fit3") { showScanner = true }
                    } footer: {
                        Text("If the band was paired with another phone or computer, turn off its Bluetooth or reset the band (Settings › General › Reset).")
                    }
                }

                healthSection
                weatherSection

                Section {
                    NavigationLink {
                        WatchFacesView().environmentObject(band)
                    } label: {
                        LabeledContent("Watch faces", value: band.faces?.current?.title ?? "")
                    }
                }

                Section("Tests") {
                    Button("Send test notification") {
                        band.sendNotification(title: "Fit3 Link", body: "It works! The band is connected to the iPhone.", app: .test)
                    }
                    Button("Simulate a call (8 s)") { simulateCall() }
                    Button("Sync time and language") { band.syncTime() }
                    Button("Refresh battery") { band.refreshBattery() }
                }
                .disabled(!band.isReady)

                Section("Custom notification") {
                    TextField("Title", text: $title)
                    TextField("Message", text: $message, axis: .vertical)
                    Button("Send to the band") {
                        band.sendNotification(title: title, body: message, app: .other)
                    }
                    .disabled(!band.isReady || title.isEmpty)
                }

                Section {
                    Toggle("Vibrate on calls", isOn: $callsEnabled)
                    Toggle("Alert missed calls", isOn: $missedEnabled)
                    Toggle("Keep running in background", isOn: Binding(
                        get: { keepAlive },
                        set: { keepAlive = $0; KeepAlive.shared.enabled = $0 }))
                } header: {
                    Text("Calls")
                } footer: {
                    Text("iOS does not tell apps who is calling, so the band shows \"Call on iPhone\". To work with the app closed, turn on \"Keep running in background\" (uses a little more battery) and don't swipe the app away in the app switcher.")
                }

                Section {
                    if musicAuthorized {
                        Toggle("Control Apple Music from the band", isOn: Binding(
                            get: { musicEnabled },
                            set: { musicEnabled = $0; band.syncMusic() }))
                    } else {
                        Button("Allow access to Apple Music") {
                            MusicBridge.shared.requestAccess { granted in
                                musicAuthorized = granted
                                band.syncMusic()
                            }
                        }
                    }
                } header: {
                    Text("Music")
                } footer: {
                    Text("Open the music screen on the band to see the track and use play/pause, next and previous. Works only with Apple Music (iOS does not allow controlling Spotify and others). Album art is not shown, and volume from the band is experimental.")
                }

                Section {
                    NavigationLink("Apple Health with Shortcuts") { HealthShortcutsHelpView() }
                } footer: {
                    Text("Use this if \"Send to Apple Health\" says HealthKit is missing (apps installed with a free Apple ID).")
                }

                Section("Messages and email") {
                    NavigationLink("Set up with the Shortcuts app") { ShortcutsHelpView() }
                }

                Section("Diagnostics") {
                    NavigationLink("Protocol log") { LogView() }
                    if band.hasBand {
                        Button("Reconnect") { band.reconnect() }
                        Button("Change band") { showScanner = true }
                        Button("Forget band", role: .destructive) { band.forget() }
                    }
                }
            }
            .navigationTitle("Fit3 Link")
            .sheet(isPresented: $showScanner) {
                ScannerView().environmentObject(band)
            }
            .onAppear {
                if weatherEnabled && weatherCity.trimmingCharacters(in: .whitespaces).isEmpty {
                    WeatherService.shared.requestLocationPermission()
                }
            }
        }
    }

    private var healthSection: some View {
        Section {
            LabeledContent("Steps", value: "\(health.today.steps)")
            LabeledContent("Distance", value: String(format: "%.2f km", health.today.distanceMeters / 1000))
            LabeledContent("Active calories", value: "\(Int(health.today.calories)) kcal")
            if let hr = health.today.heartRate {
                LabeledContent("Heart rate", value: "\(hr.value) bpm at \(hr.end.formatted(date: .omitted, time: .shortened))")
            }
            if let o2 = health.today.spo2 {
                LabeledContent("Blood oxygen", value: "\(o2.value)%")
            }
            if let stress = health.today.stress {
                LabeledContent("Stress", value: "\(stress.value)")
            }
            if let minutes = health.today.sleepMinutes {
                LabeledContent("Sleep", value: sleepText(minutes: minutes, score: health.today.sleepScore))
            }
            Button("Sync now") { HealthSync.shared.requestSync() }
                .disabled(!band.isReady)
            Toggle("Send to Apple Health", isOn: Binding(
                get: { appleHealth },
                set: { on in
                    appleHealth = on
                    if on { HealthSync.shared.enableAppleHealth() }
                }))
            if appleHealth, let status = health.appleHealthStatus {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Health today")
        } footer: {
            Text(healthFooter)
        }
    }

    private func sleepText(minutes: Int, score: Int?) -> String {
        var text = "\(minutes / 60) h \(minutes % 60) min"
        if let score { text += " · score \(score)" }
        return text
    }

    private var healthFooter: String {
        var text = ""
        if let last = health.lastSync {
            text = "Last sync: \(last.formatted(date: .abbreviated, time: .shortened)). "
        }
        return text + "The band sends its data on its own from time to time; the last 30 days of history are kept in the app."
    }

    private func weatherSummary(_ fc: BandWeather.Forecast) -> String {
        let now = Int(fc.temperature.rounded()), high = Int(fc.high.rounded()), low = Int(fc.low.rounded())
        return "\(fc.city): \(now)°C, high \(high)° / low \(low)° · \(fc.updatedAt.formatted(date: .omitted, time: .shortened))"
    }

    private var weatherSection: some View {
        Section {
            Toggle("Weather on the band", isOn: Binding(
                get: { weatherEnabled },
                set: { on in
                    weatherEnabled = on
                    if on {
                        WeatherService.shared.requestLocationPermission()
                        band.sendWeather(force: true)
                    }
                }))
            if weatherEnabled {
                TextField("City (empty = your location)", text: $weatherCity)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .onSubmit { band.sendWeather(force: true) }
                Button("Refresh weather now") { band.sendWeather(force: true) }
                    .disabled(!band.isReady)
                if let fc = weather.forecast {
                    Text(weatherSummary(fc))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let status = weather.status {
                    Text(status).font(.caption).foregroundStyle(.red)
                }
            }
        } header: {
            Text("Weather")
        } footer: {
            Text("Data from Open-Meteo, refreshed every 30 minutes and when you open weather on the band.")
        }
    }

    private var statusRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(band.bandName ?? "Galaxy Fit3").font(.headline)
                Text(band.phase.label).font(.subheadline).foregroundStyle(.secondary)
                if let fw = band.firmware {
                    Text("Firmware \(fw)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let battery = band.battery {
                Label(String(battery.percent) + "%", systemImage: battery.charging ? "battery.100.bolt" : "battery.50")
                    .font(.subheadline)
            }
        }
        .padding(.vertical, 4)
    }

    private var statusColor: Color {
        switch band.phase {
        case .ready: return .green
        case .bluetoothOff, .unauthorized: return .red
        case .noBand: return .gray
        default: return .orange
        }
    }

    private func simulateCall() {
        let manager = band
        manager.startRinging(name: "Test call", number: "")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            manager.callEnded(missed: true, name: "Test call", number: "")
        }
    }
}

struct ScannerView: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(band.discovered) { found in
                        Button {
                            band.choose(found)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(found.name)
                                    Text(String(found.id.uuidString.prefix(8)))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(signalText(found.rssi))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if band.discovered.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Searching…").foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Keep the band near the iPhone with its screen on. If iOS asks to pair, accept.")
                }
            }
            .navigationTitle("Choose band")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear { band.startScan() }
            .onDisappear { band.stopScan() }
        }
    }

    private func signalText(_ rssi: Int) -> String {
        rssi == 0 ? "already connected" : "\(rssi) dBm"
    }
}

struct LogView: View {
    @EnvironmentObject private var logbook: Logbook

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(logbook.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Protocol log")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Clear") { logbook.clear() }
                ShareLink(item: logbook.text)
            }
        }
    }
}

struct HealthShortcutsHelpView: View {
    var body: some View {
        List {
            Section {
                Text("An app installed with a free Apple ID cannot write to Apple Health itself, but the Shortcuts app can. One shortcut copies the band's data into Apple Health.")
            }
            Section("1. Create the shortcut") {
                Text("Shortcuts › + (new shortcut). Name it \"Band to Health\".")
            }
            Section("2. Add one block per kind of data") {
                Text("a. Add \"Get New Band Health Data\" (Fit3 Link) and pick the data, e.g. Steps.")
                Text("b. Add \"Repeat with Each\" on its result.")
                Text("c. Inside the repeat, add \"Log Health Sample\": pick the same type, then set Value, Start Date and End Date to Repeat Item › Value, Start Date and End Date.")
                Text("Units: Steps = count, Walking + Running Distance = km, Active Energy = kcal, Heart Rate = count/min, Blood Oxygen = %.")
                Text("Sleep: in Log Health Sample choose Sleep Analysis and set its value from Repeat Item › Sleep Stage (In Bed, Asleep, Awake, Core, Deep, REM).")
            }
            Section("3. Finish") {
                Text("Last action, after every block: \"Mark Band Health Data as Logged\". Without it the same data is returned again next time.")
            }
            Section("4. Run it automatically") {
                Text("Shortcuts › Automation › + › App › Health › Is Opened › Run Immediately › Band to Health. Your data then arrives whenever you open the Health app. Apple Health can't be written while the iPhone is locked, so app-opened triggers work better than time-of-day ones.")
            }
            Section {
                Text("Each run returns at most 300 records per kind, so the first runs catch up on the stored 30 days of history.")
            }
        }
        .navigationTitle("Apple Health")
    }
}

struct ShortcutsHelpView: View {
    var body: some View {
        List {
            Section {
                Text("iOS does not let apps read other apps' notifications (WhatsApp, Instagram…). For SMS/iMessage and email, you can use Shortcuts automations that call this app's \"Send to Galaxy Fit3\" action.")
            }
            Section("SMS and iMessage") {
                Text("1. Open Shortcuts › Automation › New Automation › Message.")
                Text("2. Sender: anyone. Choose \"Run Immediately\".")
                Text("3. Add the action \"Send to Galaxy Fit3\" (Fit3 Link).")
                Text("4. Title = Sender, Message = Message, App = Messages.")
            }
            Section("Email") {
                Text("Same process with the \"Email\" trigger and App = Email. For Gmail, add the account to the iPhone's Mail app.")
            }
            Section("Calls") {
                Text("Calls need no shortcut: the app detects them by itself (with the app open or with \"Keep running in background\" on).")
            }
        }
        .navigationTitle("Shortcuts")
    }
}

struct WatchFacesView: View {
    @EnvironmentObject private var band: BandManager
    @State private var confirmDelete: BandFace.Face?

    var body: some View {
        List {
            if let status = band.faceStatus {
                Section { Text(status).foregroundStyle(.secondary) }
            }
            if let list = band.faces {
                Section {
                    ForEach(list.faces, id: \.key) { face in
                        Button { band.applyFace(face) } label: { row(face) }
                            .disabled(face.current || band.faceBusy || !band.isReady)
                            .swipeActions {
                                if !face.current && face.selectable {
                                    Button("Remove", role: .destructive) { confirmDelete = face }
                                }
                            }
                    }
                } header: {
                    Text("On the band (\(list.faces.count) of \(list.maximum))")
                } footer: {
                    Text("Tap a face to put it on the band, then look at the band to see it. Swipe left to remove one you don't use.")
                }
            } else if !band.isReady {
                Section { Text("Connect the band to see its watch faces.").foregroundStyle(.secondary) }
            }
            Section {
                Text("New faces can't be added from an iPhone: the band takes face files only over Bluetooth Classic, which iOS doesn't let apps use. Faces added from a computer show up here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Watch faces")
        .toolbar {
            Button { band.refreshFaces() } label: { Image(systemName: "arrow.clockwise") }
                .disabled(!band.isReady || band.faceBusy)
        }
        .refreshable { band.refreshFaces() }
        .onAppear { band.refreshFaces() }
        .confirmationDialog("Remove this watch face from the band?",
                            isPresented: Binding(get: { confirmDelete != nil },
                                                 set: { if !$0 { confirmDelete = nil } }),
                            presenting: confirmDelete) { face in
            Button("Remove \(face.title)", role: .destructive) { band.deleteFace(face) }
        }
    }

    private func row(_ face: BandFace.Face) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(face.title).foregroundStyle(.primary)
                Text(face.selectable ? "Style \(face.style + 1)" : "Style \(face.style + 1) · choose it on the band")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if face.current {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
            }
        }
    }
}
