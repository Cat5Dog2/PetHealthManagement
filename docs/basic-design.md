# うちの子健康カルテ 基本設計書

- 文書名：うちの子健康カルテ 基本設計書
- バージョン：1.0
- 作成日：2026-01-13
- 作成者：Cat5Dog2
- 想定読者：開発者本人、レビュー担当者

---

## 1. 前提・対象範囲

### 1.1 前提（要件との整合）
- 前提要件：**「うちの子健康カルテ 要件定義書 v1.0」**
- 未ログインユーザーは機能画面へアクセスできず、ログイン画面へリダイレクト（Cookie 認証の既定動作）。
- 公開（`IsPublic`）は「**ログイン済みユーザー同士のみ共有**」（未ログイン公開は行わない）。
- 画像は **`wwwroot` 外**に保存し、認可付きエンドポイント **`GET /images/{imageId}`** 経由で配信（デフォルト画像のみ静的配信）。
- 健康ログの日時は **`RecordedAt`（`DateTimeOffset(+09:00)`）** を採用。
- ペットの公開状態 `IsPublic` の既定値は **true（公開）**。

### 1.2 実装技術
- .NET 10 (LTS) / ASP.NET Core MVC
- C# 14
- Entity Framework Core 10
- ASP.NET Core Identity

### 1.3 対象プラットフォーム・インフラ
- 開発環境：Windows
- 本番アプリホスト：Azure App Service（Linux、built-in .NET スタック）
- Web サーバ：Kestrel
- 通信：HTTPS（TLS）
  - 開発：`dotnet dev-certs https` を利用
- DB：RDB（EF Core + マイグレーション）
- 画像ストレージ：ファイルシステム（`StorageRoot` 配下、`wwwroot` 外）
- 機密情報（ConnectionStrings / StorageRoot 等）
  - ユーザーシークレット / 環境変数で管理（リポジトリへはコミットしない）

#### 1.3.1 App Service プラットフォーム決定
- 本アプリは **Azure App Service on Linux** を正とする。
- ポートフォリオ公開の初期構成では **Free F1** を使う。
  - 無料枠で公開できることを優先し、SLA、スケールアウト、独自ドメインは前提にしない。
  - 独自ドメイン、常時安定稼働、保存容量増加が必要になったら Basic 以上へ上げる。
- 理由
  - アプリは ASP.NET Core / .NET 10 であり、ASP.NET Framework や Windows 固有 API に依存していない。
  - 画像ストレージは `Path` ベースのファイルシステム抽象化で実装されており、OS 固有のパスに依存しない。
  - CI は `ubuntu-latest` を使っており、Linux ホスト前提との整合が取りやすい。
- デプロイ前に App Service の Linux built-in stack が `.NET 10` を選べることを確認する。未対応の場合は self-contained publish か、対応済み LTS へのターゲット変更を別タスクで判断する。
- Windows App Service は、ASP.NET Framework や Windows 固有依存が必要になった場合の例外選択肢とする。
- この決定は「画像保存を App Service のファイルシステムで継続するか」「Blob へ移行するか」までは確定しない。画像ストレージの長期方針は別タスクで扱う。

#### 1.3.2 本番 DB プラットフォーム決定
- 本番 DB は **Azure SQL Database の single database** を正とする。
- ポートフォリオ公開の初期構成では **Azure SQL Database free offer** を第一候補にする。
  - 月 100,000 vCore 秒、32GB data、32GB backup の無料枠内に収める。
  - 無料枠超過時の挙動は **Auto-pause the database until next month** を選び、課金継続を避ける。
- 商用本番や常時安定稼働へ移す場合は、購入モデル **vCore-based**、サービス階層 **General Purpose**、compute model **Provisioned** を再評価する。
- 理由
  - アプリは単一の `ApplicationDbContext` を前提にした小規模 Web アプリであり、elastic pool や Managed Instance を前提にする要件がない。
  - EF Core は `UseSqlServer` を使っており、開発の LocalDB と本番の Azure SQL Database で同じ SQL Server 系エンジンを前提にできる。
  - Azure SQL Database では single database が基本のデプロイ選択肢で、Microsoft は vCore-based の購入モデルを推奨している。
  - ポートフォリオ用途では、初回接続の再開待ちよりも月額コスト抑制を優先する。
- 将来、コスト最適化や利用状況に応じて General Purpose Provisioned / elastic pool / zone redundancy を再評価できる前提とする。
- 既存無料オファーで超過課金を有効にした環境の費用抑制では、DB を移行せず Serverless を維持する。無人時の定期 DB 接続を廃止し、最小 vCore と自動一時停止までの遅延を抑える。設定・消費量確認の正本は README の「既存DBを維持して費用を抑える運用」とする。無料枠内への収束は実測で確認する。

#### 1.3.2.1 Azure コスト管理方針
- Azure リソースを作る前に **Cost Management の Budget Alert** を作成する。
  - 初期値の目安は月 500 円から 1,000 円とし、50%、80%、100% で通知する。
- App Service Free F1 と Azure SQL Database free offer を使っても、Key Vault、Storage Account、Application Insights、通信量などは小額の従量課金が発生し得る。
- ポートフォリオ初期公開では Application Insights の接続文字列を未設定にし、必要になった時だけ低サンプリングで有効化する。

#### 1.3.3 本番機密情報の管理方式決定
- 本番の機密情報は **Azure Key Vault を正**とする。
- App Service 側には機密値そのものを置かず、**Key Vault reference を使った app settings / connection strings** を置く。
- App Service には **system-assigned managed identity** を有効化し、Key Vault にはその ID に対して secrets の読み取り権限のみを付与する。
- `ConnectionStrings__DefaultConnection` や `SiteBasicAuth__Password` のような機密値は Key Vault reference 経由で渡す。
- `Storage__RootPath` のような **非機密設定は App Service 構成に平文で置く**。Key Vault には入れない。
- 理由
  - Microsoft は機密値の保管先として Key Vault を案内しており、App Service からは Key Vault reference を使ってコード変更なしで参照できる。
  - 非機密な構成値まで Key Vault に入れると運用が過剰になるため、このアプリでは「機密値のみ Key Vault、その他は App Service 構成」で分離する。
  - Key Vault reference は secret rotation に追従でき、App Service 側の managed identity と組み合わせることで資格情報の埋め込みを避けられる。
- 環境ごとに Key Vault を分け、production 用シークレットは production 用 vault に閉じる。

#### 1.3.4 本番画像ストレージ方針決定
- 初期リリース時点の画像保存先は **Azure App Service on Linux の `/home` 配下**を正とする。
- `Storage__RootPath` には、デプロイ成果物の配置先とは分離した **`/home` 配下の専用ディレクトリ**を与える（例：`/home/pethealth-storage`）。
- 当面は既存の `FileSystemImageStorageService` をそのまま使い、**Blob のストレージマウントは採用しない**。
- 将来 Blob へ移行する場合は、App Service へのマウントではなく **`IImageStorageService` の実装差し替えで Azure Blob Storage を直接使う**方針とする。
- 理由
  - 現在の画像保存は `IImageStorageService` を通したファイルシステム実装で完結しており、初期リリースではコード変更なしで運用に乗せやすい。
  - Linux App Service のバックアップ対象には `/home` 配下のコンテンツが含まれるため、小規模運用の初期構成として扱いやすい。
  - App Service の Azure Storage mount では **Azure Blob mount が read-only** のため、このアプリのアップロード・削除ワークロードにそのままは使えない。
  - custom-mounted Azure Storage は App Service バックアップに含まれないため、単純な mount 置き換えだけでは運用がかえって複雑になる。
- 次を満たしたら Azure Blob Storage への移行を再評価する。
  - App Service のファイルシステム容量やバックアップ時間が運用上の制約になる
  - 画像のライフサイクル管理、CDN、他サービス共有が必要になる
  - インスタンス増加や将来の構成変更に対して、画像を App Service から独立させたい

#### 1.3.5 DataProtection キー永続化方針決定
- Staging / Production の DataProtection キーリングは **Azure Blob Storage に永続化**し、**Azure Key Vault key で at-rest 保護**する。
- App Service の既定 `%HOME%/ASP.NET/DataProtection-Keys` には依存しない。
- `SetApplicationName` は **`PetHealthManagement.Web`** を正とし、同一アプリの全デプロイ先で揃える。
- App Service では **system-assigned managed identity** を使い、DataProtection 用 blob と Key Vault key へアクセスする。
- 設定値は次を使う。
  - `DataProtection__ApplicationName=PetHealthManagement.Web`
  - `DataProtection__BlobUri=https://<storage-account>.blob.core.windows.net/<container>/keys.xml`
  - `DataProtection__KeyVaultKeyIdentifier=https://<vault-name>.vault.azure.net/keys/data-protection`
  - `DataProtection__ManagedIdentityClientId` は user-assigned managed identity を使う場合のみ任意で指定する。
- 理由
  - App Service 既定の DataProtection キーリングは同一 deployment slot 内では共有されるが、slot をまたいで共有されないため、slot swap 時に既存 Cookie を復号できずログアウトが発生しうる。
  - App Service 既定の保存先では keys が **at rest で保護されない**ため、明示的に保護方式を追加したい。
  - ASP.NET Core の公式ガイダンスは、共有キーリングが必要な Azure 環境で **Blob Storage + Key Vault** の組み合わせを案内している。
  - `ProtectKeysWithAzureKeyVault` を使う場合は自動の保存先推定に頼らず、`PersistKeysToAzureBlobStorage` を明示する。
- managed identity には少なくとも次の権限を付与する。
  - DataProtection 用 blob への読み書き権限
  - Key Vault key への `Get` / `Wrap Key` / `Unwrap Key`
- Key Vault key の自動ローテーションを有効にする場合、`DataProtection__KeyVaultKeyIdentifier` には **versionless key identifier** を使い、期限切れ key も削除せず保持する。

### 1.4 本書の範囲
- 画面/URL/Controller、ViewModel、DB設計（実装イメージ）、画像アップロード・保存・配信、削除フロー、バリデーション、エラー/ログ方針。
- UI の色・レイアウトの細部、E2E テスト設計は対象外。ただし第1段階UI刷新では、正式アプリ名、モバイルファースト方針、既存機能に限定したナビゲーション方針を本書の正とする。

---

## 2. システム構成・アーキテクチャ

### 2.1 レイヤ構成
- Presentation：MVC（Controller / View / ViewModel）
- Application：ユースケース（サービスクラス）
- Domain：エンティティ（EF Core）
- Infrastructure：DB（RDB）、画像ストレージ（ファイルシステム：将来 Blob へ差替え可能）

### 2.2 プロジェクト構成（案）
- `/Controllers`
  - `HomeController`
  - `MyPageController`
  - `PetsController`
  - `HealthLogsController`
  - `ScheduleItemsController`
  - `VisitsController`
  - `ImagesController`
  - `AccountController`（プロフィール/削除などの拡張）
- `/Areas/Admin/Controllers`
  - `UsersController`
- `/Models`（EF Core エンティティ）
- `/ViewModels`（画面ごとの DTO）
- `/Services`
  - `IImageService`（検証/加工/容量判定/DB連携）
  - `IImageStorageService`（保存/取得/削除：ファイルシステム実装）
  - `IUserDataDeletionService`（ユーザー削除）
  - `AuthorizationHelper`（所有者チェック・参照元辿り）
  - `IGuestAccountService`（ゲストの作成とサンプルデータ）
  - `GuestAccountCleanupService` / `GuestAccountCleanupWorker`（期限切れゲストの自動削除）
- `/wwwroot/images/default`（デフォルト画像のみ）
- `/Data`
  - `ApplicationDbContext`（Identity + アプリテーブル）

---

## 3. URL・コントローラ設計

### 3.1 主な URL 一覧
| 機能 | HTTP | URL | Controller / Action | 認可 |
|---|---:|---|---|---|
| トップ | GET | `/` | `HomeController.Index` | 匿名可（ログイン済みは `/MyPage` へ 302） |
| 共通エラー | GET | `/Error/{statusCode}` | `ErrorController.Index` | 匿名可 |
| ログアウト | POST | `/Identity/Account/Logout` | `Areas.Identity.AccountController.Logout` | 匿名可（antiforgery 必須。`returnUrl` はローカルのみ、既定は `/`） |
| MyPage | GET | `/MyPage` | `MyPageController.Index` | 認証必須 |
| プロフィール編集 | GET/POST | `/Account/EditProfile` | `AccountController.EditProfile` | 認証必須 |
| ゲストログイン | POST | `/Identity/Account/GuestLogin` | `Areas.Identity.AccountController.GuestLogin` | 匿名可（antiforgery 必須、IP 単位のレート制限。ログイン済みは作成せず 302。3.4 参照） |
| パスワード変更 | GET/POST | `/Identity/Account/Manage/ChangePassword` | Identity 標準 | 認証必須（ゲストは 403） |
| アカウント削除（確認） | GET | `/Account/Delete` | `AccountController.Delete` | 認証必須 |
| アカウント削除（実行） | POST | `/Account/DeleteConfirmed` | `AccountController.DeleteConfirmed` | 認証必須 |
| ペット一覧（公開検索） | GET | `/Pets?page={page}` | `PetsController.Index` | 認証必須 |
| ペット詳細 | GET | `/Pets/Details/{petId}` | `PetsController.Details` | 認証必須 |
| ペット作成 | GET/POST | `/Pets/Create` | `PetsController.Create` | 認証必須 |
| ペット編集 | GET/POST | `/Pets/Edit/{petId}` | `PetsController.Edit` | 認証必須（所有者のみ） |
| ペット削除 | POST | `/Pets/Delete/{petId}` | `PetsController.Delete` | 認証必須（所有者のみ） |
| 健康ログ一覧 | GET | `/HealthLogs?petId={petId}&page={page}` | `HealthLogsController.Index` | 認証必須（所有者のみ） |
| 記録ペット選択 | GET | `/HealthLogs/Record` | `HealthLogsController.Record` | 認証必須（自分のペットのみ。0匹→ペット登録へ、1匹→作成へ302） |
| 健康ログ詳細 | GET | `/HealthLogs/Details/{healthLogId}` | `HealthLogsController.Details` | 認証必須（所有者のみ） |
| 健康ログ作成 | GET/POST | `/HealthLogs/Create?petId={petId}` | `HealthLogsController.Create` | 認証必須（所有者のみ） |
| 健康ログ編集 | GET/POST | `/HealthLogs/Edit/{healthLogId}` | `HealthLogsController.Edit` | 認証必須（所有者のみ） |
| 健康ログ削除 | POST | `/HealthLogs/Delete/{healthLogId}` | `HealthLogsController.Delete` | 認証必須（所有者のみ） |
| 予定一覧 | GET | `/ScheduleItems?petId={petId}&page={page}` | `ScheduleItemsController.Index` | 認証必須（所有者のみ） |
| 予定詳細 | GET | `/ScheduleItems/Details/{scheduleItemId}` | `ScheduleItemsController.Details` | 認証必須（所有者のみ） |
| 予定作成 | GET/POST | `/ScheduleItems/Create?petId={petId}` | `ScheduleItemsController.Create` | 認証必須（所有者のみ） |
| 予定編集 | GET/POST | `/ScheduleItems/Edit/{scheduleItemId}` | `ScheduleItemsController.Edit` | 認証必須（所有者のみ） |
| 予定削除 | POST | `/ScheduleItems/Delete/{scheduleItemId}` | `ScheduleItemsController.Delete` | 認証必須（所有者のみ） |
| 予定完了トグル | POST | `/ScheduleItems/SetDone/{scheduleItemId}` | `ScheduleItemsController.SetDone` | 認証必須（所有者のみ） |
| 通院履歴一覧 | GET | `/Visits?petId={petId}&page={page}` | `VisitsController.Index` | 認証必須（所有者のみ） |
| 通院履歴詳細 | GET | `/Visits/Details/{visitId}` | `VisitsController.Details` | 認証必須（所有者のみ） |
| 通院履歴作成 | GET/POST | `/Visits/Create?petId={petId}` | `VisitsController.Create` | 認証必須（所有者のみ） |
| 通院履歴編集 | GET/POST | `/Visits/Edit/{visitId}` | `VisitsController.Edit` | 認証必須（所有者のみ） |
| 通院履歴削除 | POST | `/Visits/Delete/{visitId}` | `VisitsController.Delete` | 認証必須（所有者のみ） |
| 画像配信（統一） | GET | `/images/{imageId}` | `ImagesController.Get` | 認証必須 |

- ログイン・新規登録（`/Identity/Account/Login`・`/Identity/Account/Register`）、ログアウト、アカウント管理（`/Identity/Account/Manage` 配下）は `Areas/Identity` のコントローラーで提供する。
- `AddDefaultIdentity` が同梱する Identity UI の既定ページ（Razor Pages）は使わず、Razor Pages をマップしない。上記以外の `/Identity/Account/*`（外部ログイン、二要素認証の設定、パスワードリセット、メール確認など）は 404 とする（要件 FR-080）。

### 3.2 管理者（Admin Area）
| 機能 | HTTP | URL | Controller / Action | 認可 |
|---|---:|---|---|---|
| ユーザー一覧 | GET | `/Admin/Users` | `Areas.Admin.UsersController.Index` | Admin |
| ユーザー削除 | POST | `/Admin/Users/Delete/{id}` | `Areas.Admin.UsersController.Delete` | Admin |

### 3.3 戻り先 URL（returnUrl）共通仕様
- 未ログインで保護URLへアクセスした場合、ログイン画面へリダイレクトし、ログイン後は `returnUrl` に戻る。
- 登録／編集／削除／トグル更新等の POST 後の遷移先は `returnUrl` を優先できること。
- `returnUrl` は hidden フィールドまたはクエリとして受け取り、**ローカル URL のみ許可**する（`Url.IsLocalUrl(returnUrl)` 等で検証）。
  - 不正／未指定の場合は安全な既定遷移先へフォールバックする（例：一覧へ戻す）。
- 一覧（Index）→編集（Edit）等の導線では、遷移元の一覧URL（`page`/検索条件含む）を `returnUrl` として引き回す。

#### 3.3.1 予定完了トグル（SetDone）の注意
- `POST /ScheduleItems/SetDone/{scheduleItemId}`
  - 受け取り：`isDone`（必須）、`page`（任意）、`returnUrl`（任意）
  - 遷移：`returnUrl` が有効ならそこへ、無効なら一覧（`page` を維持）へ戻す。
- `petId` はクライアント改ざん可能なため、**サーバ側で `scheduleItemId` から PetId を復元**し、所有者チェックを行う。

### 3.4 ゲストログイン（お試し利用）
- `POST /Identity/Account/GuestLogin`（`Areas.Identity.AccountController.GuestLogin`、`[AllowAnonymous]`）
  - CSRF 対策は既存のグローバル antiforgery フィルタで行う。
  - レート制限ポリシー `GuestLogin`：IP 単位（`HttpContext.Connection.RemoteIpAddress`）の固定窓で **10 分に 5 回**。超過時の 429 は既存の `OnRejected`（`Retry-After` 付き、`/Error/429` 表示）を使う。
  - `GuestLogin:Enabled` が false の場合は 404。
  - ログイン済み（ゲストを含む）の場合は、ゲストを作らずに `returnUrl`（ローカル URL のみ）または `/MyPage` へ 302。
  - 成功時は 302 で `returnUrl`（ローカル URL のみ）または `/MyPage`。
- ゲストユーザー（`IGuestAccountService.CreateAsync`）
  - Identity ユーザーとして作る：UserName `guest-{Guid:N}`、メールアドレス・パスワードなし、表示名「ゲスト」。
  - ユーザー claim `pethealth:guest-expires-at` に有効期限（作成から 8 時間、UTC の ISO 8601「O」形式）を持たせ、ゲストの識別にも使う。スキーマは変更しない。
  - サンプルデータ：管理者用デモペット（こむぎ・ルナ・まめ と健康ログ・予定・通院履歴。`DemoPetCatalog`）を `IsPublic = false` で作る。画像は作らない。
  - ユーザー・claim・サンプルデータは 1 回の `SaveChanges`（`UserManager.CreateAsync` の保存）でまとめて保存する。途中で失敗しても一部だけ残らず、再試行する実行戦略とも両立する。
- サインイン：`SignInManager.SignInAsync` で、`IsPersistent = false`、`AllowRefresh = false`、`ExpiresUtc = 有効期限` を指定する（延長しない）。
- 設定：`GuestLogin:Enabled`（ボタンの表示と POST の受付）、`GuestLogin:CleanupEnabled`（自動削除。10.5 参照）。`appsettings.json` の既定はどちらも true。
- 認可と表示の制限は 6.4、自動削除は 10.5 を参照。

---

## 4. 画面設計（概要）

### 4.0 共通UI方針（第1段階）
- ユーザー向けアプリ名は **「うちの子健康カルテ」** を表示する。
- スマホ幅を主対象にしたモバイルファーストUIとし、PC幅では読みやすい最大幅を持つレスポンシブ表示にする。
- 認証済みユーザーの主要導線は、モバイル幅（768px未満）では下部ナビ（ホーム/ペット/記録/設定。アイコン+ラベル、現在地表示付き）、768px以上では上部ヘッダで提供する。
- ログイン済みユーザーが `/` にアクセスした場合は `/MyPage` へリダイレクトし、入口を一本化する。
- POST 成功後は TempData（キー `AppStatusMessage`。Identity 管理画面の `StatusMessage` と衝突しない専用キー）による共通ステータスアラートで結果をフィードバックする。アラートは数秒後に自動で閉じる。
- OS のダークモード（`prefers-color-scheme: dark`）に追従した配色を提供する。
- CSP の `script-src` は `'self'` のみとし、確認ダイアログ・自動送信は `data-confirm` / `data-autosubmit` 属性 + `site.js` のイベントデリゲーションで実装する（inline handler 禁止）。
- 削除系の操作は必ず確認ダイアログを挟む。アカウント削除の導線はプロフィール編集画面内の危険領域に置く。
- ページャは「前へ / 現在ページ・総ページ / 次へ」形式とする。一覧カードでは値が空の項目は表示しない。
- PWA 対応として `manifest.webmanifest`、`theme-color`、各種アイコン（192/512/maskable/apple-touch-icon）を配信し、ホーム画面追加に対応する。
- 第1段階のナビゲーションは既存機能への導線に限定し、健康分析、月間カレンダー、通知設定、データバックアップ、利用規約、アプリについて等の未実装画面は追加しない（体重推移の簡易グラフは健康ログ一覧内の表示として提供する）。
- MyPage は内部URLとして `/MyPage` を維持し、ユーザー向けには「ホーム」または「設定」相当の画面として表現してよい。
- 未ログインの Home とログイン画面に「ゲストとして試す」（POST フォーム。「登録不要」「8時間後に自動削除」の注記付き）を置く。ポートフォリオのデモリンクはトップを指すため、Home のボタンを主導線とする。
- ゲストでログイン中は、共通レイアウトにゲスト用バナーを表示し、削除予定時刻を日本時間（`TimeSpan.FromHours(9)`）で示す。

### 4.1 MyPage（/MyPage）
- 自分のプロフィール（表示名、メール、アバター）を表示
- 自分のペット一覧（自分のみ）を表示
- アバター/ペット画像は `/images/{imageId}` またはデフォルト画像を表示

### 4.2 ペット一覧（/Pets）
- ページング：10件/ページ（クエリ `page`、1 始まり。未指定／非数／0 以下は 1）
- ソート：`UpdatedAt` 降順（なければ `CreatedAt` 降順）
- 検索条件：名前キーワード（部分一致）、種別（10択、未指定=すべて）
- 表示対象：
  - 自分のペット（公開/非公開問わず）
  - 他ユーザーの公開ペット（`IsPublic=true`）

### 4.3 ペット詳細（/Pets/Details/{petId}）
- 自分のペット：常に閲覧可
- 他ユーザーのペット：`IsPublic=true` の場合のみ閲覧可（`IsPublic=false` は 404）
- オーナーのみ：編集/削除、健康ログ/予定/通院履歴への導線を表示
  - 他ユーザーが `/Pets/Edit/{petId}` 等へ直接アクセスした場合も、存在秘匿のため原則 404

### 4.4 健康ログ（/HealthLogs）
- 所有者のみアクセス可（非所有者は 404：存在秘匿）
- 一覧：`RecordedAt` 降順、10件/ページ（クエリ `page`、1 始まり。未指定／非数／0 以下は 1）
- 一覧上部（1ページ目のみ）に体重推移グラフ（インラインSVG）を表示：体重（`WeightKg`）2件以上で表示、直近最大20件。体重2件未満でログがある場合は案内文を表示
- **記録ペット選択（記録ハブ）：`/HealthLogs/Record`**。下部ナビ「記録」の遷移先。自分のペットが0匹ならペット登録へ、1匹なら健康ログ作成へ302、2匹以上で選択画面（ペットごとに健康ログ/予定/通院の作成リンク）を表示
- **詳細：`/HealthLogs/Details/{healthLogId}`（表示専用）**。一覧から遷移し、編集・削除へ導線を提供
- 登録・編集：`RecordedAt` 必須（`DateTimeOffset +09:00`）
- 便の様子（`StoolCondition`）はセレクト入力（未選択/良好/普通/軟便/下痢/血便/便秘。選択肢外の既存値は編集時に保持）
- 画像：最大10枚（既存＋追加の合算）、ユーザー合計100MB制限、EXIF除去+向き正規化
  - 詳細画面では画像サムネ一覧→クリックで拡大表示（`GET /images/{imageId}`）

### 4.5 予定（/ScheduleItems）
- 所有者のみアクセス可（非所有者は 404：存在秘匿）
- 一覧：`DueDate` 昇順、10件/ページ（クエリ `page`、1 始まり。未指定／非数／0 以下は 1）
- **詳細：`/ScheduleItems/Details/{scheduleItemId}`（表示専用）**。一覧から遷移し、編集・削除へ導線を提供
- 種別（`Type`）は固定値推奨：`Vaccine` / `Medicine` / `Visit` / `Other`
- `IsDone`（完了フラグ）の切り替えを提供
  - 一覧上のトグル：`POST /ScheduleItems/SetDone/{scheduleItemId}`（`isDone` 必須、`page`/`returnUrl` 任意）

### 4.6 通院履歴（/Visits）
- 所有者のみアクセス可（非所有者は 404：存在秘匿）
- 一覧：`VisitDate` 降順、10件/ページ（クエリ `page`、1 始まり。未指定／非数／0 以下は 1）
- **詳細：`/Visits/Details/{visitId}`（表示専用）**。一覧から遷移し、編集・削除へ導線を提供
- 画像：最大10枚（既存＋追加の合算）、ユーザー合計100MB制限
  - 詳細画面では画像サムネ一覧→クリックで拡大表示（`GET /images/{imageId}`）

### 4.7 管理者（/Admin/Users）
- Admin のみアクセス可
- ユーザー一覧表示、ユーザー削除（関連データ＋画像含む）
- Admin でも他ユーザーの健康ログ等を「閲覧できる」特権は持たない（削除操作のみ）

---

## 5. ViewModel 設計（例）

### 5.1 共通：Species（種別）コードと表示名
- 入力・検索・保存は **内部値（固定文字列）**
- 表示は内部値→表示名へ変換（表示名変更があっても内部値は変えない）

| 表示名 | 内部値 |
|---|---|
| 犬 | `DOG` |
| 猫 | `CAT` |
| ハムスター・モルモット | `HAMSTER_GUINEA_PIG` |
| うさぎ | `RABBIT` |
| その他の哺乳類 | `OTHER_MAMMAL` |
| 小鳥 | `BIRD` |
| お魚 | `FISH` |
| 亀 | `TURTLE` |
| 爬虫類・両生類 | `REPTILE_AMPHIBIAN` |
| 昆虫 | `INSECT` |

> 変換は `SpeciesCatalog`（Dictionary）としてアプリ側に固定実装。

### 5.2 MyPage
```csharp
public class MyPageViewModel
{
    public string DisplayName { get; set; }
    public string Email { get; set; }
    public string AvatarUrl { get; set; } // /images/{imageId} or /images/default/...
    public List<MyPetSummaryViewModel> Pets { get; set; } = new();
}

public class MyPetSummaryViewModel
{
    public int PetId { get; set; }
    public string Name { get; set; }
    public string SpeciesLabel { get; set; }
    public string PhotoUrl { get; set; }
    public bool IsPublic { get; set; }
}
```

### 5.3 ペット検索
```csharp
public class PetSearchViewModel
{
    public string? NameKeyword { get; set; }
    public string? SpeciesFilter { get; set; } // null/empty=すべて, DOG/CAT/...（Speciesコード）
    public int Page { get; set; } = 1;
    public int PageSize { get; set; } = 10;
    public int TotalCount { get; set; }
    public List<PetListItemViewModel> Pets { get; set; } = new();
}

public class PetListItemViewModel
{
    public int PetId { get; set; }
    public string Name { get; set; }
    public string SpeciesLabel { get; set; }
    public string? Breed { get; set; }
    public string OwnerDisplayName { get; set; }
    public string PhotoUrl { get; set; }
    public bool IsPublic { get; set; }
    public bool IsOwner { get; set; }
}
```

### 5.4 健康ログ編集（画像あり）
```csharp
public class HealthLogEditViewModel
{
    public int? HealthLogId { get; set; } // Create は null
    public int PetId { get; set; }
    public DateTimeOffset RecordedAt { get; set; } // 必須（+09:00）

    public double? WeightKg { get; set; }
    public int? FoodAmountGram { get; set; }
    public int? WalkMinutes { get; set; }
    public string? StoolCondition { get; set; }
    public string? Note { get; set; }

    public List<ImageItemViewModel> ExistingImages { get; set; } = new();
    public IFormFile[] NewFiles { get; set; } = Array.Empty<IFormFile>(); // 追加（未送信は空として扱う）
    public Guid[] DeleteImageIds { get; set; } = Array.Empty<Guid>(); // 削除対象（未送信は空として扱う）
}

public class ImageItemViewModel
{
    public Guid ImageId { get; set; }
    public string Url { get; set; } // /images/{imageId}
    public int SortOrder { get; set; }
}
```

### 5.5 通院履歴編集（画像あり）
- 健康ログと同様に `ExistingImages/NewFiles/DeleteImageIds` を持つ
- `NewFiles/DeleteImageIds` は未送信の場合でも **空として扱う**（null 前提にしない）

---

## 6. 認可・ステータスコード方針

> サイト全体の Basic 認証（6.5）が有効な環境では、6.1〜6.4 は Basic 認証を通ったリクエストに適用する。

### 6.1 未ログイン
- 機能画面：ログインへリダイレクト（Cookie 認証の既定動作）
- 画像：`GET /images/{imageId}` もログインへリダイレクト（`[Authorize]`）

### 6.2 ログイン済み：404（存在秘匿）
- 他人の非公開ペット（`IsPublic=false`）：404
- 他人のリソースへのアクセス（所有者不一致）：
  - ペット編集／削除
  - 健康ログ／予定／通院履歴（一覧・詳細・編集・削除・トグル更新）
  - 画像配信 `GET /images/{imageId}`（非許可・存在しない・参照元が辿れない等）
  - いずれも存在秘匿のため **404**

### 6.3 ログイン済み：403（権限不足）
- Admin エリア等、存在秘匿の必要が低い領域：
  - Admin 以外の Admin ルート：403
  - ゲストの `/Identity/Account/Manage` 配下：403（6.4 参照）
- それ以外は原則、存在秘匿したいリソース（ペット／健康ログ／予定／通院履歴／画像など）は 404 を優先する。

### 6.4 ゲスト
- ゲストの判定は claim `pethealth:guest-expires-at` の有無で行う（`GuestIdentity.IsGuest`）。
- 認可ポリシー `NonGuest`（認証済みで、ゲスト claim を持たない）を `ManageController`（`/Identity/Account/Manage` 配下）に適用し、ゲストには 403 を返す。
  - Identity UI 既定の Razor Pages は公開しないため（3.1）、`SetPassword` などの既定ページはゲストを含め誰にも 404 になる。
- ゲストのペットは常に非公開にする。`PetsController` の Create / Edit の POST で `IsPublic = false` に固定する（フォームの表示に頼らない）。
- 表示：`_LoginPartial` の「アカウント」リンクと MyPage の「パスワード変更」はゲストに表示しない。`_PetForm` は公開チェックボックスの代わりに説明文を表示する。
- `/Account/EditProfile` と `/Account/Delete`（本人による削除。パスワード不要）はゲストも使える。

### 6.5 サイト全体の Basic 認証
- 本番サイトを普段は閉じておくための仕組み。アプリの認証（Identity）とは独立し、`SiteBasicAuthMiddleware` で判定する。運用手順は README の「サイト全体の Basic 認証」を正とする。
- 位置は `UseHttpsRedirection` の後、`UseRouting` の前とする。
  - HTTPS への転送を先に行い、ID とパスワードを平文で送らせない。`UseHttpsRedirection` は HTTPS のポートが分からないと転送せずに素通しするため、HTTPS でないリクエストには認証を求めず 403 を返す。
  - ルーティングの前に置き、`MapStaticAssets` の静的ファイル、匿名可の画面、エラーページを含む全エンドポイントを対象にする。
  - Development だけで使う `UseMigrationsEndPoint` も、対象に含めるためこの後に置く。
  - セキュリティヘッダーは、これより前のミドルウェアが 401 / 403 / 503 にも付ける。
- 対象外は `/health` だけ（文字列の完全一致。大文字小文字も区別する）。`/health` への `POST` などで 405 になった場合、再実行されるエラーページは対象になるため 401 を返す。
- 401 / 403 / 503 は `text/plain` の短い本文と `Cache-Control: no-store` で返す。`IStatusCodePagesFeature` を無効にし、`UseStatusCodePagesWithReExecute` によるエラーページの再実行の対象から外す。
- `_Layout.cshtml` の `manifest` の link には `crossorigin="use-credentials"` を付ける。ブラウザは既定では認証情報なしで取得するため、付けないと manifest だけ 401 になる。
- 設定は `SiteBasicAuth:Enabled` / `Username` / `Password`。`Enabled` の既定は true とし、`appsettings.Development.json` だけ false にする（環境名の誤りや設定の読み込み漏れで公開しないため）。
- 有効なのに ID かパスワードを使えない場合は、`/health` 以外に 503 を返す。未設定・空白のほか、解決できていない Key Vault reference（App Service は参照の文字列をそのまま渡す）と、コロンを含む ID も該当する。
  - 起動は失敗させない。`/health` の応答を保ち、Free F1 で再起動が繰り返されるのを避けるため。
- ID とパスワードは SHA-256 のハッシュ同士を `CryptographicOperations.FixedTimeEquals` で比べる。ID が誤っていてもパスワードの比較まで行う。
- ログには、使えない設定の名前だけを起動時に出す。ID・パスワード・`Authorization` ヘッダーは出さない。

---

## 7. ドメインモデル / DB 設計（概要）

### 7.1 リレーション（要約）
- ApplicationUser (1) - (N) Pet  
- Pet (1) - (N) HealthLog  
- Pet (1) - (N) ScheduleItem  
- Pet (1) - (N) Visit  
- HealthLog (1) - (N) HealthLogImage - (1) ImageAsset  
- Visit (1) - (N) VisitImage - (1) ImageAsset  
- ApplicationUser (1) - (N) ImageAsset（OwnerId）

### 7.2 エンティティ（実装イメージ）

#### ApplicationUser（Identity 拡張）
```csharp
public class ApplicationUser : IdentityUser
{
    // UI 入力は任意だが、保存時はデフォルト値で埋める（空文字を許可しない想定）
    public string DisplayName { get; set; } // Max 50

    public Guid? AvatarImageId { get; set; }
    public ImageAsset? AvatarImage { get; set; }

    // ユーザー合計容量（100MB）
    public long UsedImageBytes { get; set; }

    // 同時更新対策（推奨）
    public byte[] RowVersion { get; set; } // [Timestamp]
}
```

#### Pet
```csharp
public class Pet
{
    public int Id { get; set; }
    public string OwnerId { get; set; }
    public ApplicationUser Owner { get; set; }

    public string Name { get; set; }          // Max 50
    public string SpeciesCode { get; set; }   // 固定コード（DOG など）
    public string? Breed { get; set; }        // Max 100
    public string? Sex { get; set; }          // Max 10
    public DateTime? BirthDate { get; set; }
    public DateTime? AdoptedDate { get; set; }

    public bool IsPublic { get; set; }        // default true

    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }

    public Guid? PhotoImageId { get; set; }
    public ImageAsset? PhotoImage { get; set; }
}
```

#### HealthLog / HealthLogImage（日時は RecordedAt）
```csharp
public class HealthLog
{
    public int Id { get; set; }
    public int PetId { get; set; }
    public Pet Pet { get; set; }

    public DateTimeOffset RecordedAt { get; set; } // +09:00

    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }

    public double? WeightKg { get; set; }        // 0.0〜200.0
    public int? FoodAmountGram { get; set; }     // 0〜5000
    public int? WalkMinutes { get; set; }        // 0〜1440
    public string? StoolCondition { get; set; }  // Max 50
    public string? Note { get; set; }            // Max 1000

    public ICollection<HealthLogImage> Images { get; set; } = new List<HealthLogImage>();
}

public class HealthLogImage
{
    public int Id { get; set; }
    public int HealthLogId { get; set; }
    public HealthLog HealthLog { get; set; }

    public Guid ImageId { get; set; }
    public ImageAsset Image { get; set; }

    public int SortOrder { get; set; }
}
```

#### ScheduleItem（DueDate + IsDone）
```csharp
public class ScheduleItem
{
    public int Id { get; set; }
    public int PetId { get; set; }
    public Pet Pet { get; set; }

    public DateTime DueDate { get; set; }
    public string Type { get; set; }    // 固定値推奨: Vaccine/Medicine/Visit/Other
    public string Title { get; set; }   // Max 100
    public string? Note { get; set; }   // Max 1000
    public bool IsDone { get; set; }

    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }
}
```

#### Visit / VisitImage（要件に合わせて最小構成）
```csharp
public class Visit
{
    public int Id { get; set; }
    public int PetId { get; set; }
    public Pet Pet { get; set; }

    public DateTime VisitDate { get; set; }
    public string? ClinicName { get; set; }     // Max 100
    public string? Diagnosis { get; set; }      // Max 500
    public string? Prescription { get; set; }   // Max 500
    public string? Note { get; set; }           // Max 1000

    public DateTimeOffset CreatedAt { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }

    public ICollection<VisitImage> Images { get; set; } = new List<VisitImage>();
}

public class VisitImage
{
    public int Id { get; set; }
    public int VisitId { get; set; }
    public Visit Visit { get; set; }

    public Guid ImageId { get; set; }
    public ImageAsset Image { get; set; }

    public int SortOrder { get; set; }
}
```

#### ImageAsset（共通画像）
```csharp
public enum ImageAssetStatus { Pending, Ready }

public class ImageAsset
{
    public Guid ImageId { get; set; }            // PK
    public string StorageKey { get; set; }       // 例: images/{guid}.jpg
    public string ContentType { get; set; }      // image/jpeg, image/png, image/webp
    public long SizeBytes { get; set; }          // 保存後の実サイズ

    public string OwnerId { get; set; }          // FK: ApplicationUser
    public string Category { get; set; }         // Avatar, PetPhoto, HealthLog, Visit
    public ImageAssetStatus Status { get; set; } // Pending/Ready

    public DateTimeOffset CreatedAt { get; set; }
}
```

### 7.3 インデックス（例）
- Pet：`(OwnerId)`、`(IsPublic, SpeciesCode)`、`(Name)`
- HealthLog：`(PetId, RecordedAt DESC)`
- ScheduleItem：`(PetId, DueDate ASC)`
- Visit：`(PetId, VisitDate DESC)`
- ImageAsset：`(OwnerId, Status)`、`(CreatedAt)`

---

## 8. 画像アップロード・保存・配信 設計（要件 v1.1.1 追従）

### 8.1 保存先
- デフォルト画像：`wwwroot/images/default/`（静的）
- アップロード画像：`wwwroot` 外（例：`<StorageRoot>/images/`）
- 一時保存：`<StorageRoot>/tmp/`
- `StorageRoot` は `appsettings.json` / 環境変数から取得可能にする。
- Azure App Service on Linux では、`Storage__RootPath` は **`/home` 配下の絶対パス**を使う（例：`/home/pethealth-storage`）。
- デプロイ成果物の配置先とは分離するため、Production では相対パス既定値に依存せず、環境変数で絶対パスを与える。
- Production の初期構成では App Service ローカル永続領域を使い、Azure Storage mount は採用しない。Blob を使う場合は mount ではなく `IImageStorageService` の実装差し替えで直接利用する。

### 8.2 StorageKey（命名規約）
- `images/{ImageId}.{ext}` を基本とする（GUID により衝突回避）
- `{ext}` は再エンコード後の形式に合わせる（jpg/png/webp）

### 8.3 画像検証（許可リスト）
- 拡張子：`.jpg/.jpeg/.png/.webp`
- Content-Type：`image/jpeg`, `image/png`, `image/webp`
- 可能なら実体判定（マジックナンバー）も行う（最低限、読み込みに失敗する画像は弾く）
- 1ファイル上限：2MB
- 健康ログ/通院：最大10枚（既存＋追加の合算）
- ユーザー合計：100MB
  - 判定：既存合計 + 今回合計
  - 超過：全体失敗（部分成功なし）

### 8.4 EXIF除去・Orientation 正規化
- サーバー側で画像を一度デコードし、Orientation を反映して向きを正規化する
- 再エンコードして保存し、メタデータ（EXIF 等）を保持しない

### 8.5 整合性（「一時保存 → DB更新 → 本保存」）
目的：DB とファイルの不整合を減らす

**フロー（複数ファイル対応）**
1. 受信ファイルを検証（形式/サイズ/枚数/容量見込み）
2. 各ファイルを加工（向き正規化+再エンコード）し、tmp に一時保存
3. DB トランザクション（推奨：`RowVersion` + 例外時リトライ）で
   - `UsedImageBytes` の上限判定（既存+今回）
   - `ImageAsset` を `Pending` で追加（`StorageKey` を確定）
   - `UsedImageBytes` を加算更新
4. コミット後、tmp → 本保存先へ移動
5. 本保存に成功した `ImageAsset` を `Ready` に更新

**失敗時（補償）**
- tmp 保存段階で失敗：tmp のみ削除して中断
- DB 更新後〜本保存で失敗：
  - tmp を削除
  - `ImageAsset` の削除、`UsedImageBytes` 巻き戻し等の補償を実施
  - 失敗内容（`StorageKey / ImageId`）を `ILogger` に出力
  - 画面には簡潔な失敗メッセージを返し、全体を失敗扱い

### 8.6 画像配信（GET /images/{imageId}）
- 認証：`[Authorize]`（未ログインはログインへリダイレクト）
- レスポンスヘッダ：
  - `Cache-Control: private, no-store`
  - `X-Content-Type-Options: nosniff`
  - `Content-Type`：`ImageAsset.ContentType`
  - `Content-Disposition`：原則 `inline`
- 404 条件：
  - `ImageAsset` 不存在 / `Status=Pending`
  - 参照元が解決できない（参照レコード削除済み等）
  - 非許可（存在秘匿）
- 許可判定（要件 v1.1.1）
  - Avatar：所有者のみ
  - HealthLog：所有者のみ
  - Visit：所有者のみ
  - PetPhoto：**(参照元 Pet が IsPublic=true) OR (所有者)**

> 実装上の注意：Category は補助情報とし、最終判定は **参照元（Pet/HealthLog/Visit/User）を辿って**行う。

---

## 9. 入力バリデーション設計（復活＋要件整合）

### 9.1 サーバーサイド（DataAnnotations + ModelState）
例：健康ログ

```csharp
public class HealthLogEditViewModel
{
    [Required]
    public DateTimeOffset RecordedAt { get; set; }

    [Range(0.0, 200.0)]
    public double? WeightKg { get; set; }

    [Range(0, 5000)]
    public int? FoodAmountGram { get; set; }

    [Range(0, 1440)]
    public int? WalkMinutes { get; set; }

    [MaxLength(50)]
    public string? StoolCondition { get; set; }

    [MaxLength(1000)]
    public string? Note { get; set; }
}
```

### 9.2 主要項目の制約（目安）
- ユーザー
  - DisplayName：最大 50（未設定はデフォルト値を保存）
- ペット
  - Name：最大 50（必須）
  - SpeciesCode：必須（固定値）
  - Breed：最大 100
  - Sex：最大 10
- 予定
  - Type：最大 20（固定値推奨）
  - Title：最大 100（必須）
  - Note：最大 1000
- 通院
  - ClinicName：最大 100
  - Diagnosis / Prescription：最大 500
  - Note：最大 1000

### 9.3 画像アップロード（画面側）
- UX 向上のため拡張子チェック・サイズ/枚数表示を行う
- 実際の拒否はサーバー側で確実に行う

---

## 10. 削除・カスケード処理設計

### 10.1 方針
- DB は EF Core のカスケードに依存し過ぎず、**アプリケーションサービスで明示削除**する（画像削除のため）
- ファイル削除に失敗しても DB 削除は継続（`ILogger` に記録）
- DB 接続は `EnableRetryOnFailure`（再試行する実行戦略）を使うため、明示的なトランザクションは **`Database.CreateExecutionStrategy().ExecuteAsync(...)` のコールバック内で開始**する
  - 実行戦略の外で開始したトランザクションの中で `SaveChanges` を呼ぶと `InvalidOperationException` になる
  - コールバックは一時的な障害で再実行されるため、中では DB 操作（トランザクション開始 → Remove → `SaveChanges` → Commit）だけを行う
  - `SaveChanges(acceptAllChangesOnSuccess: false)` とし、コミット成功後に `ChangeTracker.AcceptAllChanges()` する（コミットで失敗して再試行されても同じ変更を送り直せる）
  - 画像使用量（`UsedImageBytes`）の減算後の値はコールバックの外で 1回だけ求める（再試行で二重に減算しない）
  - コミット前に失敗した場合は、トランザクションの破棄（`await using`）でロールバックする
  - 画像ファイル削除と完了ログは、コミット成功後に 1回だけ行う（ロールバック時はファイルを消さない）

### 10.2 ユーザー自身のアカウント削除
- `AccountController.DeleteConfirmed` → `IUserDataDeletionService.DeleteUserAsync(userId)`

**概要フロー**
1. 対象ユーザーの関連データ（Pet/HealthLog/Schedule/Visit）と ImageAsset を列挙
2. 関連データと Identity ユーザーを削除（実行戦略の中のトランザクション。10.1 参照）
3. コミット成功後、画像ファイルを 1件ずつ try/catch で削除（失敗はログ、処理継続）

### 10.3 管理者によるユーザー削除
- `Areas.Admin.UsersController.Delete` → 同サービスを呼び出す
- Admin でも閲覧特権は持たず、「削除」操作のみ

### 10.4 ペット削除
- ペット配下（HealthLog/Schedule/Visit）と、それらの画像参照（ImageAsset）も削除対象
- 画像削除失敗はログ、DB削除は継続

### 10.5 期限切れゲストの自動削除
- HTTP リクエスト内で EF Core が DB 接続を閉じたとき、`GuestAccountCleanupConnectionInterceptor` が `GuestAccountCleanupQueue` に通知する。`GuestAccountCleanupWorker`（`BackgroundService`）は通知を待機し、`GuestAccountCleanupService` を実行する。起動時の実行と定期ポーリングは行わない。`GuestLogin:CleanupEnabled` が false の場合は通知・実行とも行わない。
- キューは最大 1 件で、整理待機中・実行中の通知はまとめる。整理完了後は 5 分間通知を受け付けず、次の HTTP リクエストによる DB 利用まで再実行しない。DB 接続失敗時も定期再試行せず、次の対象 DB 利用時に再試行する。バックグラウンド整理自身や migration/seed の接続は通知しない。
- 対象：claim `pethealth:guest-expires-at` の期限に猶予 5 分を加えた時刻を過ぎたゲスト。1 回に最大 50 件（期限の古い順）。
  - Admin ロールを持つユーザーと、期限を読めない claim のユーザーは削除しない（後者は警告ログ）。
- 1 件ずつ別の DI スコープで `IUserDataDeletionService.DeleteUserAsync` を呼び、ユーザー自身の削除（10.2）と同じ内容を物理削除する。claim は DB のカスケードで削除される。
  - 1 件ごとに例外をログに残して次へ進む（空の catch は作らない）。スコープを分けるため、失敗したユーザーの変更追跡が次のユーザーの保存に混ざらない。
- DB を利用しない期間の削除は次の DB 利用後に行う。認証 Cookie は期限で失効するため、期限後にゲストとして操作されることはない。

### 10.6 生存監視
- `GET /health` は `200`、`text/plain` の `Healthy`、`Cache-Control: no-store` を返す。
- ルーティングで `ShortCircuit` し、認証 Cookie の検証・DB 接続・ゲスト整理を行わない。既存の HTTPS リダイレクトとセキュリティヘッダーは適用する。
- サイト全体の Basic 認証（6.5）の対象外とする。
- アプリプロセスの生存だけを確認するエンドポイントであり、DB や画像ストレージの可用性を保証しない。ログイン・一覧・画像配信の確認は既存のデプロイ後 smoke で別途行う。

---

## 11. エラーハンドリング・メッセージ（例）

- 400 / 403 / 404 等のエラーは、共通エラーページ `/Error/{statusCode}` を表示する
  - 共通エラーページは元のリクエストの HTTP メソッドのまま再実行される。POST の後でも表示できるよう、`ErrorController` は antiforgery の検証から外し（`[IgnoreAntiforgeryToken]`）、ステータスコードはルート値から読んでリクエスト本文を読まない。
  - 画面があるのは 400 / 403 / 404 / 429 / 500。405 は 404、その他の 4xx は 400、5xx は 500 の画面とステータスコードにそろえる（API 仕様 1.6）。`MapStaticAssets` の fallback（GET/HEAD のみ）はビルド出力から起動したとき（ローカル実行・テスト）だけあるため、存在しない URL への POST はローカルでだけ、POST 専用の URL への GET は本番（発行したアプリ）でだけ 405 になるが、この扱いでどちらも 404 になる。
- 一覧画面上のトグル／削除など「画面を持たない」POST の入力不備（ID 不正、必須不足等）は 400 を返す
- 登録／編集など入力画面を持つ機能は、検証失敗時に同一画面へ戻してエラーメッセージを表示し、データは保存しない

- 画像形式不正：`対応していない画像形式です（JPEG/PNG/WebP のみ）。`
- 画像サイズ超過：`画像サイズが上限を超えています（1枚あたり最大2MB）。`
- 画像枚数超過：`添付できる画像は最大10枚です（既存分を含む）。`
- 容量超過：`画像の合計容量が上限（100MB）を超えます。不要な画像を削除してください。`
- 予期しない保存失敗：`画像の保存に失敗しました。時間をおいて再度お試しください。`

---

## 12. ログ・監査（簡易）
- `ILogger<T>` を利用
- 記録対象（例）
  - 画像保存/移動/削除の失敗（`ImageId/StorageKey/例外`）
  - ユーザー削除処理の開始/終了/例外

---

## 13. 今後の拡張余地（メモ）
- Azure Blob Storage への移行（`IImageStorageService` の差替え）
- Identity 拡張（メール確認、パスワードリセット、MFA）
- 画像のクライアント側圧縮・プレビュー
- エラーで残った画像ファイルの削除（運用バッチ）

---

以上
