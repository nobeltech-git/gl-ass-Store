import SwiftUI

struct CreditsView: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                    Text("GlassStore").font(.title2.bold())
                    Text("Made by people who love building.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowBackground(Color.clear)
            }

            Section("Credits") {
                contributor("Kyrri", username: "KyrKatMeow", avatar: "KyrriAvatar")
                contributor("Nobel Tech", username: "nobeltech-git", avatar: "NobelTechAvatar")
            }

            Section("Open source") {
                Link("GlassStore on GitHub", destination: URL(string: "https://github.com/nobeltech-git/gl-ass-Store")!)
                Link("Zsign — local code signing", destination: URL(string: "https://github.com/khcrysalis/Zsign-Package")!)
                Link("ZIPFoundation — IPA archives", destination: URL(string: "https://github.com/weichsel/ZIPFoundation")!)
                Link("OpenSSL — signing cryptography", destination: URL(string: "https://github.com/krzyzanowskim/OpenSSL")!)
                Link("idevice — on-device installation", destination: URL(string: "https://github.com/jkcoxson/idevice")!)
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
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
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
        ["Zsign", "ZIPFoundation", "OpenSSL", "idevice"].map { name in
            let text = Bundle.main.url(forResource: "\(name)-LICENSE", withExtension: "txt")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "License unavailable."
            return "\(name)\n\n\(text)"
        }.joined(separator: "\n\n────────────\n\n")
    }
}
