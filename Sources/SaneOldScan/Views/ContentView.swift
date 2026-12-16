import SwiftUI

struct ContentView: View {
    @EnvironmentObject var viewModel: ScanViewModel

    var body: some View {
        HStack(spacing: 16) {
            settingsColumn
                .frame(width: 310)
            previewColumn
        }
        .padding(16)
        .frame(minWidth: 980, minHeight: 640)
        .alert(L10n.t("Error"), isPresented: errorBinding, presenting: viewModel.errorBox) { _ in
            Button("OK", role: .cancel) {}
        } message: { errorBox in
            Text(errorBox.text)
        }
        .task {
            viewModel.bootstrap()
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorBox != nil },
            set: { if !$0 { viewModel.errorBox = nil } })
    }

    private var deviceSelection: Binding<String> {
        Binding(
            get: { viewModel.selectedDeviceName ?? viewModel.devices.first?.name ?? "" },
            set: { viewModel.selectDevice($0) })
    }

    // MARK: - Левая колонка (настройки)

    private var settingsColumn: some View {
        ScrollView {
            settingsGroups
        }
        .frame(width: 310)
    }

    private var settingsGroups: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox(L10n.t("Scanner")) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        viewModel.scannerTitle,
                        systemImage: viewModel.scannerReady ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.callout)
                    if viewModel.devices.count > 1 {
                        Picker(L10n.t("Device"), selection: deviceSelection) {
                            ForEach(viewModel.devices) { device in
                                Text(device.displayName).tag(device.name)
                            }
                        }
                        .disabled(viewModel.isBusy || viewModel.isSearching)
                    }
                    Button(L10n.t("Refresh")) {
                        viewModel.refreshScanner()
                    }
                    .disabled(viewModel.isBusy || viewModel.isSearching)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox(L10n.t("Settings")) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker(L10n.t("Resolution"), selection: $viewModel.resolution) {
                        ForEach(viewModel.resolutions, id: \.self) { dpi in
                            Text("\(dpi) dpi").tag(dpi)
                        }
                    }
                    .disabled(!viewModel.scannerReady || viewModel.isBusy)

                    Picker(L10n.t("Mode"), selection: $viewModel.mode) {
                        ForEach(viewModel.modes) { mode in
                            Text(mode.localizedName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!viewModel.scannerReady || viewModel.isBusy)

                    Picker(L10n.t("Format"), selection: $viewModel.format) {
                        ForEach(ImageFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(viewModel.isBusy)

                    HStack(alignment: .center) {
                        Text(viewModel.saveFolder.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(L10n.t("Choose…")) {
                            viewModel.chooseFolder()
                        }
                        .disabled(viewModel.isBusy)
                    }
                }
                .padding(4)
            }

            GroupBox(L10n.t("Corrections")) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.t("Auto white balance"), isOn: $viewModel.autoWhiteBalance)
                        .disabled(viewModel.isBusy)
                    if viewModel.isStripProfileSupported {
                        Toggle(L10n.t("Aged strip profile"), isOn: Binding(
                            get: { viewModel.autoStripProfile },
                            set: { viewModel.setStripProfile(enabled: $0) }))
                            .disabled(viewModel.isBusy || viewModel.isSearching)
                    }
                    Text(viewModel.isStripProfileSupported
                         ? L10n.t("White balance makes paper neutral; the strip profile removes residual color bands (a Canon LiDE 100 quirk).")
                         : L10n.t("White balance makes paper neutral on scans with a color tint."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox(L10n.t("Scanning")) {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            viewModel.preview()
                        } label: {
                            Label(L10n.t("Preview"), systemImage: "eye")
                        }
                        .disabled(!viewModel.scannerReady || viewModel.isBusy)

                        Button {
                            viewModel.scan()
                        } label: {
                            Label(L10n.t("Scan"), systemImage: "doc.viewfinder")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!viewModel.scannerReady || viewModel.isBusy)
                    }
                    if viewModel.selectionRect != nil {
                        Button {
                            viewModel.scanArea()
                        } label: {
                            Label(L10n.t("Scan area"), systemImage: "crop")
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                        .disabled(!viewModel.scannerReady || viewModel.isBusy)
                    }
                    if viewModel.isScanning {
                        Button(L10n.t("Cancel"), role: .destructive) {
                            viewModel.cancelScan()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(4)
            }

            if viewModel.format == .pdf || viewModel.pendingPdfPages > 0 {
                GroupBox(L10n.t("Multi-page PDF")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(format: L10n.t("Scanned pages: %d"), viewModel.pendingPdfPages))
                        HStack(spacing: 10) {
                            Button(L10n.t("Save PDF")) {
                                viewModel.savePdf()
                            }
                            .disabled(viewModel.pendingPdfPages == 0 || viewModel.isBusy)
                            Button(L10n.t("Discard"), role: .destructive) {
                                viewModel.clearPdfPages()
                            }
                            .disabled(viewModel.pendingPdfPages == 0 || viewModel.isBusy)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
            }

            Spacer()
        }
        .padding(.vertical, 2)
    }

    // MARK: - Правая колонка (предпросмотр и статус)

    private var previewColumn: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                if let image = viewModel.previewImage {
                    SelectablePreview(image: image,
                                      selection: Binding(
                                        get: { viewModel.selectionRect },
                                        set: { viewModel.setSelection($0) }),
                                      dragRect: Binding(
                                        get: { viewModel.dragRect },
                                        set: { viewModel.dragRect = $0 }))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.viewfinder")
                            .font(.system(size: 56))
                            .foregroundStyle(.tertiary)
                        Text(L10n.t("Put a document on the glass and press Preview.\nYou can select an area with the mouse on the preview."))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.isBusy {
                ProgressView(value: viewModel.progress) {
                    HStack {
                        Text(L10n.t("Progress"))
                        Spacer()
                        Text("\(Int(viewModel.progress * 100)) %")
                    }
                    .font(.caption)
                }
            } else {
                HStack {
                    if let area = viewModel.selectionSizeText {
                        Text(area)
                            .font(.callout)
                    }
                    Text(viewModel.statusText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if viewModel.selectionRect != nil {
                        Button(L10n.t("Reset area")) {
                            viewModel.setSelection(nil)
                        }
                    }
                    if viewModel.lastSavedURL != nil {
                        Button(L10n.t("Show in Finder")) {
                            viewModel.revealLastSaved()
                        }
                    }
                }
            }
        }
    }
}

/// Превью с выделением области: перетаскивание мыши задаёт рамку скана
/// в нормализованных координатах изображения (0…1 от верхнего левого угла).
struct SelectablePreview: View {
    let image: NSImage
    @Binding var selection: CGRect?
    @Binding var dragRect: CGRect?

    var body: some View {
        GeometryReader { geo in
            let displayRect = Self.aspectFitRect(container: geo.size,
                                                 contentAspect: aspect,
                                                 padding: 12)
            ZStack {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: displayRect.width, height: displayRect.height)
                    .position(x: displayRect.midX, y: displayRect.midY)
                selectionView(in: displayRect)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(in: displayRect))
        }
    }

    private var aspect: CGFloat {
        let size = image.size
        guard size.height > 0 else { return 1 }
        return size.width / size.height
    }

    @ViewBuilder
    private func selectionView(in rect: CGRect) -> some View {
        if let normalized = dragRect ?? selection {
            let frame = CGRect(x: rect.minX + normalized.minX * rect.width,
                               y: rect.minY + normalized.minY * rect.height,
                               width: normalized.width * rect.width,
                               height: normalized.height * rect.height)
            Rectangle()
                .fill(Color.yellow.opacity(0.14))
                .overlay(
                    Rectangle()
                        .stroke(Color.yellow, lineWidth: 1.5)
                )
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
        }
    }

    private func dragGesture(in rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard rect.width > 1, rect.height > 1 else { return }
                let start = Self.clamp(value.startLocation, in: rect)
                let now = Self.clamp(value.location, in: rect)
                let x0 = min(start.x, now.x)
                let x1 = max(start.x, now.x)
                let y0 = min(start.y, now.y)
                let y1 = max(start.y, now.y)
                dragRect = CGRect(x: (x0 - rect.minX) / rect.width,
                                  y: (y0 - rect.minY) / rect.height,
                                  width: (x1 - x0) / rect.width,
                                  height: (y1 - y0) / rect.height)
            }
            .onEnded { value in
                let moved = abs(value.location.x - value.startLocation.x)
                    + abs(value.location.y - value.startLocation.y)
                let finished = dragRect
                dragRect = nil
                if moved < 3 {
                    selection = nil // простой клик по превью — сброс выделения
                } else if let finished {
                    selection = finished
                }
            }
    }

    private static func clamp(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, rect.minX), rect.maxX),
                y: min(max(point.y, rect.minY), rect.maxY))
    }

    private static func aspectFitRect(container: CGSize,
                                      contentAspect: CGFloat,
                                      padding: CGFloat) -> CGRect {
        let availableWidth = max(container.width - padding * 2, 1)
        let availableHeight = max(container.height - padding * 2, 1)
        var width = availableWidth
        var height = width / contentAspect
        if height > availableHeight {
            height = availableHeight
            width = height * contentAspect
        }
        return CGRect(x: (container.width - width) / 2,
                      y: (container.height - height) / 2,
                      width: width,
                      height: height)
    }
}
