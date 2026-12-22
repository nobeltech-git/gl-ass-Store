import SwiftUI

struct SourcesView: View {
    @Environment(StoreModel.self) private var store
    @State private var isAddingSource = false

    var body: some View {
        List {
            Section {
                if store.sources.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing added", systemImage: "antenna.radiowaves.left.and.right.slash")
                    } description: {
                        Text("Add a source URL to start browsing.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(store.sources) { source in
                        SourceRow(source: source)
                    }
                    .onDelete { offsets in
                        offsets.map { store.sources[$0] }.forEach { source in
                            store.removeSource(source)
                        }
                    }
                }
            } header: {
                Text("Installed sources")
            } footer: {
                Text("GlassStore reads the AltStore source format, so any AltStore or SideStore repository works. Swipe a source to remove it.")
            }

            Section {
                Button {
                    isAddingSource = true
                } label: {
                    Label("Add source", systemImage: "plus.circle.fill")
                }
            }

            Section {
                ForEach(RecommendedSource.all) { recommendation in
                    let added = store.sources.contains { $0.url == recommendation.url }
                    let loading = store.loadingSourceIDs.contains(recommendation.id)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(recommendation.name).font(.headline)
                                Text(recommendation.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if loading {
                                ProgressView()
                            } else {
                                Button(added ? "Added" : "Add") {
                                    Task { await store.addSource(recommendation.id) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(added)
                                .accessibilityLabel("\(added ? "Added" : "Add") \(recommendation.name)")
                            }
                        }
                        Text(recommendation.url.absoluteString)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Recommended sources")
            } footer: {
                Text("Sources are maintained by their publishers. Review each app’s requirements before installing; some need JIT or additional setup.")
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(store.sources.isEmpty)
            }
        }
        .sheet(isPresented: $isAddingSource) {
            AddSourceSheet()
                .presentationDetents([.height(300)])
                .presentationBackground(.ultraThinMaterial)
        }
    }
}

private struct SourceRow: View {
    let source: StoreSource

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(source.name)
                    .font(.headline)
                Spacer()
                Text("\(source.apps.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.primary.opacity(0.06), in: Capsule())
            }
            Text(source.url.absoluteString)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 2)
    }
}

private struct AddSourceSheet: View {
    @Environment(StoreModel.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var isWorking = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("https://example.com/apps.json", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .focused($focused)
                    .padding(12)
                    .glassSurface(cornerRadius: GlassMetrics.fieldRadius)
                    .onSubmit { submit() }

                Text("Paste the JSON URL of a store. Most AltStore repositories use /apps.json.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)

                Button {
                    submit()
                } label: {
                    if isWorking {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Add")
                            .frame(maxWidth: .infinity)
                    }
                }
                .prominentActionButton()
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
            }
            .padding(18)
            .navigationTitle("New source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
    }

    private func submit() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            await store.addSource(text)
            isWorking = false
            if store.lastError == nil { dismiss() }
        }
    }
}
