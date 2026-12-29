<p align="center">
  <img src="docs/icon.png" width="120" alt="PriceTagA icon">
</p>

<h1 align="center">PriceTagA 價籤換算</h1>

<p align="center">
  <b>拍價籤，自動換算。</b><br>
  在國外超市看到價籤，不用打字、不用心算——拍一張照，立刻換算成台幣或其他貨幣。
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6853441755"><img src="https://img.shields.io/badge/App_Store-下載-0D96F6?logo=apple&logoColor=white" alt="App Store"></a>
  <a href="https://hhz-168.github.io/PriceTagA/"><img src="https://img.shields.io/badge/官方網頁-hhz--168.github.io-1abfb3" alt="Website"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-black?logo=apple" alt="iOS 17+">
  <img src="https://img.shields.io/badge/語系-12-blue" alt="12 languages">
  <img src="https://img.shields.io/badge/價格-免費-brightgreen" alt="Free">
</p>

<p align="center">
  <img src="docs/shot-zh.jpg" width="240" alt="繁體中文介面">
  <img src="docs/shot-en.jpg" width="240" alt="English UI">
  <img src="docs/shot-ja.jpg" width="240" alt="日本語UI">
</p>

## 功能

- 📷 **拍照辨識** — iOS 內建 Vision OCR 在裝置端辨識價格，照片不上傳。分得清含稅／未稅、總計／小計、單位價格、折扣（多國價籤關鍵字：日／中／韓／泰／越／英／德／法／西／義／印尼等）
- 📍 **定位判幣別** — 到日本自動日圓、到韓國自動韓元。手動選過幣別就記住，不會被定位覆寫
- 💱 **免費匯率** — 匯率 8 小時抓一次並快取，離線也能用上次的匯率換算，160+ 種貨幣
- 🌍 **12 語系** — 繁中、英文、日文、韓文、簡中、泰文、越南文、德文、法文、西文、義文、印尼文
- 🔒 **不收集資料** — 無帳號、無追蹤、無廣告。照片與定位只在手機上處理
- ⚡ **免 AI、免訂閱** — 不用 AI API、不用付費訂閱，免費使用

辨識結果會列出候選價格可點選，也可手動改金額；來源／目標幣別可一鍵交換。

## 隱私

- 照片只在裝置端 OCR，不上傳、不儲存
- 定位只在按下判斷（或已授權時開啟 app）取一次粗略位置判國家
- 唯一網路請求是抓匯率 JSON（不帶任何個人資料）

詳見 [PRIVACY.md](PRIVACY.md)。

## 匯率來源（免費、免 key）

1. 主來源：[ExchangeRate-API](https://www.exchangerate-api.com) open endpoint
   （`open.er-api.com/v6/latest/USD`，每日更新一次、含 TWD，條款要求在 app 內標示來源，已標示）
2. 備援：fawazahmed0 currency-api 的 CDN 靜態檔（jsDelivr，失敗再退 Cloudflare Pages 鏡像）

免費來源本身每日才更新一次，8 小時檢查是為了及時拿到新一天的資料，不是即時匯率。畫面上會顯示抓取時間。

## 技術

原生 SwiftUI，iOS 17+，iPhone only。價格挑選用三層規則評分：
通用訊號（字體大小、數字格式、金額量級）＋幣別訊號（依定位幣別比對符號、
無小數幣別不該有小數、該幣別常見金額範圍）＋多國語言關鍵字（含稅/未稅、總計/小計、單位價格）。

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
PriceTagATests/                PriceParser / 換算 / 快取邏輯測試
.github/workflows/ios.yml      GitHub Actions macOS runner 編譯 + 測試（免簽章）
.github/workflows/testflight.yml  手動觸發：簽章 + 上傳 TestFlight
docs/                          官方網頁（GitHub Pages）
store-metadata/                App Store 12 語系文案
```

Bundle ID `com.houzin.pricetaga`。

## Build

需要 Mac + Xcode 16+。沒有 Mac 也能走 GitHub Actions：
push 後 `ios.yml` 在 macOS runner 編譯 + 跑測試（免簽章）；
`testflight.yml` 手動觸發可簽章並上傳 TestFlight（需在 repo 設定 App Store Connect API secrets）。

## English

**PriceTagA** — snap a foreign price tag and get the price in your own currency.
On-device iOS Vision OCR reads the price (tax-included vs excluded included),
your location detects the local currency, and free exchange rates (cached 8 hours,
works offline) convert it instantly. No AI, no account, no tracking, no subscription.
12 languages. Free on the [App Store](https://apps.apple.com/app/id6853441755).

© 2026 HAO FU TECHNOLOGY CO., LTD.
