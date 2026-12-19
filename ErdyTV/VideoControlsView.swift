import Foundation
import SwiftUI

struct VideoControlsView: View {
    private static let timeFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .positional
        formatter.zeroFormattingBehavior = .pad
        return formatter
    }()

    let viewModel: PlayerViewModel

    var body: some View {
        VStack {
            Spacer()

            VStack(spacing: 12) {
                // Timeline
                if !viewModel.isLive {
                    VStack(spacing: 4) {
                        Slider(
                            value: Binding(
                                get: { viewModel.currentTime },
                                set: { viewModel.seek(to: $0) }
                            ),
                            in: 0...max(viewModel.duration, 1)
                        )
                        .tint(.white)

                        HStack {
                            Text(formatTime(viewModel.currentTime))
                                .font(.caption)
                                .monospacedDigit()

                            Spacer()

                            Text(formatTime(viewModel.duration))
                                .font(.caption)
                                .monospacedDigit()
                        }
                    }
                }

                // Controls
                HStack(spacing: 40) {
                    if !viewModel.isLive {
                        Button {
                            viewModel.skipBackward()
                        } label: {
                            Image(systemName: "gobackward.30")
                                .font(.title)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        viewModel.togglePlayPause()
                    } label: {
                        Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40))
                    }
                    .buttonStyle(.plain)

                    if !viewModel.isLive {
                        Button {
                            viewModel.skipForward()
                        } label: {
                            Image(systemName: "goforward.30")
                                .font(.title)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        viewModel.requestFullscreen()
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.title2)
                    }
                    .buttonStyle(.plain)

                    // Volume
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.caption)
                            .foregroundStyle(.white)

                        Slider(
                            value: Binding(
                                get: { viewModel.volume },
                                set: { viewModel.setVolume($0) }
                            ),
                            in: 0...1
                        )
                        .frame(width: 80)
                        .tint(.white)
                    }
                }
            }
            .padding()
            .background(Color.black.opacity(0.4))
            .clipShape(.rect(cornerRadius: 16))
            .padding(.bottom, 40)
            .padding(.horizontal, 60)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        Self.timeFormatter.string(from: TimeInterval(seconds)) ?? "00:00"
    }
}
