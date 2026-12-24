# BANFi_Mac

BANFi 廠商用工具的 Mac 版，從 iOS BANFi ONE 獨立出來的四個功能：

- **Power Output**：設定裝置輸出瓦數（單一 / CVD 五通道）
- **Lighting Settings**：產品切換、pin order、Dimmer CH1–5、色溫、Self Test
- **產品測試**：CH1–5 output slider、Start Self Test
- **Mesh Debugger**：Mac 自己建 test network，掃描並 provision 桌上裝置，自由送 Mesh message 看 response（支援 Config Message、Node Reset）

## 為什麼需要 DK

前三個功能在 iOS 上是把指令編碼進 iBeacon UUID 廣播。macOS 的 CoreBluetooth 不允許廣播 iBeacon / manufacturer data（實測三種方式都不行），所以改由外接 **nRF5340 DK** 廣播：Mac app 用 USB serial 把 UUID / major / minor 傳給 DK，DK 負責 BLE 廣播。韌體在 `banfi-beacon-dk/`。

Mesh Debugger 走 central 連線，不需要 DK。

## DK 韌體燒錄

`banfi-beacon-dk/` 已附預編譯 hex，不用裝 NCS 就能燒：

- `banfi-beacon-dk-app.hex`：application core
- `banfi-beacon-dk-net.hex`：network core

先裝 nrfutil（https://www.nordicsemi.com/Products/Development-tools/nRF-util），DK 用 USB 接上電腦後：

```
nrfutil install device
cd banfi-beacon-dk
nrfutil device program --firmware banfi-beacon-dk-net.hex --core Network --options chip_erase_mode=ERASE_ALL
nrfutil device program --firmware banfi-beacon-dk-app.hex --core Application --options chip_erase_mode=ERASE_ALL
nrfutil device reset
```

兩個 core 都要燒，順序 net 先、app 後。之後只改 app 韌體時，net core 不用重燒。

## 使用方式

1. DK 燒好 `banfi-beacon-dk` 韌體（app core + network core），USB 接上 Mac。
2. 開 BANFi_Mac，到「DK 控制」頁按「連接 DK」，看到 PONG 回覆代表連上。
3. 切到 Power Output / Lighting Settings / 產品測試 送指令；不選目標裝置就是廣播給所有裝置（Everyone）。
4. Mesh Debugger：按 Scan Unprovisioned 找未 provision 的裝置，Provision 後即可送 message。

## 建置需求

- Xcode（專案 deployment target macOS 27.0）
- NordicMesh 以本機 Swift Package 參照：`../IOS-BANFi-Mesh/submodules/IOS-nRF-Mesh-Library`，clone 後請把 IOS-BANFi-Mesh 放在同層目錄，或在 Xcode 裡改 package 路徑。
- DK 韌體：nRF Connect SDK v3.4.3，`west build -b nrf5340dk/nrf5340/cpuapp`（`sysbuild.conf` 已設定 network core HCI IPC）。

## DK serial 協定（115200 8N1，一行一指令）

- `B <uuid32hex> <major> <minor>`：開始 / 更新 iBeacon 廣播，回 `OK`
- `T`：廣播測試封包（名稱 BANFiDK + manufacturer data `FF FF` + "banfi-test"），回 `OK`
- `S`：停止廣播，回 `OK`
- `P`：回 `PONG`
