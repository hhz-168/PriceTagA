# PriceTagA 價籤換算

原生 SwiftUI iOS app：拍國外價籤，用 iOS 內建 Vision OCR 辨識價格，
依所在地判斷幣別，換算成台幣（或其他幣別）。**完全不用 AI、不上傳照片。**

## 功能

- **拍照 / 相簿選圖** → Vision（`VNRecognizeTextRequest`）裝置端 OCR
- **價格挑選**：一張價籤常有多個數字（未稅/含稅、單位價格、折扣），
  用規則評分排序，自動選最可能的，其餘列成候選可點選，也可手動改金額。
  評分分三層：通用訊號（字體大小、數字格式、金額量級）+
  幣別訊號（依定位幣別比對符號、無小數幣別不該有小數、該幣別常見金額範圍）+
  多國語言關鍵字（含稅/未稅、總計/小計、單位價格，涵蓋日/中/韓/泰/越/英/德/法/西/義等）
- **地點判幣別**：定位一次 → 反查國家 → 對應幣別（只判國家，不持續追蹤）；
  手動選過幣別後不會被定位覆寫，定位失敗可手動選
- **匯率 8 小時快取**：開 app / 回到前景時檢查，超過 8 小時才上網抓，
  抓不到就沿用舊快取（離線也能換算），也可手動立即更新
- **目標幣別**預設台幣，可換其他幣別；來源/目標可一鍵交換

## 匯率來源（免費、免 key）

1. 主來源：[ExchangeRate-API](https://www.exchangerate-api.com) open endpoint
   （`open.er-api.com/v6/latest/USD`，每日更新一次、含 TWD，條款要求在 app 內標示來源，已標示）
2. 備援：fawazahmed0 currency-api 的 CDN 靜態檔（jsDelivr，失敗再退 Cloudflare Pages 鏡像）

注意：免費來源本身每日才更新一次，8 小時檢查是為了及時拿到新一天的資料，
不是即時匯率。畫面上會顯示抓取時間。

## 專案結構

```
PriceTagA/
  PriceTagAApp.swift
  ContentView.swift            主畫面
  Models/Currency.swift        幣別清單、國家→幣別對照、金額格式
  Services/
    PriceOCRService.swift      Vision OCR
    PriceParser.swift          從 OCR 文字挑價格（規則評分）
    ExchangeRateService.swift  匯率抓取 + 8 小時快取 + 換算
    LocationCurrencyService.swift  定位判幣別
  Views/CameraPicker.swift     相機
PriceTagATests/          PriceParser / 換算 / 快取邏輯測試
.github/workflows/ios.yml      GitHub Actions macOS runner 編譯 + 測試（免簽章）
```

需求：iOS 17+、Xcode 16+（本機 build 需要 Mac）。
Bundle ID 暫定 `com.houzin.pricetaga`，上架前可改。

## Build 與上 TestFlight

這台開發機（Linux/Windows）跑不了 Xcode，流程走 GitHub：

1. 推上 GitHub repo → Actions 自動在 macOS runner 編譯 + 跑測試（免簽章，驗證程式可編譯）
   - 注意：private repo 的 macOS runner 分鐘數計費倍率較高，public repo 免費
2. 要裝到 iPhone 實測：需要簽章 + TestFlight。在 repo 設定 Apple 簽章 secrets
   （iOS distribution 憑證 + provisioning profile，或用 App Store Connect API key 自動簽章），
   再加 archive/upload workflow
3. App Store 上架：App Store Connect 建 app、填隱私標籤
   （定位只用於判幣別、照片不上傳、無追蹤）、截圖、審查

## 隱私

- 照片只在裝置端 OCR，不上傳、不儲存
- 定位只在按下判斷（或已授權時開啟 app）取一次粗略位置判國家
- 唯一網路請求是抓匯率 JSON（不帶任何個人資料）
