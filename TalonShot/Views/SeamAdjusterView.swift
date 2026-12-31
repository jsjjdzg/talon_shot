import SwiftUI

/// Interactive seam fine-tuner letting users inspect and adjust exact pixel overlap & fixed bar trims per pair.
struct SeamAdjusterView: View {
    let images: [UIImage]
    @State var plan: StitchPlan
    let onApply: (StitchPlan) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPairIndex = 0
    @State private var previewImage: UIImage?
    @State private var previewTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if plan.seams.isEmpty {
                    ContentUnavailableView("暂无可微调的接缝", systemImage: "rectangle.split.1x2")
                } else {
                    if plan.seams.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(plan.seams) { seam in
                                    Button {
                                        selectedPairIndex = seam.pairIndex
                                        refreshPreview()
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("第 \(seam.pairIndex + 1)-\(seam.pairIndex + 2) 张")
                                            if seam.isAutoMatched {
                                                Image(systemName: "checkmark.seal.fill")
                                                    .foregroundStyle(TalonTheme.accentGreen)
                                            }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            Capsule().fill(
                                                selectedPairIndex == seam.pairIndex
                                                    ? TalonTheme.brand.opacity(0.18)
                                                    : TalonTheme.elevated
                                            )
                                        )
                                        .foregroundStyle(selectedPairIndex == seam.pairIndex ? TalonTheme.brand : TalonTheme.text)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    // Zoomed seam alignment preview
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.92))
                        if let previewImage {
                            Image(uiImage: previewImage)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .padding(8)
                        } else {
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .frame(maxHeight: 330)
                    .padding(.horizontal, 16)

                    // Controls for current seam
                    if plan.seams.indices.contains(selectedPairIndex) {
                        seamControls(index: selectedPairIndex)
                            .padding(.horizontal, 16)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            .background(TalonTheme.canvas)
            .navigationTitle("拼接缝像素微调")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用微调") {
                        onApply(plan)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { refreshPreview() }
        }
    }

    @ViewBuilder
    private func seamControls(index: Int) -> some View {
        let seam = plan.seams[index]
        let maxOverlap = max(100, currentMaxOverlap(for: index))

        TalonCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("重叠裁切量")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(seam.overlapPixels) px")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(TalonTheme.brand)
                }

                Slider(
                    value: Binding(
                        get: { Double(plan.seams[index].overlapPixels) },
                        set: { newVal in
                            plan.seams[index].overlapPixels = Int(newVal.rounded())
                            refreshPreview()
                        }
                    ),
                    in: 0...Double(maxOverlap),
                    step: 1
                )

                HStack(spacing: 8) {
                    ForEach([-20, -5, -1, 1, 5, 20], id: \.self) { delta in
                        Button {
                            let updated = max(0, min(maxOverlap, plan.seams[index].overlapPixels + delta))
                            plan.seams[index].overlapPixels = updated
                            refreshPreview()
                        } label: {
                            Text(delta > 0 ? "+\(delta)" : "\(delta)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8).fill(TalonTheme.elevated))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()

                HStack {
                    Text("固定顶栏去重：\(seam.headerTrimPixels) px")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(TalonTheme.muted)
                    Spacer()
                    Stepper("", value: Binding(
                        get: { plan.seams[index].headerTrimPixels },
                        set: {
                            plan.seams[index].headerTrimPixels = max(0, $0)
                            refreshPreview()
                        }
                    ), in: 0...600, step: 4)
                    .labelsHidden()
                }

                HStack {
                    Text("固定底栏去重：\(seam.footerTrimPixels) px")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(TalonTheme.muted)
                    Spacer()
                    Stepper("", value: Binding(
                        get: { plan.seams[index].footerTrimPixels },
                        set: {
                            plan.seams[index].footerTrimPixels = max(0, $0)
                            refreshPreview()
                        }
                    ), in: 0...500, step: 4)
                    .labelsHidden()
                }
            }
        }
    }

    private func currentMaxOverlap(for index: Int) -> Int {
        guard images.indices.contains(index + 1) else { return 800 }
        let img = images[index + 1]
        let px = plan.direction == .vertical
            ? Int(img.size.height * img.scale)
            : Int(img.size.width * img.scale)
        return max(120, Int(Double(px) * 0.85))
    }

    private func refreshPreview() {
        guard plan.seams.indices.contains(selectedPairIndex),
              images.indices.contains(selectedPairIndex + 1) else { return }
        let first = images[selectedPairIndex]
        let second = images[selectedPairIndex + 1]
        let seam = plan.seams[selectedPairIndex]
        let direction = plan.direction

        previewTask?.cancel()
        previewTask = Task {
            let rendered = await Task.detached(priority: .userInitiated) {
                StitchEngine.renderSeamPreview(first: first, second: second, seam: seam, direction: direction)
            }.value
            guard !Task.isCancelled else { return }
            previewImage = rendered
        }
    }
}
