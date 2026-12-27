# 臺鐵誤點資料

每天約 65 次，從 TDX 讀取行駛中的臺鐵列車，整理成一個小型公開檔給「鐵上車」App 使用。

資料來源：交通部運輸資料流通服務平臺（TDX）、國營臺灣鐵路股份有限公司。誤點為列車最近一次回報，不代表抵達各站時的實際誤點。

## 設定（由帳號擁有者自己操作）

1. 在 GitHub 建立一個**公開**儲存庫，把這個資料夾的內容放進去，包含 `.github`。只放這個資料夾，不要放 App 原始碼。
2. 到儲存庫的 Settings → Secrets and variables → Actions → New repository secret，新增 `TDX_CLIENT_ID` 與 `TDX_CLIENT_SECRET`。金鑰只填在這裡，不要貼到檔案、對話或 Issue。
3. 同一個 TDX 帳號若有備用金鑰，可再新增 `TDX_CLIENT_ID_2`、`TDX_CLIENT_SECRET_2`，最多到 `_3`。它們共用同一份額度。
4. 到 Actions → TRA delays → Run workflow 手動執行一次。成功後會出現 `data` 分支，內有 `live/tra.json`。
5. App 使用的網址是 `https://raw.githubusercontent.com/帳號/儲存庫/data/live/tra.json`。這個網址不是密碼，可以提供給開發者。
6. 執行兩三天後，到 TDX 會員中心核對實際扣點，再決定是否調整次數。

## 保護

- 每月讀取達 2,800 次就停止，次數記在 `live/usage.json`。
- 讀取失敗或格式不符時保留上一份檔案。App 不採用超過 30 分鐘的誤點。
- GitHub 的排程可能延遲或略過。公開儲存庫 60 天沒有活動時排程會停用，需到 Actions 重新啟用。