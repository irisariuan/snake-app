# Translations

The apps are in English, Simplified and Traditional Chinese, Japanese and
Korean. Each one follows the language of the system.

- The code holds the **English** text. It is the key of its translations.
- `zh-Hans.json`, `zh-Hant.json`, `ja.json`, `ko.json`: the translations.
  `app` has the texts of the apps, `core` those of the helper (snake-core),
  which always answers in English.
- `core.txt`: the helper's texts, one a line. snake-core has no list of
  them, so a new one there is added here by hand.
- `phrases.py` collects the texts from the code and writes the files each
  app reads. They are committed: a build needs no Python.

A text has `{0}`, `{1}`, … where values go. A translation may put them in
another order. A text without a translation shows in English.

## A new text

1. Write it in English and mark it:

   | | |
   |---|---|
   | Swift, in SwiftUI | `Text("Turn On")`, `Button("Cancel")`, `.help("…")`: nothing to do |
   | Swift, a `String` | `tr("Delete “\(name)”?")` |
   | Windows | `Tr.T("Cancel")`, `Tr.F($"Delete {name}?")` |
   | Android | `tr("Delete {0}?", name)`; `mark("…")` where it is kept and `tr` where it is shown |
   | Text from the helper | `said(text)`, `Tr.Said(text)` |

   Whole sentences only: another language has another order.
2. `python3 i18n/phrases.py --missing` prints what has no translation.
3. Add it to the four language files, then run `python3 i18n/phrases.py`.

Run `python3 i18n/phrases.py --check` before a pull request (CI does not). It fails when a translation is
missing or no longer used, when its values are not those of the English
text, when a file was not written again, and when a text that looks like
one people read is not marked. Something nobody reads goes in `NOT_TEXTS`
in `phrases.py`.

## Words we use

| English | 简体中文 | 繁體中文 | 日本語 | 한국어 |
|---|---|---|---|---|
| Snake App | Snake App | Snake App | Snake アプリ | Snake 앱 |
| Snake Client | Snake 客户端 | Snake 用戶端 | Snake クライアント | Snake 클라이언트 |
| Snake Server | Snake 服务器 | Snake 伺服器 | Snake サーバー | Snake 서버 |
| Snake router | Snake 路由器 | Snake 路由器 | Snake ルーター | Snake 라우터 |
| saved router | 已保存的路由器 | 已儲存的路由器 | 保存したルーター | 저장된 라우터 |
| Alone | 单独 | 單獨 | 単独 | 단독 |
| With My Router | 与我的路由器协作 | 與我的路由器協作 | 自分のルーターと連携 | 내 라우터와 함께 |
| device (not "client") | 设备 | 裝置 | デバイス | 기기 |
| home device (sync) | 家庭设备 | 家庭裝置 | ホームデバイス | 홈 기기 |
| policy | 策略 | 策略 | ポリシー | 정책 |
| tunnel | 隧道 | 通道 | トンネル | 터널 |
| kill switch | 断网保护 | 斷網保護 | キルスイッチ | 킬 스위치 |
| leak protection | 防泄漏 | 防洩漏 | 漏洩防止 | 유출 방지 |
| helper | 辅助程序 | 輔助程式 | ヘルパー | 도우미 |
| profile (a set of policies) | 方案 | 方案 | プロファイル | 프로필 |
| profile (a VPN file) | 配置文件 | 設定檔 | プロファイル | 프로필 |
| directly | 直连 | 直接連線 | 直接 | 직접 |
| pin | 指纹 | 指紋 | ピン | 핀 |
| lookup | 查询 | 查詢 | 検索 | 조회 |
| meeting point (Krait) | 会合点 | 會合點 | 待ち合わせポイント | 만남 지점 |

What each name means, and which word not to use, is in
[GLOSSARY.md](../GLOSSARY.md).

Names stay as they are: Snake, Snakey, WireGuard, OpenVPN, Mamba, Krait,
Cobra, Viper, Boa. So do the words people type in rules (`app:`, `route=false`).
