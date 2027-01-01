import SwiftUI

struct CreditsView: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image("Logo").resizable().frame(width: 84, height: 84).clipShape(Circle())
                    Text("GlassStore").font(.title2.bold())
                    Text("Made by Nobel Tech")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowBackground(Color.clear)
            }

            Section("Credits") {
                contributor("Nobel Tech", username: "nobeltech-git", avatar: "NobelTechAvatar")
                Link(destination: URL(string: "https://claude.com/claude-code")!) {
                    HStack(spacing: 14) {
                        Image(systemName: "sparkles")
                            .font(.title2)
                            .foregroundStyle(.orange)
                            .frame(width: 56, height: 56)
                            .background(Color.orange.opacity(0.15), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Claude").font(.headline).foregroundStyle(.primary)
                            Text("Helped write the code").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                NavigationLink("Open-source licenses") {
                    ScrollView {
                        Text(licenses)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding()
                    }
                    .navigationTitle("Licenses")
                }
            }
        }
        .glassStoreBackground()
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func contributor(_ name: String, username: String, avatar: String) -> some View {
        Link(destination: URL(string: "https://github.com/\(username)")!) {
            HStack(spacing: 14) {
                Image(avatar)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(Circle())
                    .accessibilityLabel("\(name)’s GitHub avatar")
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline).foregroundStyle(.primary)
                    Text("@\(username)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption)
            }
            .padding(.vertical, 4)
        }
    }

    private var licenses: String {
        Bundle.main.url(forResource: "THIRD_PARTY_LICENSES", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Licenses unavailable."
    }
}
