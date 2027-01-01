import SwiftUI
import UniformTypeIdentifiers

/// Makes a source other people can add.
struct OwnSourceView: View {
    @EnvironmentObject private var store: StoreModel
    @Environment(\.dismiss) private var dismiss
    @State private var source = OwnSource.load()
    @State private var editing: OwnSource.App?
    @State private var exported: URL?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Your source") {
                    TextField("Name", text: $source.name)
                    TextField("Short description (optional)", text: $source.subtitle)
                    link("Icon link (optional)", $source.iconURL)
                }
                Section("Apps") {
                    ForEach(source.apps) { app in
                        Button { editing = app } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name.isEmpty ? "New app" : app.name).foregroundStyle(.primary)
                                Text(app.problem ?? "Version \(app.version)").font(.caption)
                                    .foregroundStyle(app.problem == nil ? Color.secondary : .orange)
                            }
                        }
                    }
                    .onDelete { source.apps.remove(atOffsets: $0) }
                    Button { editing = OwnSource.App() } label: { Label("Add an app", systemImage: "plus") }
                }
                Section {
                    Button("Save and show in Sources") { export() }.disabled(source.problem != nil)
                    if let exported { ShareLink(item: exported) { Label("Share apps.json", systemImage: "square.and.arrow.up") } }
                    if let problem = source.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
                } header: { Text("1 · Save it") }
                Section {
                    link("https://…/apps.json", $source.publicURL)
                    if let url = SourceLoader.normalize(source.publicURL), url.scheme == "https", let open = SourceLoader.link(to: url) {
                        ShareLink(item: url) { Label("Share the source’s address", systemImage: "link") }
                        ShareLink(item: open) { Label("Share a link that opens GlassStore", systemImage: "sparkles") }
                    }
                } header: { Text("2 · Let others use it") } footer: {
                    Text("Put apps.json on the web, for example in a public GitHub repository, and paste its direct (Raw) link here. People add that address in GlassStore, SideStore or AltStore. When you change something, save and upload the file again.\n\nOnly list apps you are allowed to share.")
                }
            }
            .glassStoreBackground()
            .navigationTitle("My own source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { exported = OwnSource.exported }
            .onChange(of: source) { changed in
                do { try changed.save() } catch { errorText = error.localizedDescription }
            }
            .sheet(item: $editing) { app in
                OwnAppView(app: app) { edited in
                    if let index = source.apps.firstIndex(where: { $0.id == edited.id }) { source.apps[index] = edited } else { source.apps.append(edited) }
                }
            }
            .alert("My own source", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
        }
    }

    private func export() {
        Task {
            do {
                let file = try source.export()
                try await store.showOwnSource(at: file)
                exported = file
            } catch { errorText = error.localizedDescription }
        }
    }

    private func link(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}

private struct OwnAppView: View {
    @EnvironmentObject private var store: StoreModel
    @Environment(\.dismiss) private var dismiss
    @State var app: OwnSource.App
    let onSave: (OwnSource.App) -> Void
    @State private var picking = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { picking = true } label: { Label("Fill in from an IPA", systemImage: "doc.badge.plus") }
                } footer: { Text("Reads the name, bundle ID, version and size. The IPA itself is not uploaded.") }
                Section("App") {
                    TextField("Name", text: $app.name)
                    plain("Bundle ID", $app.bundleIdentifier)
                    TextField("Developer", text: $app.developer)
                    plain("Version", $app.version)
                    TextField("Description", text: $app.summary, axis: .vertical).lineLimit(2...6)
                }
                Section {
                    plain("https://…/app.ipa", $app.downloadURL).keyboardType(.URL)
                    plain("https://…/icon.png (optional)", $app.iconURL).keyboardType(.URL)
                } header: { Text("Links") } footer: {
                    Text(app.problem ?? "The IPA link has to download the file directly, such as one from a GitHub release.")
                }
            }
            .glassStoreBackground()
            .navigationTitle(app.name.isEmpty ? "New app" : app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { app.date = Date(); onSave(app); dismiss() }.disabled(app.name.isEmpty)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { read($0) }
            .alert("This IPA cannot be read", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
        }
    }

    private func plain(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    private func read(_ result: Result<URL, Error>) {
        Task {
            do {
                let item = try await store.prepareInstall(result.get())
                defer { store.discard(item) }
                (app.name, app.bundleIdentifier, app.version) = (item.package.name, item.package.bundleID, item.package.version)
                app.size = (try item.file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            } catch { errorText = error.localizedDescription }
        }
    }
}
