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
                VStack(spacing: 18) {
                    HStack {
                        Text("價籤換算")
                            .font(.title3.bold())
                        Spacer()
                    }
                    photoSection
                    captureButtons
                    if !candidates.isEmpty { candidateSection }
                    conversionSection
                    VStack(spacing: 14) {
                        locationSection
                        Divider()
                        rateSection
                    }
                    .padding(16)
                    .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.black.opacity(0.05))
                    }
                    if !recognizedLines.isEmpty { ocrTextSection }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .background(
                LinearGradient(
                    colors: [Color(red: 0.93, green: 0.95, blue: 1.0),
                             Color(red: 0.90, green: 0.98, blue: 0.96),
                             Color(.systemBackground)],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { hideKeyboard() }
                }
            }
        }
        .preferredColorScheme(.light)
        .onAppear { seedDemoIfRequested() }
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
                    .frame(maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                    .overlay(alignment: .bottomTrailing) {
                        if isRecognizing {
                            ProgressView()
                                .padding(10)
                                .background(.ultraThinMaterial, in: Circle())
                                .padding(10)
                        }
                    }
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.white.opacity(0.55))
                    .frame(height: 190)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                            .foregroundStyle(brandGradient)
                            .opacity(0.55)
                    }
                    .overlay {
                        VStack(spacing: 10) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 44, weight: .light))
                                .foregroundStyle(brandGradient)
                            Text("拍價籤，自動辨識價格換算")
                                .font(.headline)
                            Text("支援各國超市價籤，免打字")
                                .font(.subheadline)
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
                Label("拍照辨識", systemImage: "camera.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .foregroundStyle(.white)
                    .background(brandGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: Color(red: 0.25, green: 0.45, blue: 0.95).opacity(0.35), radius: 10, y: 5)
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera) || isRecognizing)

            Button {
                showPhotoPicker = true
            } label: {
                Label("相簿", systemImage: "photo.on.rectangle")
                    .font(.headline)
                    .frame(width: 104)
                    .padding(.vertical, 15)
                    .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(.black.opacity(0.06))
                    }
            }
            .disabled(isRecognizing)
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
        VStack(alignment: .leading, spacing: 10) {
            Label("辨識到的價格，點選正確的那個", systemImage: "text.viewfinder")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(candidates) { candidate in
                        let selected = amount == candidate.value
                        Button {
                            withAnimation(.snappy) {
                                amountText = Self.amountString(candidate.value)
                            }
                        } label: {
                            VStack(spacing: 2) {
                                Text(CurrencyInfo.info(for: sourceCode).formatted(candidate.value))
                                    .font(.headline.monospacedDigit())
                                Text(candidate.lineText)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .opacity(0.75)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .foregroundStyle(selected ? .white : .primary)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(brandGradient)
                                } else {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(.white.opacity(0.8))
                                }
                            }
                            .overlay {
                                if !selected {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(.black.opacity(0.07))
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var conversionSection: some View {
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("價籤金額")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("0", text: $amountText)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
                Spacer()
                currencyMenu(code: $sourceCode) { userPickedSource = true }
            }

            HStack(spacing: 12) {
                Rectangle().fill(.black.opacity(0.07)).frame(height: 1)
                Button {
                    withAnimation(.snappy) {
                        let previousSource = sourceCode
                        sourceCode = targetCode
                        targetCode = previousSource
                        userPickedSource = true
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(brandGradient, in: Circle())
                        .shadow(color: Color(red: 0.25, green: 0.45, blue: 0.95).opacity(0.35), radius: 6, y: 3)
                }
                .accessibilityLabel("交換幣別")
                Rectangle().fill(.black.opacity(0.07)).frame(height: 1)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("換算結果")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Group {
                        if let converted {
                            Text(CurrencyInfo.info(for: targetCode).formatted(converted))
                                .contentTransition(.numericText())
                        } else if rates.snapshot == nil {
                            Text("匯率載入中…")
                        } else {
                            Text("—")
                        }
                    }
                    .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(brandGradient)
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
                    .animation(.snappy, value: converted)
                }
                Spacer()
                currencyMenu(code: $targetCode) {}
            }
        }
        .padding(18)
        .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.black.opacity(0.05))
        }
        .shadow(color: .black.opacity(0.08), radius: 16, y: 8)
    }

    private var locationSection: some View {
        HStack {
            Image(systemName: "location.fill")
                .foregroundStyle(brandGradient)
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
                Text(location.errorMessage.map { LocalizedStringKey($0) } ?? "依地點自動判斷幣別")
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
                        Label("\(info.code) \(info.localizedName)", systemImage: "checkmark")
                    } else {
                        Text("\(info.code) \(info.localizedName)")
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(Self.flag(for: code.wrappedValue))
                VStack(alignment: .leading, spacing: 0) {
                    Text(code.wrappedValue)
                        .font(.headline)
                    Text(CurrencyInfo.info(for: code.wrappedValue).localizedName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(red: 0.35, green: 0.5, blue: 0.95).opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var brandGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.25, green: 0.45, blue: 0.98),
                     Color(red: 0.10, green: 0.75, blue: 0.70)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    private static func flag(for code: String) -> String {
        let flags = [
            "TWD": "🇹🇼", "JPY": "🇯🇵", "USD": "🇺🇸", "EUR": "🇪🇺", "CNY": "🇨🇳",
            "HKD": "🇭🇰", "KRW": "🇰🇷", "THB": "🇹🇭", "VND": "🇻🇳", "SGD": "🇸🇬",
            "MYR": "🇲🇾", "PHP": "🇵🇭", "IDR": "🇮🇩", "AUD": "🇦🇺", "GBP": "🇬🇧",
            "CHF": "🇨🇭", "CAD": "🇨🇦", "NZD": "🇳🇿", "MOP": "🇲🇴", "AED": "🇦🇪",
            "INR": "🇮🇳", "TRY": "🇹🇷", "CZK": "🇨🇿", "PLN": "🇵🇱",
        ]
        return flags[code] ?? "💱"
    }

    /// 上架截圖用：以 -PriceTagDemo 啟動時載入示範價籤與結果
    private func seedDemoIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-PriceTagDemo"),
              image == nil else { return }
        image = Self.demoTagImage()
        candidates = [
            PriceCandidate(value: 300, rawText: "300", lineText: "税込 300円", score: 10),
            PriceCandidate(value: 278, rawText: "278", lineText: "本体価格 278円", score: 5),
        ]
        recognizedLines = [
            RecognizedLine(text: "おにぎり 塩むすび", height: 0.05),
            RecognizedLine(text: "税込 300円", height: 0.09),
            RecognizedLine(text: "本体価格 278円", height: 0.04),
        ]
        amountText = "300"
        sourceCode = "JPY"
        targetCode = "TWD"
        userPickedSource = true
    }

    private static func demoTagImage() -> UIImage {
        let size = CGSize(width: 1200, height: 760)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(red: 0.99, green: 0.96, blue: 0.84, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let center = NSMutableParagraphStyle()
            center.alignment = .center
            func draw(_ text: String, y: CGFloat, font: UIFont, color: UIColor) {
                (text as NSString).draw(
                    in: CGRect(x: 0, y: y, width: size.width, height: font.lineHeight + 10),
                    withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: center])
            }
            draw("おにぎり 塩むすび", y: 90, font: .systemFont(ofSize: 72, weight: .semibold),
                 color: UIColor(red: 0.35, green: 0.27, blue: 0.12, alpha: 1))
            draw("税込 300円", y: 250, font: .systemFont(ofSize: 170, weight: .bold),
                 color: UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1))
            draw("本体価格 278円", y: 520, font: .systemFont(ofSize: 64),
                 color: UIColor(red: 0.43, green: 0.37, blue: 0.24, alpha: 1))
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
                ocrErrorMessage = String(localized: "沒辨識到價格，請靠近一點、對準價籤再拍，或手動輸入金額。")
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
        formatter.locale = .current
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
