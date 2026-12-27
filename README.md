# うちの子健康カルテ

ペットの健康記録、予定、通院履歴を管理するWebアプリです。ASP.NET Core MVC、Identity、EF Core、SQL Server を使用しています。

## 前提環境

- `.NET SDK 10.0.302` 以上（`global.json` に追従）
- SQL Server LocalDB（Windows の開発環境で使用）

## クイックスタート

```bash
# build
./scripts/build.sh

# test
./scripts/test.sh

# critical CI subset
./scripts/test-critical.sh

# format check
./scripts/format.sh
```

Windows PowerShell では `./scripts/*.ps1` を使います。必要に応じて `-ExecutionPolicy Bypass` を付けて実行してください。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/build.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-critical.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/format.ps1
```

## 起動方法

```bash
dotnet run --project src/PetHealthManagement.Web --launch-profile https
```

HTTPS 開発証明書が未準備の場合は、先に次を実行してください。

```bash
dotnet dev-certs https --trust
```

PowerShell では、次の補助スクリプトも使えます。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/dev-certs.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/dev-certs.ps1 -Trust
```

## 環境別設定

- `appsettings.json` は共通の既定値だけを持ちます
- `appsettings.Development.json` は LocalDB 用の `DefaultConnection` と `StorageRoot/Development` を持ちます
- `appsettings.Staging.json` は Staging 用のストレージ・ログ既定値を持ち、`ConnectionStrings__DefaultConnection` は環境変数や秘密情報ストアで与える前提です
- `appsettings.Production.json` は Production 用のストレージ・ログ既定値を持ち、`ConnectionStrings__DefaultConnection` は環境変数や秘密情報ストアで与える前提です
- `AzureMonitor:ServiceName` は既定で `PetHealthManagement.Web` を使います
- Application Insights の接続文字列は `APPLICATIONINSIGHTS_CONNECTION_STRING` または `AzureMonitor__ConnectionString` で与えます
- `SiteBasicAuth:Enabled` は `appsettings.json` で `true`、`appsettings.Development.json` で `false` です。ID とパスワードはリポジトリに置きません（「サイト全体の Basic 認証」を参照）
- 起動時に `Storage:RootPath` が未設定なら fail fast します
- `Staging` / `Production` で Development の LocalDB 接続文字列を使おうとした場合も fail fast します
- `ConnectionStrings__DefaultConnection` や `Storage__RootPath` のような標準 ASP.NET Core キーで上書きできます

## ゲストログイン（お試し利用）

- トップ画面とログイン画面の「ゲストとして試す」から、新規登録なしで利用できます（ポートフォリオの読み手向け）
- ゲストは有効期間 8 時間の一時ユーザーです。サンプルのペット（こむぎ・ルナ・まめ）と記録を持った状態で始まり、ペットは常に非公開です。アカウント管理（`/Identity/Account/Manage` 配下）は利用できません
- 期限切れのゲストと関連データ（画像を含む）は、実際の DB 利用後にバックグラウンドで整理します。整理完了後は少なくとも 5 分間隔を空けます。起動時や無人時の定期 DB 接続は行わず、DB を利用しない期間に期限を迎えたゲストは次の DB 利用後に整理されます（認証 Cookie は 8 時間の期限で失効します）
- 設定
  - `GuestLogin__Enabled`：`false` にするとボタンを表示せず、`POST /Identity/Account/GuestLogin` は 404 になります（既定 `true`）
  - `GuestLogin__CleanupEnabled`：`false` にすると自動削除を止めます（既定 `true`）
- ゲストログインは IP アドレス単位で 10 分に 5 回までです。アプリは転送ヘッダー（`X-Forwarded-For`）を処理していないため、App Service 上では前段の IP で数えられ、全利用者で 1 つの枠になる可能性があります（`todo.md` の要確認事項）

## サイト全体の Basic 認証

本番サイトは普段は閉じておき、見せたい人にだけ URL・ID・パスワードを渡します。アプリのログインとは別の仕組みで、その手前で判定します。

- 対象はすべてのパスです。静的ファイル、ログイン、新規登録、ゲストログイン、エラーページも含みます
- 対象外は `/health` だけです（大文字小文字を含む完全一致。`/health/` や `/Health` は対象）。DB へ接続しない動作は変わりません
- 認証がない、または誤っている場合は `401` を返します。HTTP でのアクセスは、認証を求める前に HTTPS へ転送します。転送できない構成（HTTPS のポートが分からない場合）では、認証を求めずに `403` を返します
- 有効なのに ID かパスワードを使えない場合は、`/health` 以外のすべてに `503` を返します。起動時のエラーログに、使えない設定の名前だけを出します。次の場合が該当します
  - 値が未設定または空白
  - Key Vault 参照を解決できていない
  - ID にコロン（`:`）が入っている

### 設定

| App Service のアプリ設定 | 値 |
|---|---|
| `SiteBasicAuth__Username` | ID。半角英数字にする（コロンは使えない） |
| `SiteBasicAuth__Password` | Key Vault 参照。例：`@Microsoft.KeyVault(SecretUri=https://<vault-name>.vault.azure.net/secrets/<secret-name>)` |
| `SiteBasicAuth__Enabled` | 通常は設定しない（Development 以外は既定で有効）。`false` にすると全体を公開する |

- パスワードは推測されないよう、32 文字以上のランダムな半角英数字にします
- Key Vault 参照は、バージョンを付けない形にします。付けるとパスワードを変えたときに参照も書き換える必要があります
- 平文で送られないよう、App Service の「構成 → 全般設定 → HTTPS のみ」をオンにします
- デプロイ後の確認でも同じ ID とパスワードを使います。GitHub Environment `production` の Secret `SITE_BASIC_AUTH_USERNAME` と `SITE_BASIC_AUTH_PASSWORD` に同じ値を設定します
- 外形監視を使う場合は、監視先を `/health` にします。ほかのパスは 401 になります

ローカルで試す場合は、環境変数で有効にして起動します。

```bash
SiteBasicAuth__Enabled=true SiteBasicAuth__Username=local SiteBasicAuth__Password=local-only dotnet run --project src/PetHealthManagement.Web --launch-profile https
```

### 見せるときの手順

1. シークレットウィンドウで URL を開き、ID とパスワードを入れるとトップが表示されることを確認する（休止後の初回は表示に時間がかかる）
2. 相手に URL・ID・パスワードを伝える。パスワードは URL とは別の手段で送る。`https://ID:パスワード@...` の形の URL は、履歴や転送で漏れるため使わない
3. アプリの中は「ゲストとして試す」から使えることを伝える
4. 見せ終わったら、次の手順でパスワードを変更する。以前のパスワードでは開けなくなる

### パスワードの変更手順

1. 新しいパスワードを作り、Key Vault の secret に新しいバージョンとして保存する
2. App Service に読み直させる。App Service は Key Vault の値を最大 24 時間キャッシュするため、保存しただけではすぐに切り替わらない。アプリ設定を何か 1 つ変更して保存すると、アプリが再起動し、参照も読み直される
3. GitHub Environment `production` の Secret `SITE_BASIC_AUTH_PASSWORD` を同じ値に更新する。忘れると、次のデプロイ後の確認が失敗する
4. シークレットウィンドウで、古いパスワードでは開けず、新しいパスワードで開けることを確認する

ID を変える場合は、`SiteBasicAuth__Username` と Secret `SITE_BASIC_AUTH_USERNAME` を更新します。

### 全体を公開する場合

`SiteBasicAuth__Enabled=false` を App Service に設定します。その間は「認証なしのトップが 401 になる」確認に合わないため、`CD` のデプロイ後の確認は失敗します。閉じるときは、この設定を削除します。

## Azure App Service プラットフォーム決定

- 本番 Web ホストは **Azure App Service on Linux** を採用します
- ポートフォリオ公開の初期構成では、まず **Free F1** を使います
  - 無料枠で運用できる一方、SLA、スケールアウト、独自ドメインなどは前提にしません
  - 独自ドメイン、常時安定稼働、より大きな保存容量が必要になったら Basic 以上へ上げます
- 理由は、アプリが ASP.NET Core / .NET 10 で Windows 固有依存を持たず、現在の CI も Linux 系ランナーに寄っているためです
- デプロイ前に App Service の Linux built-in stack が `.NET 10` を選べることを確認します。未対応の場合は self-contained publish か、対応済み LTS へのターゲット変更を別タスクで判断します
- `Storage__RootPath` は Linux App Service の永続領域である `/home` 配下の絶対パスを使います
  - 例: `Storage__RootPath=/home/pethealth-storage`
- この決定は App Service の OS を固定するもので、画像ストレージを長期的に App Service ファイルシステムで持つか Blob へ移すかは次の運用タスクで継続検討します

## Azure SQL Database 決定

- 本番 DB は **Azure SQL Database single database** を採用します
- ポートフォリオ公開の初期構成では **Azure SQL Database free offer** を第一候補にします
  - 月 100,000 vCore 秒、32GB data、32GB backup の無料枠内に収めます
  - 無料枠超過時の挙動は **Auto-pause the database until next month** を選び、課金継続を避けます
- 商用本番や常時安定稼働へ移す場合は、購入モデル **vCore-based**、サービス階層 **General Purpose**、compute model **Provisioned** を再評価します
- このアプリは単一 DB の ASP.NET Core / EF Core アプリなので、Managed Instance や elastic pool を前提にしません
- LocalDB と同じ SQL Server 系のため、既存の `UseSqlServer` と migration 運用をそのまま本番へ寄せやすい構成です

### 既存DBを維持して費用を抑える運用

既存の Azure SQL Database で **Continue using database for additional charges** を選んだ後は、無料枠超過時の **Auto-pause the database until next month** に戻せません。毎月の無料枠は残るので、DB・接続先・データを維持したまま、稼働時間と最低コンピューティング使用量を抑えます。以下は Azure Portal で確認・変更する設定であり、アプリのデプロイだけでは反映されません。

| 対象 | 費用を抑える設定・操作 |
|---|---|
| SQL Database → コンピューティングとストレージ | General Purpose / Serverless / 無料オファー適用を維持する。最小 vCore は **0.5** を目安に、現在の最大 vCore（初期目安 2）で選べる最小値にする |
| SQL Database の自動一時停止 | 有効にし、遅延を **15 分**（画面で選べる最短値）にする。停止までの待ち時間もコンピューティングの消費対象 |
| App Service → 構成 → 全般設定 | **Always On をオフ**にする。F1 を使う場合は、その後スケールアップから F1 へ変更する |
| 既存の監視・定期アクセス | DB を使う `/MyPage`・`/Pets`・ログイン等への継続的な監視は避け、監視が必要な場合は **`/health`** を使う。F1 をアイドル停止させる運用では、常時 ping 自体を避ける |
| SSMS / VS Code / Query editor | 確認が終わったら切断する。オブジェクトエクスプローラー等の接続を残すと SQL の自動一時停止を妨げる場合がある |
| 接続プール | 接続文字列の **Min Pool Size は 0（既定値）**を維持する。正の値でアイドル接続を常時保持しない |

`/health` はアプリプロセスの生存だけを確認し、DB やストレージの障害検出は行いません。既存のデプロイ後 smoke は維持します。DB が休止すると次のログインや一覧表示に再開待ちが発生します。最小 vCore を下げても最低メモリ分の消費があり、アクセス・保存容量・バックアップが無料枠を超えると既存の設定に従って課金されます。

デプロイ後は次の順で効果を確認します。

1. 通常のログイン・一覧表示・ゲスト利用を確認する。SQL の最小 vCore、自動一時停止の有効化、遅延が意図した設定になっているか確認する。
2. アプリの利用と DB ツールの接続を終了し、休止遅延と状態反映を待つ。`/health` のみへのアクセスで SQL が **Paused** になり、その状態を維持できるか確認する。
3. Azure SQL のメトリック **app_cpu_billed**（合計、vCore 秒）と無料枠の **Free amount remaining**、Cost Management のリソース別・日別実績で、変更後の消費を比較する。料金表示には反映遅延があるので、画面更新直後に削減成功とは判断しない。
4. 休止しない場合は DB のユーザーセッション、外部の監視、接続ツール、バックグラウンド処理、SQL の自動休止を妨げる機能を確認する。実績が予算を超える場合は利用頻度や監視を見直す。既に発生した超過料金は設定変更で消えない。

参照：[無料オファーの制限](https://learn.microsoft.com/ja-jp/azure/azure-sql/database/free-offer)、[Serverless の最小構成・課金・自動休止](https://learn.microsoft.com/ja-jp/azure/azure-sql/database/serverless-tier-overview)。
- free offer の自動停止や再開待ちがポートフォリオ閲覧に影響する場合は、デモ公開時間帯だけ手動確認するか、有料の安定構成へ切り替えます

## Azure コスト管理方針

- Azure リソースを作る前に **Cost Management の Budget Alert** を必ず作ります
  - 初期値の目安: 月 500 円から 1,000 円
  - 50%、80%、100% で通知します
- App Service Free F1 と Azure SQL Database free offer を使っても、Key Vault、Storage Account、Application Insights、通信量などは小額の従量課金が発生し得ます
- ポートフォリオ目的では、初期状態で Application Insights の接続文字列を設定せず、必要になった時だけ低サンプリングで有効化します

## 機密情報の管理方式決定

- 本番の機密情報は **Azure Key Vault** を正とします
- App Service には機密値を直接置かず、**Key Vault reference** を使った app settings / connection strings を置きます
- App Service では **system-assigned managed identity** を有効化し、Key Vault には secret 読み取り権限だけを付与します
- このアプリでは次を機密値として扱います
  - `ConnectionStrings__DefaultConnection`
  - `SiteBasicAuth__Password`
  - 将来追加する外部サービス API key / secret
- このアプリでは次を非機密設定として App Service 構成に直接置きます
  - `Storage__RootPath`
  - `SiteBasicAuth__Username`
  - `ASPNETCORE_ENVIRONMENT`
- 環境ごとに Key Vault を分け、production 用 secret は production 用 vault に閉じます

## 画像ストレージ方針決定

- 初期リリースの画像保存先は **Azure App Service on Linux の `/home` 配下**を正とします
- `Storage__RootPath` にはデプロイ成果物と分離した専用ディレクトリを設定します
  - 例: `Storage__RootPath=/home/pethealth-storage`
- 当面は既存の `FileSystemImageStorageService` をそのまま使い、App Service の Azure Storage mount は採用しません
- 特に **Azure Blob mount は read-only** のため、このアプリのアップロード・削除処理の保存先には使いません
- 将来 Blob へ移行する場合は mount ではなく、`IImageStorageService` の実装を Azure Blob Storage 向けに差し替える前提で進めます
- 次の条件が見えたら Blob への移行を再評価します
  - App Service の保存容量やバックアップ時間が制約になる
  - CDN 配信や画像ライフサイクル管理が必要になる
  - 画像を App Service から分離して別サービスと共有したくなる

## DataProtection キー永続化決定

- Staging / Production の DataProtection キーは **Azure Blob Storage** に永続化し、**Azure Key Vault key** で暗号化します
- App Service 既定の `%HOME%/ASP.NET/DataProtection-Keys` は slot をまたいで共有されず、at-rest 保護もないため、本番の正にはしません
- アプリでは `SetApplicationName("PetHealthManagement.Web")` を固定し、全デプロイ先で揃えます
- App Service では **system-assigned managed identity** を使い、Blob と Key Vault key にアクセスします
- 本番で最低限必要な設定は次です
  - `DataProtection__ApplicationName=PetHealthManagement.Web`
  - `DataProtection__BlobUri=https://<storage-account>.blob.core.windows.net/<container>/keys.xml`
  - `DataProtection__KeyVaultKeyIdentifier=https://<vault-name>.vault.azure.net/keys/data-protection`
- `DataProtection__ManagedIdentityClientId` は将来 user-assigned managed identity を使う場合だけ任意で設定します
- Key Vault key を自動ローテーションする場合は、`DataProtection__KeyVaultKeyIdentifier` に **versionless** な key identifier を使い、過去 key を削除しないでください

## 開発環境セットアップ

- `Species` は `SpeciesCatalog` の固定コードなので、DB へのマスタ seed は不要です
- 初回のローカルセットアップは `Migration 適用 -> Admin seed + デモデータ seed -> ログイン確認` の順で進められます
- 開発用 Admin ユーザーとデモデータは `Development` 環境で seed され、Admin 設定値はコミットせず `user-secrets` または環境変数で与えます
- デモデータは Admin ユーザーと通常デモユーザー（`demo.sato@example.com` / `demo.tanaka@example.com`）それぞれに紐づくペット、健康ログ、予定、通院履歴です。再実行しても同じユーザー・同名のデモペットは重複作成しません

PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup-dev.ps1 -AdminPassword 'Admin123!'
```

Bash:

```bash
./scripts/setup-dev.sh --admin-password 'Admin123!'
```

- 必要なら `DevelopmentSetup:AdminEmail` / `DevelopmentSetup__AdminEmail` でメールアドレスを上書きできます
- 必要なら `DevelopmentSetup:AdminDisplayName` / `DevelopmentSetup__AdminDisplayName` で表示名を上書きできます
- セットアップ後は次のコマンドで起動し、`/Identity/Account/Login` からログインします

```bash
dotnet run --project src/PetHealthManagement.Web --launch-profile https
```

- 単発実行用に次のコマンドも使えます

```bash
dotnet run --project src/PetHealthManagement.Web --no-launch-profile -- --apply-migrations
dotnet run --project src/PetHealthManagement.Web --no-launch-profile -- --seed-admin
dotnet run --project src/PetHealthManagement.Web --no-launch-profile -- --seed-demo-data
dotnet run --project src/PetHealthManagement.Web --no-launch-profile -- --seed-development
dotnet run --project src/PetHealthManagement.Web --no-launch-profile -- --setup-development
```

## Admin seed と .env

- `.env` はコミットしません。ローカルでは `.env.example` を参考に `.env` を作成します
- Admin seed は `DevelopmentSetup__AdminEmail`、`DevelopmentSetup__AdminPassword`、`DevelopmentSetup__AdminDisplayName` を読みます
- デモユーザーを作成する場合は `DevelopmentSetup__DemoUserPassword` も読みます。Development では未設定時に Admin パスワードを代用しますが、Production の `--seed-demo-data` では明示設定が必須です
- `ADMIN_EMAIL`、`ADMIN_PASSWORD`、`ADMIN_DISPLAY_NAME`、`DEMO_USER_PASSWORD` も同じ値として扱えます
- 本番の GitHub Actions では、GitHub Environment `production` の Secret `PRODUCTION_ADMIN_ENV_FILE` に `.env` 相当の内容を保存します

```dotenv
DevelopmentSetup__AdminEmail=admin@example.com
DevelopmentSetup__AdminPassword=<strong-password>
DevelopmentSetup__AdminDisplayName=Production Admin
DevelopmentSetup__DemoUserPassword=<strong-demo-user-password>
```

## 本番 Migration / Admin seed 運用手順

- 本番では `--apply-migrations`、`--seed-admin`、明示デモ投入用の `--seed-demo-data` のみを使います。`--seed-development` と `--setup-development` は `Development` 専用です
- 実行前に、対象 DB のバックアップ取得、`ConnectionStrings__DefaultConnection` と `Storage__RootPath` の確認、適用対象の migration 差分レビューを済ませます
- migration 実行は 1 回だけにします。App Service の複数インスタンスを同時に立ち上げたまま自動実行するのではなく、デプロイジョブやメンテナンス手順の中で明示的に 1 回だけ流します

### GitHub Actions での実行方式

- `.github/workflows/production-migrate.yml` を `workflow_dispatch` で手動実行し、**GitHub Actions runner から Azure SQL に対して 1 回だけ migration を適用**します
- `.github/workflows/production-admin-seed.yml` を `workflow_dispatch` で手動実行し、**Production DB に Admin ロールと Admin ユーザーを seed**します。`seed_demo_data=true` と確認語 `seed-production-admin-with-demo-data` を指定した場合だけ、通常デモユーザーと各ユーザーのデモデータも投入します
- workflow は `main` 専用で、GitHub Environment `production` の値を使って Azure へ OIDC ログインします
- 接続文字列は App Service から逆読みせず、`AZURE_KEY_VAULT_NAME` と `AZURE_SQL_CONNECTION_SECRET_NAME` を使って Key Vault から直接取得します
- migration 実行時はアプリ本体を `Production` 環境で起動し、`ConnectionStrings__DefaultConnection`、`Storage__RootPath`、DataProtection の本番設定をそのまま注入します
- 実行順は次を正とします
  1. `main` に対象コミットがあることを確認する
  2. `Production Migrations` workflow を実行する
  3. 成功後に `CD` workflow の deploy job を承認または手動実行する
- GitHub Environment `production` に最低限必要な値は次です
  - Variable: `AZURE_KEY_VAULT_NAME=<key-vault-name>`
  - Variable: `AZURE_SQL_CONNECTION_SECRET_NAME=<default-connection-secret-name>`
  - Variable: `STORAGE_ROOT_PATH=/home/pethealth-storage`
  - Variable: `DATA_PROTECTION_BLOB_URI=https://<storage-account>.blob.core.windows.net/<container>/keys.xml`
  - Variable: `DATA_PROTECTION_KEY_VAULT_KEY_IDENTIFIER=https://<vault-name>.vault.azure.net/keys/data-protection`
  - Variable: `DATA_PROTECTION_APPLICATION_NAME=PetHealthManagement.Web`（省略可）
  - Variable: `DATA_PROTECTION_MANAGED_IDENTITY_CLIENT_ID=<client-id>`（user-assigned managed identity を使う場合のみ）
  - Secret: `AZURE_CLIENT_ID=<federated-credential-client-id>`
  - Secret: `AZURE_TENANT_ID=<tenant-id>`
  - Secret: `AZURE_SUBSCRIPTION_ID=<subscription-id>`
  - Secret: `PRODUCTION_ADMIN_ENV_FILE=<.env content>`（Production Admin Seed workflow を使う場合。`seed_demo_data=true` では `DevelopmentSetup__DemoUserPassword` も含める）
- この workflow を実行する Azure principal には、少なくとも次の権限が必要です
  - Key Vault の接続文字列 secret を読む権限
  - DataProtection 用 blob への読み書き権限
  - DataProtection 用 Key Vault key の `Get` / `Wrap Key` / `Unwrap Key`

### 適用順

1. 新しいアプリ版をデプロイ可能な状態にし、まだ本番トラフィックは切り替えない
2. 本番用の環境変数を確認する
   - `ASPNETCORE_ENVIRONMENT=Production`
   - `ConnectionStrings__DefaultConnection=<production-db>`
   - `Storage__RootPath=<production-storage-root>`
3. migration を 1 回だけ実行する
4. migration 成功後に新しいアプリ版へ切り替える
5. ログイン、一覧表示、画像 GET などの smoke 確認を行う

ソース checkout から実行する場合:

```bash
dotnet run --project src/PetHealthManagement.Web --no-launch-profile -- --apply-migrations
```

公開済み成果物から実行する場合:

```bash
dotnet PetHealthManagement.Web.dll --apply-migrations
```

PowerShell 例:

```powershell
$env:ASPNETCORE_ENVIRONMENT = 'Production'
$env:ConnectionStrings__DefaultConnection = '<production-db>'
$env:Storage__RootPath = '<production-storage-root>'
dotnet .\PetHealthManagement.Web.dll --apply-migrations
```

### ロールバック方針

- migration 実行前に失敗した場合は、アプリ切り替えを行わず原因を修正して再実行します
- migration 実行後にアプリ不具合が見つかった場合は、まず「前進修正」で短時間に戻せるかを判断します
- 即時復旧が必要で、かつ schema 変更が後方互換でない場合は「アプリを旧版へ戻す + migration 前バックアップから DB を復元」を基本方針にします
- 本番で安易に `database update <oldMigration>` のような Down migration を直接流す運用は採りません。人間レビュー済みで安全性が確認できた場合だけ例外扱いにします
- 復旧後は `__EFMigrationsHistory`、アプリログ、デプロイ記録を確認し、どの migration まで適用されたかを運用メモへ残します

### アプリの戻し方

- 現行構成では deployment slot をまだ使っていないため、**production への戻し方は「既知の良品 ref を再デプロイする」**を正とします
- GitHub Actions の `.github/workflows/rollback-production.yml` を `workflow_dispatch` で手動実行し、`target_ref` に戻したい commit SHA / tag / branch を指定します
- rollback workflow は対象 ref を checkout し、**Release build → full test → publish → Basic 認証の確認 → Azure App Service deploy → post-rollback smoke** を 1 本で実行します
- rollback 後の smoke は `CD` と同じ `APP_BASE_URL` / `SITE_BASIC_AUTH_USERNAME` / `SITE_BASIC_AUTH_PASSWORD` / `SMOKE_TEST_EMAIL` / `SMOKE_TEST_PASSWORD` を使います。`SMOKE_TEST_IMAGE_URL` がある場合だけ認可付き画像 GET も確認します
- 対象 ref がサイトを Basic 認証で閉じることを、デプロイ前に 2 段階で確認します。ビルド前にソースを調べ（`check-site-basic-auth.sh`）、publish 後に成果物を Production として起動して、認証なしで 401 になることを確かめます（`check-published-basic-auth.sh`）。どちらかを満たさなければ、デプロイせずに止まります
- 成果物の確認にはダミーの設定を使い、本番の DB や Azure には接続しません。CI でも同じ確認を実行します
- これらの確認と rollback 後の smoke には、対象 ref のものではなく `main` のスクリプトを使います（古い smoke は、サイトが公開されていても成功するため）
- Basic 認証を入れる前の版に戻したい場合は、その版から作ったブランチに Basic 認証の変更を取り込み、ブランチを `target_ref` に指定します。すぐに表示を止めたい場合は、App Service を停止します
- schema 変更が後方互換でない場合は、アプリの rollback だけでは不整合が残るため、**migration 前バックアップから DB を復元する判断**まで含めて実施します
- 将来 App Service の Standard 以上で slot 運用へ切り替える場合は、staging slot への deploy と swap-back を第一候補として再評価します

### 戻す判断基準

- **即時 rollback**
  - post-deploy smoke が失敗した
  - ログイン / `/Pets` / 設定済みの認可付き画像 GET のどれかが壊れた
  - 本番 5xx が継続して増加し、5 分で **5% 以上** または **10 件以上** を確認した
- **15 分以内に rollback 判断**
  - 未処理例外が 5 分で **10 件以上** 継続し、前進修正の見込みが立たない
  - 平均サーバ応答時間がデプロイ前の **2 倍以上** または **5 秒超** で継続する
  - Application Insights availability test が連続失敗する
- **前進修正を優先**
  - 監視上は健全で、表示崩れや軽微な UX 不具合などユーザー影響が限定的
  - schema rollback を伴わず短時間で修正デプロイできる
- rollback を実施したら、Application Insights、smoke 実行結果、対象 ref、DB 復元の有無を運用メモへ残します

## GitHub Actions デプロイ

- `.github/workflows/cd.yml` は `main` への push と `workflow_dispatch` を契機に、Release の `build -> full test -> publish -> deploy` を実行します
- deploy job は GitHub Environment `production` に紐づけています。承認を入れたい場合は environment protection rules で制御します
- デプロイ先は Azure App Service on Linux を前提とし、Azure への認証は GitHub Actions の OIDC (`azure/login`) を使います
- この workflow はアプリ成果物のデプロイまでを担当します。schema 変更を含むリリースでは、先に `Production Migrations` workflow を流してから deploy job を進めます
- deploy の最後に `scripts/local-smoke.sh --use-existing-app` を実行し、**認証なしのトップが 401 になること / ログイン / 一覧表示** を post-deploy smoke として必須化しています。`SMOKE_TEST_IMAGE_URL` が設定されている場合は **画像 GET** も確認します
- `production` environment に最低限必要な設定は次です
  - Variable: `APP_BASE_URL=https://<app-host>`
  - Variable: `AZURE_WEBAPP_NAME=<app-service-name>`
  - Secret: `AZURE_CLIENT_ID=<federated-credential-client-id>`
  - Secret: `AZURE_TENANT_ID=<tenant-id>`
  - Secret: `AZURE_SUBSCRIPTION_ID=<subscription-id>`
  - Secret: `SITE_BASIC_AUTH_USERNAME=<App Service の SiteBasicAuth__Username と同じ値>`
  - Secret: `SITE_BASIC_AUTH_PASSWORD=<SiteBasicAuth__Password が参照する secret と同じ値>`
  - Secret: `SMOKE_TEST_EMAIL=<smoke-user-email>`
  - Secret: `SMOKE_TEST_PASSWORD=<smoke-user-password>`
- 任意で次を設定します
  - Variable: `SMOKE_TEST_IMAGE_URL=/images/<smoke-image-id>` または `https://<app-host>/images/<smoke-image-id>`（`APP_BASE_URL` と同じオリジンに限る）
- Azure 側では、GitHub の `main` ブランチからこの workflow を信頼する federated credential を作成し、対象 App Service へデプロイ可能な権限を付与します
- App Service のアプリ設定は workflow では変更しません。`ConnectionStrings__DefaultConnection` は Key Vault reference、`Storage__RootPath` は `/home/...`、`SiteBasicAuth__Username` / `SiteBasicAuth__Password` は「サイト全体の Basic 認証」のとおりに事前に構成しておきます
- 手動で再デプロイしたい場合は、Actions の `CD` workflow を `main` で `Run workflow` します
- Production の Admin アカウントを作成・更新したい場合は、Actions の `Production Admin Seed` workflow を `main` で `Run workflow` し、confirm に `seed-production-admin` を入力します。デモデータも投入する場合だけ `PRODUCTION_ADMIN_ENV_FILE` に `DevelopmentSetup__DemoUserPassword` を含め、`seed_demo_data=true` にして、confirm に `seed-production-admin-with-demo-data` を入力します
- smoke 用には、MyPage / Pets にアクセスできる専用ユーザーを運用で用意しておきます。画像 smoke を有効化する場合は、そのユーザーが参照できる維持画像も作成します
- rollback が必要な場合は、Actions の `Rollback Production` workflow を `main` から手動実行し、`target_ref` に既知の良品 ref を指定します

## Application Insights monitoring

- アプリは `Azure.Monitor.OpenTelemetry.AspNetCore` を使って Azure Monitor Application Insights へ request / dependency / exception / `ILogger` ログを送ります
- 接続文字列が未設定なら監視パイプラインは有効化されず、ローカル開発とテストは従来どおり動きます
- ポートフォリオ初期公開では接続文字列を未設定にし、Azure コストとノイズを抑えることを既定運用にします
- 有効化するには App Service 構成に次のいずれかを設定します
  - `APPLICATIONINSIGHTS_CONNECTION_STRING=<application-insights-connection-string>`
  - `AzureMonitor__ConnectionString=<application-insights-connection-string>`
- 既定の Cloud Role Name は `PetHealthManagement.Web` です。別名にしたい場合は `AzureMonitor__ServiceName` で上書きできます
- 任意で次の設定も使えます
  - `AzureMonitor__EnableLiveMetrics=false`（既定）
  - `AzureMonitor__SamplingRatio=0.05..0.2`
  - `AzureMonitor__StorageDirectory=/home/pethealth-monitoring`
- 初期リリースでは次を最低限の監視対象にします
  - 未処理例外
  - 画像アップロード拒否・削除失敗
  - アカウント削除 / Admin 削除の監査寄りログ
  - HTTP request / dependency の失敗率と応答時間
  - availability test による外形監視
- Application Insights 側では少なくとも次のアラートを作る前提です
  - 5xx エラー率の急増
  - 例外件数の急増
  - サーバ応答時間の悪化
  - availability test の失敗

## 画像運用 Runbook

- 本番画像は `Storage__RootPath` 配下で運用します。現行の `FileSystemImageStorageService` は `images/` に本体、`tmp/` に一時ファイルを置きます
- 初期リリースでは Blob mount を使わず、App Service の `/home` 配下を正として扱います。保存先の例は `Storage__RootPath=/home/pethealth-storage` です

### バックアップとライフサイクル

- デプロイ後運用では `Storage__RootPath` 配下をバックアップ対象に含めます。App Service Backup が使えるプランではそれを優先し、未対応プランでは同等の定期コピーを別手段で確保します
- 少なくとも 1 日 1 回の定期バックアップを取り、さらに**画像アップロード/削除実装を変更するリリース前**、**Admin 削除やアカウント削除を伴う保守前**にはオンデマンドのバックアップを追加します
- 画像を戻すときは、いきなり production の `/home/pethealth-storage` を丸ごと上書きせず、まず隔離した場所へ復元して対象の `images/...` だけを確認します。その後に必要なファイルだけを production へ戻し、認可付き `GET /images/{imageId}` の smoke で確認します
- `tmp/` は通常リクエスト完了時に片付く想定ですが、異常終了時の残骸があり得ます。週次運用で `tmp/` に 24 時間超の古いファイルが残っていないか確認し、アプリ停止やメンテナンス時間帯に削除します
- 保存容量、バックアップ時間、CDN 配信、画像ライフサイクル管理がボトルネックになった時点で、`IImageStorageService` 差し替えによる Blob 移行タスクを起票します

### 削除失敗時の運用再試行

- 初期リリースでは画像削除失敗専用の retry queue や定期バッチはまだ持ちません。**Application Insights のログを起点にした運用再試行**を正とします
- 削除失敗は `Failed to delete image file` という warning ログで記録され、`imageCategory`、`ownerId`、`resourceType`、`resourceId`、`phase`、`imageId`、`storageKey` を付けて追跡できます
- 監視画面では次の KQL を起点に、削除失敗の未処理件数を確認します

```kusto
traces
| where message has "Failed to delete image file"
| project
    timestamp,
    severityLevel,
    message,
    imageCategory = tostring(customDimensions.ImageCategory),
    ownerId = tostring(customDimensions.OwnerId),
    resourceType = tostring(customDimensions.ResourceType),
    resourceId = tostring(customDimensions.ResourceId),
    phase = tostring(customDimensions.Phase),
    imageId = tostring(customDimensions.ImageId),
    storageKey = tostring(customDimensions.StorageKey)
| order by timestamp desc
```

- 運用で削除失敗を見つけたら、まず対象画像がまだアプリから参照されていないかを確認します。まだ使われている画像なら削除せず、参照切れなのにファイルが残っている場合だけ `storageKey` の実体を手動削除します
- 手動削除の結果は、`timestamp`、`imageId`、`storageKey`、対応者、結果を運用メモへ残します。ファイルが既に無い場合は「解消済み」としてクローズします
- 同じ `phase` や同じ機能で削除失敗が継続する場合は、運用で吸収し続けず、retry queue / background job / 定期バッチの実装タスクを別 PR で切ります

## 依存関係更新の運用

- `.github/dependabot.yml` で Dependabot version updates を有効にしています
- `NuGet` はリポジトリ直下、`src/**`、`tests/**` を毎週月曜 09:00 JST に確認します
- `GitHub Actions` は毎週月曜 09:30 JST に確認します
- `.NET SDK` は `global.json` を毎月 10:00 JST に確認します
- Dependabot PR は `main` 向けに作成される前提です。通常の CI が通ることを確認してからマージします
- 現在の自動更新対象は `Directory.Packages.props`、`.config/dotnet-tools.json`、GitHub Actions、`global.json` です。ツールマニフェストを直下の `dotnet-tools.json` に置くと Dependabot が読まないため、`.config/` から動かさないでください

## ローカル smoke 確認

- HTTPS プロファイルでアプリを起動し、トップページ、ログイン画面、保護ページのリダイレクト、共通エラーページの応答を確認できます
- `-Email` と `-Password` を渡すと、ログイン後の `MyPage` と `Pets` まで確認します
- `-ImageUrl` / `--image-url` を渡すと、ログイン後に認可付き画像 GET も確認します
- Admin ユーザーで確認する場合は `-ExpectAdmin` を付けると `/Admin/Users` も確認します
- 既に起動済みの環境を叩く場合は `-UseExistingApp` / `--use-existing-app` を使います
- Basic 認証が有効な環境は `local-smoke.sh` で確認します（`local-smoke.ps1` は未対応）。環境変数 `SITE_BASIC_AUTH_USERNAME` と `SITE_BASIC_AUTH_PASSWORD` を設定すると、認証なしのトップが 401 になることも確認します。引数では渡しません
- この 2 つを設定したときは、認証情報を別のサーバーや平文で送らないよう、`--base-url` は `https://<host>[:<port>]` で始まる URL に、`--image-url` はパスか `--base-url` と同じオリジンの URL に限ります。それ以外は、リクエストを送る前に失敗します

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-smoke.ps1 -Email 'admin@example.com' -Password 'Admin123!' -ExpectAdmin
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-smoke.ps1 -UseExistingApp -BaseUrl 'https://localhost:7115' -Email 'smoke@example.com' -Password 'Smoke123!' -ImageUrl '/images/<image-id>'
```

```bash
bash ./scripts/local-smoke.sh
bash ./scripts/local-smoke.sh --email 'admin@example.com' --password 'Admin123!' --expect-admin
bash ./scripts/local-smoke.sh --use-existing-app --base-url 'https://pethealth.example.com' --email 'smoke@example.com' --password 'Smoke123!' --image-url '/images/<image-id>'
```

## セキュリティ既定値

- Development 以外は、サイト全体を Basic 認証で閉じるのが既定です（`/health` を除く）
- 認証 Cookie は `__Host-PetHealthManagement.Auth`、`Secure`、`HttpOnly`、`SameSite=Lax` です
- ゲストの認証 Cookie は非永続で、発行から 8 時間で失効します（延長しません）
- Anti-forgery Cookie は `__Host-PetHealthManagement.AntiForgery`、`Secure`、`HttpOnly`、`SameSite=Strict` です
- HSTS は Development 以外で有効、`Max-Age` は 180 日です
- セキュリティヘッダとして `Content-Security-Policy`、`Referrer-Policy`、`Permissions-Policy`、`X-Content-Type-Options`、`X-Frame-Options` を付与します
- CSP の `script-src` は `'self'` のみです。確認ダイアログや自動送信は inline handler ではなく、`data-confirm` / `data-autosubmit` 属性 + `site.js` のイベントデリゲーションで実装しています
- CSP の `style-src` は、既存 Razor に style 属性が残っているため `'unsafe-inline'` を許可しています
- ASP.NET Core Identity UI の既定ページ（英語）は公開しません。ログイン・新規登録・ログアウト・アカウント管理は `Areas/Identity` のコントローラーで提供し、Razor Pages はマップしないため、それ以外の `/Identity/Account/*`（パスワードリセット、外部ログイン、2FA 設定など）は 404 です

## ログ既定値

- 画像アップロード拒否、保存失敗、ファイル削除失敗は `imageCategory`、`ownerId`、`resourceType`、`resourceId`、`reason`、`storageKey` などの structured fields 付きで記録します
- 高リスクな削除処理は `operation`、`ownerId`、`targetType`、`targetId`、件数情報付きで開始・完了・失敗を記録します
- アカウント削除や Admin によるユーザー削除は `actorUserId` と対象情報を含む監査寄りログを出します
- 未処理例外は `method`、`path`、`traceId`、`userId` を付けて記録します
- Staging / Production では、上記ログは Application Insights に送る前提です
- 永続的な監査ログ保管や高度な運用アラートの詳細化は今後の運用タスクです

## テスト方針

- 単体テストと controller テストは、基本的に `TestDbContextFactory.CreateInMemoryDbContext(...)` による EF Core InMemory を使います
- SQL 変換確認やクエリ数確認は `TestDbContextFactory.CreateSqliteInMemoryContextAsync(...)` による SQLite in-memory を使います
- 明示的なトランザクションを使う処理（削除サービスなど）は、本番の `EnableRetryOnFailure` と同じく再試行する実行戦略を設定した `TestDbContextFactory.CreateRetryingSqliteInMemoryContextAsync(...)` でも検証します。InMemory や既定の SQLite では、実行戦略の外で開始したトランザクションの誤用を検出できないためです
- integration テストは `IntegrationTestWebApplicationFactory` を使い、アプリ DB を EF Core InMemory に差し替えつつ、テストごとの一時 `StorageRoot` を割り当てます
- Playwright E2E テストは `PetHealthManagement.Web.E2ETests` に分離し、テスト用 Kestrel プロキシを実ポートで起動しながら、アプリ DB は EF Core InMemory、画像ストレージは一時 `StorageRoot` に差し替えます
- Playwright E2E テストは既定ではスキップされます。実ブラウザで実行する場合だけ `RUN_PLAYWRIGHT_E2E=1` を設定します
- ファイルベースの画像ストレージテストは `TestFileBackedImageStorageService` を使い、一時ディレクトリへ書き込んで後始末します
- テスト用の一時ストレージは OS の temp 配下に作られ、本番や通常開発の保存先を指さない前提です
- リレーショナル挙動、SQL 変換、クエリ数に依存するテストでは EF Core InMemory ではなく SQLite in-memory を優先します
- GitHub Actions の `minimum-required-checks` は `CiTier=Critical` のテストだけを回し、認証 / 存在秘匿 / 画像の回帰を先に検知します
- `full-regression` は全テストと format を回し、段階導入の間も広い回帰シグナルを維持します

### Playwright E2E テスト

Playwright E2E テストは、専用スクリプトでテストプロジェクトをビルドしてから `RUN_PLAYWRIGHT_E2E=1` を付けて実行します。ブラウザは既定で `chromium` です。

PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-e2e.ps1 -InstallBrowsers
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/test-e2e.ps1
```

Bash:

```bash
bash ./scripts/test-e2e.sh --install-browsers
bash ./scripts/test-e2e.sh
```

別ブラウザで実行する場合は、PowerShell では `-Browser firefox`、Bash では `--browser firefox` を指定します。`dotnet test` へ追加引数を渡す場合は、PowerShell では `-DotnetArgs '--filter','FullyQualifiedName~MyTests'`、Bash では `--` 以降に続けます。

## 参照ドキュメント

- 開発ルール: `AGENTS.md`
- PR と作業ガイド: `CONTRIBUTING.md`
- タスク分割テンプレ: `docs/task-splitting-template.md`
- PR テンプレ: `.github/pull_request_template.md`
- 設計資料: `docs/`
- 実装タスク一覧: `todo.md`
