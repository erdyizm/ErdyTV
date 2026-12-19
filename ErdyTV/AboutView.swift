import SwiftUI

struct AboutView: View {
    private static let repositoryURL = URL(string: "https://github.com/erdyizm/ErdyTV")

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "tv.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                .foregroundStyle(Color.accentColor)

            VStack(spacing: 5) {
                Text("ErdyTV")
                    .font(.largeTitle)
                    .bold()

                Text("Version 1.0")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()
                .frame(width: 200)

            VStack(spacing: 10) {
                Text("Source Code Repository:")
                    .font(.headline)

                if let repositoryURL = Self.repositoryURL {
                    Link("https://github.com/erdyizm/ErdyTV", destination: repositoryURL)
                        .foregroundStyle(.blue)
                }
            }

            Spacer()

            Text("© 2025 ErdyTV. All rights reserved.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(30)
        .frame(width: 350, height: 300)
    }
}

#Preview {
    AboutView()
}
