import PhotosUI
import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var rates = ExchangeRateService()
    @StateObject private var location = LocationCurrencyService()
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("sourceCurrencyCode") private var sourceCode = "JPY"
    @AppStorage("targetCurrencyCode") private var targetCode = "TWD"
    // 手動選過來源幣別就記住，之後開 app 不被定位覆寫（按「套用」可恢復自動）
    @AppStorage("userPickedSource") private var userPickedSource = false

    @State private var image: UIImage?
    @State private var candidates: [PriceCandidate] = []
    @State private var recognizedLines: [RecognizedLine] = []
    @State private var amountText = ""
    @State private var isRecognizing = false
    @State private var ocrErrorMessage: String?

    @State private var showCamera = false
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?

    private var amount: Double? {
        PriceParser.parseUserAmount(amountText)
    }

    private var converted: Double? {
        guard let amount, let snapshot = rates.snapshot else { return nil }
        return snapshot.convert(amount: amount, from: sourceCode, to: targetCode)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    photoSection
                    captureButtons
                    if !candidates.isEmpty { candidateSection }
                    conversionSection
                    locationSection
                    rateSection
                    if !recognizedLines.isEmpty { ocrTextSection }
                }
                .padding()
            }
            .navigationTitle("價籤換算")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { hideKeyboard() }
                }
            }
        }
        .task {
            await rates.refreshIfNeeded()
            if location.isAuthorized { location.locate() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await rates.refreshIfNeeded() }
            }
        }
        .onChange(of: location.currencyCode) { _, code in
            // 定位判出幣別且使用者沒手動選過，才自動套用
            if let code, !userPickedSource {
                sourceCode = code
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let picked = UIImage(data: data) {
                    await recognize(picked)
                }
                photoItem = nil
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { captured in
                Task { await recognize(captured) }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
    }

    // MARK: - 區塊

    private var photoSection: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(height: 180)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "camera.viewfinder")
                                .font(.largeTitle)
                            Text("拍價籤，自動辨識價格換算")
                                .foregroundStyle(.secondary)
                        }
                    }
            }
        }
    }

    private var captureButtons: some View {
        HStack(spacing: 12) {
            Button {
                showCamera = true
            } label: {
                Label("拍照", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera) || isRecognizing)

            Button {
                showPhotoPicker = true
            } label: {
                Label("從相簿選", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isRecognizing)
        }
        .controlSize(.large)
        .overlay {
            if isRecognizing {
                ProgressView("辨識中…")
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .alert("辨識失敗", isPresented: Binding(
            get: { ocrErrorMessage != nil },
            set: { if !$0 { ocrErrorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(ocrErrorMessage ?? "")
        }
    }

    private var candidateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("辨識到的價格（點選正確的那個）")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(candidates) { candidate in
                        Button {
                            amountText = Self.amountString(candidate.value)
                        } label: {
                            VStack(spacing: 2) {
                                Text(CurrencyInfo.info(for: sourceCode).formatted(candidate.value))
                                    .font(.headline)
                                Text(candidate.lineText)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.bordered)
                        .tint(amount == candidate.value ? .accentColor : .secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var conversionSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                TextField("金額", text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(.title2)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder)
                currencyMenu(code: $sourceCode) { userPickedSource = true }
            }

            Button {
                let previousSource = sourceCode
                sourceCode = targetCode
                targetCode = previousSource
                userPickedSource = true
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .accessibilityLabel("交換幣別")

            HStack(spacing: 10) {
                Group {
                    if let converted {
                        Text(CurrencyInfo.info(for: targetCode).formatted(converted))
                    } else if rates.snapshot == nil {
                        Text("匯率載入中…")
                    } else {
                        Text("—")
                    }
                }
                .font(.largeTitle.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
                currencyMenu(code: $targetCode) {}
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var locationSection: some View {
        HStack {
            Image(systemName: "location.fill")
                .foregroundStyle(.secondary)
            if location.isLocating {
                Text("判斷所在地中…")
                    .foregroundStyle(.secondary)
            } else if let error = location.errorMessage {
                Text(error)
                    .foregroundStyle(.orange)
                Spacer()
                Button("重試") { location.locate() }
            } else if let countryName = location.countryName, let code = location.currencyCode {
                Text("所在地：\(countryName)，幣別 \(code)")
                Spacer()
                if sourceCode != code {
                    Button("套用") {
                        sourceCode = code
                        userPickedSource = false
                    }
                }
                Button {
                    location.locate()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("重新定位")
            } else {
                Text(location.errorMessage ?? "依地點自動判斷幣別")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("定位判斷") { location.locate() }
            }
        }
        .font(.subheadline)
    }

    private var rateSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let snapshot = rates.snapshot,
                   let unit = snapshot.unitRate(from: sourceCode, to: targetCode) {
                    Text("1 \(sourceCode) = \(CurrencyInfo.info(for: targetCode).symbol) \(Self.rateString(unit))")
                        .font(.subheadline.monospacedDigit())
                } else {
                    Text(rates.snapshot == nil ? "尚無匯率資料" : "此幣別無匯率資料")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await rates.refreshIfNeeded(force: true) }
                } label: {
                    if rates.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .accessibilityLabel("立即更新匯率")
                .disabled(rates.isRefreshing)
            }
            if let snapshot = rates.snapshot {
                Text("匯率抓取於 \(Self.timeString(snapshot.fetchedAt))，8 小時內不重抓")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if snapshot.sourceName == "ExchangeRate-API" {
                    Link("匯率來源：ExchangeRate-API",
                         destination: URL(string: "https://www.exchangerate-api.com")!)
                        .font(.caption)
                } else {
                    Text("匯率來源：\(snapshot.sourceName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let error = rates.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var ocrTextSection: some View {
        DisclosureGroup("辨識到的全部文字") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(recognizedLines.enumerated()), id: \.offset) { _, line in
                    Text(line.text)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 6)
        }
        .font(.subheadline)
    }

    // MARK: - 元件與動作

    private func currencyMenu(code: Binding<String>, onPick: @escaping () -> Void) -> some View {
        // 定位判出的幣別可能不在常用清單，也要出現在選單並標示已選
        let options = CurrencyInfo.common.contains { $0.code == code.wrappedValue }
            ? CurrencyInfo.common
            : [CurrencyInfo.info(for: code.wrappedValue)] + CurrencyInfo.common
        return Menu {
            ForEach(options) { info in
                Button {
                    code.wrappedValue = info.code
                    onPick()
                } label: {
                    if code.wrappedValue == info.code {
                        Label("\(info.code) \(info.nameZh)", systemImage: "checkmark")
                    } else {
                        Text("\(info.code) \(info.nameZh)")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(code.wrappedValue)
                    .font(.headline)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @MainActor
    private func recognize(_ picked: UIImage) async {
        // 先清掉上一張的結果，避免新照片配舊候選；大圖先縮小再 OCR 省記憶體
        let prepared = Self.downscaled(picked, maxDimension: 2400)
        image = prepared
        candidates = []
        recognizedLines = []
        amountText = ""
        isRecognizing = true
        defer { isRecognizing = false }
        do {
            let lines = try await PriceOCRService.recognizeLines(in: prepared)
            recognizedLines = lines
            candidates = PriceParser.candidates(from: lines, currencyCode: sourceCode)
            if let best = candidates.first {
                amountText = Self.amountString(best.value)
            } else {
                ocrErrorMessage = "沒辨識到價格，請靠近一點、對準價籤再拍，或手動輸入金額。"
            }
        } catch {
            ocrErrorMessage = error.localizedDescription
        }
    }

    private static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxDimension else { return image }
        let scale = maxDimension / longest
        let newSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }

    private static func amountString(_ value: Double) -> String {
        if value == value.rounded() {
            return String(Int(value))
        }
        return String(value)
    }

    private static func rateString(_ value: Double) -> String {
        String(format: "%.4g", value)
    }

    private static func timeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
