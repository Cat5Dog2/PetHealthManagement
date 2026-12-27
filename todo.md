# うちの子健康カルテ開発 TODO（実行計画）

> 対象：うちの子健康カルテ（ASP.NET Core MVC + Identity / EF Core / SQL Server、開発：LocalDB、本番：Azure SQL）

---

## 共通：開発ルール

### 共通DoD（Definition of Done）
- ビルド：`./scripts/build.sh`（Windowsは `./scripts/build.ps1`）が **成功**（ローカル or CI）
- テスト：`./scripts/test.sh`（Windowsは `./scripts/test.ps1`）が **成功**（ローカル or CI）
- 変更点に応じてフォーマット：`./scripts/format.sh`（Windowsは `./scripts/format.ps1`）を **実行し差分なし**（導入時）
- 重要な非機能（存在秘匿404 / returnUrl / 画像制限 / 所有者認可）が **壊れていない**（最低限の回帰確認 or 自動テスト）
- PRは小さく（1PR=1目的、レビュー可能なサイズ）

### 共通ルール
- **正式アプリ名**：ユーザー向け表示名は **「うちの子健康カルテ」** を正とする
- **UI方針**：スマホ利用を主対象に、モバイルファーストのレスポンシブUIを正とする
- **PRG（Post/Redirect/Get）**：POST成功後は必ず302でGETへ
- **returnUrl**：Query → hidden → POST で引き回し、`Url.IsLocalUrl()` 等でローカルURLのみ許可
- **存在秘匿(404)**：秘匿対象の所有者不一致・非公開・参照不可は 404
- **所有者認可**：画面入力の `petId` 等を信頼せず、**リソースIDから復元して認可**
- **ページング補正**：`page` 未指定/非数/<=0 は 1
- **命名規約**
  - Query/Route のキーは **lowerCamelCase**（例：`petId`, `healthLogId`, `returnUrl`, `page`）
  - Form は原則 ViewModel のプロパティ名（`asp-for`）に合わせる（多くは PascalCase）
  - 例外：遷移保持など “Query 由来で引き回す値” （`returnUrl`, `page`, `petId` などの hidden/リンク用）は **lowerCamelCase** を正とする
- **Admin(403)**：Adminエリアは非Admin 403（存在秘匿対象ではない）
- **不正入力(400)**：画面を持たないPOSTの不正入力は 400 → `/Error/400`
- **画像URL**：画像配信のURL表記は `/images/{imageId}`（lowercase）を正とする

---

## フェーズ0：プロジェクト準備

> チェックボックスの意味：`[x]` は「方針・成果物が揃っている（または内容が確定）」、`[ ]` は「未実施または未確認」。

### 0.1 ドキュメント整合・運用方針
- [x] 要件・基本設計・API仕様・ER・画面項目/遷移の整合（URL/パラメータ名/ステータスコード/権限制御）
- [x] 仕様の「正」とするルール（矛盾があれば **todo.md に決定事項を追記して正にする**）
- [x] 画像保存方式の方針（`StorageRoot`、`wwwroot`外、配信は `/images/{imageId}`）
- [x] 「存在秘匿(404)」対象の範囲（Pet/HealthLog/ScheduleItem/Visit/Image）
- [x] returnUrl（Open Redirect対策）と「Query → hidden → POST」統一
- [x] 「petIdを信頼しない」（例：完了トグルは scheduleItemId 起点で所有者認可）
- [x] **命名規約チェックリスト**（Query/Route は lowerCamelCase、Formは例外ルール込み、API仕様との一致）を `CONTRIBUTING.md` に追記

### 0.2 リポジトリ/品質ゲート
- [x] CI（ビルド/テスト）最小セット（GitHub Actions等）
- [x] **ブランチ保護**：main への直push禁止、CI必須、レビュー必須
- [x] **CIの段階導入**：最初は「ビルド + 重要シナリオ最小テスト（認証/秘匿/画像）」を必須チェックにする
- [x] tool manifest + `./scripts/format.sh`（Windowsは `./scripts/format.ps1`）を有効化
- [x] 依存関係更新の運用（例：Dependabot/Renovate。必要なら）
- 決定事項：画像処理ライブラリは `SkiaSharp`（MIT）を使う（2026-10 に `SixLabors.ImageSharp` 3.1.12 から移行。2026-09 の「3.x に留める」判断は廃止）。移行の理由：3.1.12 には 2026-10-07 公開の脆弱性が 6 件（high 4・medium 2）あり、修正版の 3.2.0 / 4.1.x はどちらもライセンスキーがないと Release ビルドが失敗する（3.2.0 で確認済み。CI は Debug ビルドのため警告止まりで気付けない）。キーは年次更新で、期限が切れるとビルドできなくなる。
  - 処理は `ImageUploadProcessor` に集約する。寸法はヘッダだけで判定してからデコードし、途中で切れたデータも拒否する。埋め込みの色プロファイルは sRGB に変換して捨て、EXIF・XMP などのメタデータは書き出さない。アニメーション WebP/PNG は先頭フレームだけを残す。
  - `SkiaSharp` と `SkiaSharp.NativeAssets.Linux.NoDependencies` は版が一致しないと実行時に失敗するため、Dependabot の `skiasharp` グループで同時に上げる。
- 決定事項：ローカルツールマニフェストは `.config/dotnet-tools.json` に置く（2026-10 にリポジトリ直下の `dotnet-tools.json` から移動）。Dependabot の NuGet 更新はこのパスしか探さず、直下に置いていた間は `aspnetcore-efcore` グループに `dotnet-ef` を入れても更新 PR に含まれなかった。

> 参考：ローカルの品質ゲート（build/test/format）は `CONTRIBUTING.md` に明文化済み。

### 0.3 Codex/VS Code 運用（整備済 + 任意）
- [x] `AGENTS.md`（最重要ルール/参照順/人間レビュー必須領域）
- [x] `CONTRIBUTING.md`（build/test/format、PRルール）
- [x] `scripts/`（`build.sh`/`test.sh`/`format.sh` と Windows向け `*.ps1` のワンコマンド化）
- [x] タスク分割のテンプレ化（Plan→実装→テスト→PR）※必要なら

### 0.4 完了条件/成果物
- [x] 重要ルール（404秘匿/returnUrl/画像制限/所有者認可）が1ページにまとまっている（AGENTS/CONTRIBUTING）
- [x] PRの品質ゲート（build/test/format方針）が明記されている（CONTRIBUTING）
- [x] `./scripts/build.sh` と `./scripts/test.sh`（Windowsは `*.ps1`）が用意されている
- [x] CIで `dotnet build` / `dotnet test` が回り、PRで落ちる

---

## フェーズ1：環境構築・基盤

### 1.1 ソリューション/プロジェクト作成
- [x] ASP.NET Core MVC プロジェクト作成（.NET 10）
- [x] Identity 組み込み（個別アカウント / Cookie認証）
- [x] 開発用 HTTPS 証明書準備（dev-certs）

### 1.2 設定・シークレット
- [x] `dotnet user-secrets` 初期化
- [x] ConnectionString（LocalDB）設定
- [x] `StorageRoot`（画像保存先）設定
- [x] 環境別設定（Development/Staging/Production）方針を決め、appsettings を整備

### 1.3 ミドルウェア・共通UI
- [x] ルーティング/エリア（Admin）設定
- [x] `UseStatusCodePagesWithReExecute("/Error/{0}")` 等でエラーページ統一
- [x] **POST の後もエラーページを正しく表示する（2026-09 実施・不具合修正）**
- 決定事項：エラーページは元のリクエストの HTTP メソッドのまま再実行されるため、`ErrorController` は antiforgery の検証から外す（`[IgnoreAntiforgeryToken]`。状態を変えない）。また、ステータスコードは引数で受けずにルート値から読み、リクエスト本文を読まない（モデルバインドが大きすぎる・壊れた本文を読んで失敗するため）。これまでは、トークンなしの POST（存在しない URL、antiforgery 失敗、レート制限超過など）が本文なしの 400 になり、トークン付きでも 405 のときは 500 の画面になっていた。
- 決定事項：専用の画面がないステータスコードは近い画面にそろえ、4xx を 500 にはしない。405（メソッド不一致）は 404、それ以外の 4xx は 400、5xx は 500、エラー以外の値は 404 とする。405 を 404 にするのは、存在秘匿の方針に合わせるためと、静的ファイルの fallback（`MapStaticAssets` が追加する GET/HEAD のみの `{**path:file}`）がビルド出力から起動したとき（ローカル実行・テスト）だけあることによる差をなくすため。存在しない URL への POST はローカルでだけ 405 になり、POST 専用の URL への GET（例：`GET /Pets/Delete/{id}`）は本番（発行したアプリ）でだけ 405 になって、これまで本番では 500 の画面が出ていた。405 の `Allow` ヘッダーは外す。テストは既定でビルド出力から起動するため、fallback を外した本番と同じルーティングでも確かめる。
- [x] 共通レイアウト（ヘッダ：未ログイン/ログイン/Admin表示切替）
- [x] CSRF（Anti-forgery）をフォームPOSTへ適用

### 1.4 横断共通部品
- [x] `ReturnUrlHelper`（validate + Query→hidden→POST のテンプレ）を作成
- [x] `PagingHelper`（page補正）を作成
- [x] `OwnershipAuthorizer`（リソースID → PetId/UserId復元 → 所有者チェック → 404秘匿）を作成
- [x] `ErrorController`（`/Error/{statusCode}`：400/403/404/500 の共通表示）を用意
- [x] **命名規約テスト**（Query/Route と、`returnUrl`/`page`/`petId` 等の hidden/リンク用キーが lowerCamelCase になっている）をスモーク的に追加（必要なら）

### 1.5 完了条件/成果物
- [x] ローカル起動→ログイン→基本画面遷移が一周できる（エラーページ含む）
- [x] 環境別設定の読み分け（Development/Staging/Production）が確認できる
- [x] 共通部品（returnUrl/page/認可/秘匿）が最初の1画面で利用されている

---

## フェーズ2：DB/ドメイン（EF Core + マイグレーション）

### 2.1 Entity/DbContext
- [x] `ApplicationDbContext`（Identity + アプリテーブル）整備
- [x] エンティティ実装（Pet/HealthLog/ScheduleItem/Visit/ImageAsset/中間テーブル）
- [x] RowVersion（同時更新）など必要な列の付与
- [x] インデックス・制約（ユニーク、FK、並び順など）

### 2.2 マイグレーション/初期データ
- [x] 初回 Migration 作成・適用
- [x] 開発用 Seed（Species、Adminユーザー/ロール付与手順）
- [x] 本番向け Migration 運用手順（適用順、ロールバック方針）

### 2.3 完了条件/成果物
- [x] 新規環境で「マイグレーション適用→Seed→ログイン→初期表示」まで手順化されている

---

## フェーズ3：画像基盤（アップロード・検証・保存・配信）

### 3.1 画像ストレージ
- [x] `IImageStorageService`（保存/取得/削除）実装（ファイルシステム）
- [x] `StorageRoot/tmp`（一時保存）運用
- [x] デフォルト画像を `wwwroot/images/default/` に配置

### 3.2 画像検証・加工
- [x] 許可拡張子/Content-Type（jpeg/png/webp）検証
- [x] 実データをデコードして画像判定（偽装ファイル拒否）
- [x] EXIF除去・向き正規化（再エンコード）
- [x] 解像度制限（最大辺/総画素数）
- [x] サイズ上限（1ファイル2MB）

### 3.2a 濫用対策
- [x] **リクエストサイズ上限**：Kestrel/`FormOptions.MultipartBodyLengthLimit` 等で上限を設定
- [x] **同時アップロード/連投対策**：ASP.NET Core Rate Limiting（IP/ユーザー）を導入（まずは緩めでOK）
- [x] 画像アップロード失敗時のエラーメッセージ（ユーザー向け/ログ向け）を整理

### 3.3 容量制限
- [x] ユーザー合計100MB管理（UsedImageBytes 更新）
- [x] HealthLog/Visit 添付は最大10枚（既存+追加合算）

### 3.4 画像配信 `GET /images/{imageId}`
- [x] `ImagesController.Get(imageId)` 実装
- [x] 参照元（Avatar/PetPhoto/HealthLog/Visit）を辿って認可
- [x] 非許可/存在不明/参照辿れず/Status=Pending 等は 404（存在秘匿）
- [x] レスポンスヘッダ（Cache-Control/private、nosniff等）

### 3.5 完了条件/成果物
- [x] 画像アップロード→保存→認可付き配信→削除 が一連で動作（異常系：偽装/超過/上限も含む）
- [x] 画像関連のログ方針（削除失敗/拒否理由/例外）が決まっている

---

## フェーズ4：認証・アカウント（MyPage/プロフィール/削除）

### 4.1 MyPage
- [x] `GET /MyPage`：ユーザー情報＋自分のペット一覧表示
- [x] ペット0件時の案内表示

### 4.2 プロフィール編集
- [x] `GET/POST /Account/EditProfile`（DisplayName、AvatarFile）
- [x] `returnUrl` の取り回し（Query→hidden→POST、ローカルURLのみ許可）

### 4.3 アカウント削除（ユーザー自身）
- [x] `GET /Account/Delete`（確認画面）
- [x] `POST /Account/DeleteConfirmed`：関連データ物理削除
- [x] 画像ファイル削除失敗時：DB削除は継続し、失敗識別子をログ出力

### 4.4 完了条件/成果物
- [x] 未ログイン→保護URL→Login→returnUrl復帰が確認できる
- [x] アカウント削除で「関連データが消える/画像削除失敗でも処理継続」が確認できる

---

## フェーズ5：ペット機能（公開プロフィール共有）

### 5.1 ペット一覧（公開＋自分）
- [x] `GET /Pets`：検索（名前部分一致、Speciesフィルタ）
- [x] ページング（10件/ページ、`page`補正：未指定/非数/<=0 は1）
- [x] 表示対象：自分のペット（公開/非公開問わず）＋他人の公開ペット

### 5.2 ペット詳細
- [x] `GET /Pets/Details/{petId}`：公開 or オーナーのみ
- [x] 非公開ペットをオーナー以外が参照：404（存在秘匿）
- [x] オーナーのみ：編集/削除/健康ログ/予定/通院/画像への導線表示

### 5.3 ペット作成/編集/削除
- [x] `GET/POST /Pets/Create`（IsPublic 初期 true）
- [x] `GET/POST /Pets/Edit/{petId}`（オーナーのみ、他人は404）
- [x] 画像置換/削除（RemovePhoto 等）
- [x] `POST /Pets/Delete/{petId}`（関連データ削除、画像も削除）
- [x] すべての POST：PRG（302）+ returnUrl 優先（ローカルのみ）

### 5.4 完了条件/成果物
- [x] 公開/非公開の表示制御（自分と他人）と、秘匿(404)が確認できる

---

## フェーズ6：健康ログ（CRUD + 画像複数）

### 6.1 一覧/詳細
- [x] `GET /HealthLogs?petId=&page=`：RecordedAt降順（同時刻はId降順）
- [x] `GET /HealthLogs/Details/{healthLogId}`：表示専用（画像サムネ→拡大）
- [x] 非オーナーは 404（存在秘匿）

### 6.2 作成/編集
- [x] `GET/POST /HealthLogs/Create?petId=`：RecordedAt（datetime-local）必須、JST(+09:00)として保存
- [x] `GET/POST /HealthLogs/Edit/{healthLogId}`：既存値表示、更新
- [x] 画像追加（複数）・削除（DeleteImageIds）
- [x] 最大10枚制限（既存+追加）とユーザー合計100MB制限

### 6.3 削除
- [x] `POST /HealthLogs/Delete/{healthLogId}`：画像含め削除
- [x] 「画面を持たない」不正は 400（共通エラーページ）

### 6.4 完了条件/成果物
- [x] CRUD + 画像複数 + 制限（10枚/100MB/2MB/解像度）が確認できる

---

## フェーズ7：予定（CRUD + 完了トグル）

### 7.1 一覧/詳細
- [x] `GET /ScheduleItems?petId=&page=`：DueDate昇順
- [x] `GET /ScheduleItems/Details/{scheduleItemId}`：表示専用
- [x] 非オーナーは 404（存在秘匿）

### 7.2 作成/編集/削除
- [x] `GET/POST /ScheduleItems/Create?petId=`
- [x] `GET/POST /ScheduleItems/Edit/{scheduleItemId}`
- [x] `POST /ScheduleItems/Delete/{scheduleItemId}`
- [x] Type（Vaccine/Medicine/Visit/Other）の表示/入力（固定値）

### 7.3 完了トグル
- [x] `POST /ScheduleItems/SetDone/{scheduleItemId}`（isDone必須）
- [x] **petIdを信頼しない**：scheduleItemId から PetId を復元して所有者チェック
- [x] 302遷移：returnUrl 優先、無効なら一覧へ（page維持）

### 7.4 完了条件/成果物
- [x] 完了トグルがパラメータ改ざん（petId）に対して耐性を持ち、サーバ側で scheduleItemId 起点の所有者認可を実施したうえで、PRG（Post/Redirect/Get）および returnUrl による遷移保持が担保されていることを確認できる

---

## フェーズ8：通院履歴（CRUD + 画像複数）

### 8.1 一覧/詳細
- [x] `GET /Visits?petId=&page=`：VisitDate降順
- [x] `GET /Visits/Details/{visitId}`：表示専用（画像サムネ→拡大）
- [x] 非オーナーは 404（存在秘匿）

### 8.2 作成/編集/削除
- [x] `GET/POST /Visits/Create?petId=`
- [x] `GET/POST /Visits/Edit/{visitId}`
- [x] `POST /Visits/Delete/{visitId}`
- [x] 画像追加/削除（最大10枚、ユーザー合計100MB）

### 8.3 完了条件/成果物
- [x] CRUD + 画像複数 + 制限が確認できる

---

## フェーズ9：管理者機能（Admin Area）

### 9.1 ユーザー一覧
- [x] `GET /Admin/Users`（Adminのみ、非Adminは403）
- [x] 一覧表示（検索/ページング必要なら追加）

### 9.2 ユーザー削除
- [x] `POST /Admin/Users/Delete/{userId}`（Adminのみ）
- [x] ユーザー関連データの一括削除（画像含む）
- [x] Adminでも閲覧権限は増やさない（削除のみ）

### 9.3 完了条件/成果物
- [x] 非Adminは403、Adminは削除のみ可能であることが確認できる

---

## フェーズ10：横断（セキュリティ/バリデーション/UX）

### 10.1 returnUrl / Open Redirect対策
- [x] `Url.IsLocalUrl(returnUrl)`（または同等）で検証
- [x] Query→hidden→POST の統一ルール化（画面項目定義に沿う）

### 10.2 ステータスコード・存在秘匿
- [x] 所有者不一致は原則 404（秘匿対象：Pet/HealthLog/ScheduleItem/Visit/Image）
- [x] Adminルート非許可は 403
- [x] 400/403/404/500 を `/Error/{statusCode}` に統一表示
- [x] **Identity UI の既定ページ（英語）を公開しない（2026-09 実施・不具合修正）**
- 決定事項：ログイン・新規登録・アカウント管理（Index / Email / ChangePassword / TwoFactorAuthentication / PersonalData）・ログアウトは `Areas/Identity` のコントローラーで提供し、`AddDefaultIdentity` が同梱する Identity UI の Razor Pages は使わない。Razor Pages はマップしない（`AddRazorPages` / `MapRazorPages` を使わない）ため、外部ログイン・2FA 設定・パスワードリセット・メール確認などの既定ページは 404 になる（FR-080 のスコープ外機能）。既定ページの 500（GenerateRecoveryCodes / Disable2fa / LoginWith2fa）と、既定の DeletePersonalData がペット・画像を残したまま Identity ユーザーだけを削除できる問題もなくなる。
- 決定事項：ログアウトは `POST /Identity/Account/Logout`（`Areas.Identity.AccountController.Logout`）。antiforgery 必須、未ログインでも受け付ける（サインアウトは何もしない）。`returnUrl` はローカル URL のみ受け付け、それ以外は `/` へ遷移する。GET の確認画面は持たない（404）。
- 決定事項（別タスク）：存在しない URL への POST は、共通エラーページの再実行が POST のまま `ErrorController` に届くため、404 ではなく 400（トークンなし）や 500 の画面（トークンあり）になる。既存の挙動で、本件とは別に修正する。

### 10.3 入力バリデーション
- [x] 文字数（例：Name 50、Note 1000等）
- [x] 数値範囲（体重/食事量/散歩時間など）
- [x] date/date-time 形式（dateは yyyy-MM-dd、RecordedAtは datetime-local）

### 10.4 パフォーマンス/運用
- [x] N+1回避（一覧で必要な関連だけInclude）
- [x] 画像配信のキャッシュ方針（private/no-store or ETag）
- [x] ログ（削除失敗、例外、監査的ログが必要なら方針化）

### 10.5 Cookie/ヘッダ（最低限）
- [x] 認証Cookie/Anti-forgery の属性方針（Secure/HttpOnly/SameSite）を決める
- [x] セキュリティヘッダ方針（例：HSTS、CSP（最小）、Referrer-Policy、Permissions-Policy など）を決める

### 10.6 完了条件/成果物
- [x] 「秘匿(404)/403/400」の一貫性と、Open Redirect対策が確認できる
- [x] Cookie/ヘッダの方針がREADMEか運用メモに残っている

---

## フェーズ11：テスト（単体/結合/E2E）

### 11.1 テスト基盤
- [x] テストプロジェクト作成（xUnit等）
- [x] DBテスト戦略（LocalDB/テストDB、トランザクション、データリセット）
- [x] ストレージ（画像）テスト戦略（テスト用StorageRoot、クリーンアップ）

### 11.2 重要シナリオ
- [x] 認証：未ログイン→保護URL→Login→returnUrl復帰
- [x] 存在秘匿：他人の非公開Pet/健康情報/画像が404
- [x] 画像：拡張子偽装、2MB超、解像度超、合計100MB超、最大10枚超
- [x] PRG：POST成功→302→一覧/詳細、returnUrl優先
- [x] Admin：非Admin 403、Admin削除の一括削除

### 11.3 既存のテスト設計書
- [x] 画面単位テストケース表（`test-cases-by-screen.md`）

### 11.4 テストケース反映
- [x] 画面単位テストケース表の項目を、結合テスト/E2Eに落とし込み

### 11.5 完了条件/成果物
- [x] CIで主要シナリオが自動で回り、回帰を検知できる（最低限：認証/秘匿/画像制限）

---

## フェーズ12：デプロイ（Azure想定）

### 12.1 Azure リソース
- [x] App Service（Linux/Windowsどちらでいくか決定）
- 決定事項：本番 Web ホストは **Azure App Service on Linux** を正とする。ポートフォリオ公開の初期構成では **Free F1** を使い、画像保存先は `Storage__RootPath` で `/home` 配下の絶対パスを与える。独自ドメイン、SLA、スケールアウトが必要になったら Basic 以上へ上げる。
- [x] Azure SQL Database
- 決定事項：本番 DB は **Azure SQL Database single database** を正とする。ポートフォリオ公開の初期構成では **Azure SQL Database free offer** を第一候補にし、無料枠超過時は **Auto-pause the database until next month** を選んで課金継続を避ける。商用本番や常時安定稼働へ移す場合は **vCore-based / General Purpose / Provisioned** を再評価する。
- [x] Azure コスト管理
- 決定事項：Azure リソース作成前に **Cost Management の Budget Alert** を作り、月 500 円から 1,000 円程度の予算で 50% / 80% / 100% 通知を設定する。App Service Free F1 と Azure SQL free offer を使っても、Key Vault、Storage、Application Insights、通信量の小額課金は監視する。
- [x] 機密情報：App Service構成 or Key Vault
- 決定事項：機密値は **Azure Key Vault** を正とし、App Service 構成には **Key Vault reference** と非機密設定のみを置く。App Service では system-assigned managed identity を使う。
- [x] 画像ストレージ：当面はApp Serviceの永続性/容量/スケール課題を検討（必要ならBlobへ移行計画）
- 決定事項：初期リリースでは **App Service on Linux の `/home` 配下**に画像を保存し、`Storage__RootPath` で専用ディレクトリを与える。Blob へ移行する場合は mount ではなく **`IImageStorageService` の実装差し替え**で対応する。
- [x] **DataProtection キー永続化**（複数インスタンス/再デプロイでもCookie復号できるように Blob/Files/KeyVault など）
- 決定事項：Staging / Production の DataProtection キーは **Azure Blob Storage** に永続化し、**Azure Key Vault key** で保護する。`ApplicationName` は **`PetHealthManagement.Web`** に固定し、App Service では system-assigned managed identity を使う。

### 12.2 リリース手順
- [x] CI/CD（ビルド→テスト→デプロイ）
- 決定事項：GitHub Actions の `CD` workflow を追加し、`main` への push または `workflow_dispatch` を契機に **Release build → full test → publish artifact → Azure App Service deploy** を実行する。deploy job は GitHub Environment `production` を使い、Azure 認証は OIDC（`azure/login`）で行う。
- [x] Migration適用手順（デプロイ時の実行方式を決める）
- 決定事項：migration は App Service 起動時に自動実行せず、GitHub Actions の `Production Migrations` workflow を **手動実行**して GitHub Actions runner から Azure SQL へ 1 回だけ適用する。接続文字列は Key Vault から取得し、成功後に `CD` workflow の deploy job を進める。
- 決定事項：Production の Admin ロール/ユーザー seed は GitHub Actions の `Production Admin Seed` workflow を **手動実行**して行う。Admin アカウント値はコミットせず、GitHub Environment `production` の Secret `PRODUCTION_ADMIN_ENV_FILE` に `.env` 形式で保存する。Production のデモデータ seed は `seed_demo_data=true` と確認語 `seed-production-admin-with-demo-data` を明示した場合だけ実行し、通常デモユーザーと各ユーザーのデモデータも作成する。Production でデモユーザーを作る場合は `DevelopmentSetup__DemoUserPassword` も必須にする。
- [x] ログ/監視（Application Insights等）
- 決定事項：アプリ監視は **Azure Monitor Application Insights + Azure Monitor OpenTelemetry Distro** を正とし、`APPLICATIONINSIGHTS_CONNECTION_STRING`（または `AzureMonitor__ConnectionString`）がある場合のみ有効化する。ポートフォリオ初期公開では未設定を既定運用にし、必要になった時だけ低サンプリングで有効化する。Cloud Role Name は既定で `PetHealthManagement.Web`、必要に応じて `AzureMonitor__ServiceName` で上書きする。
- [x] **スモークテスト**（ログイン/一覧表示/画像GET）を「リリース後の必須チェック」にする
- 決定事項：GitHub Actions の `CD` workflow で deploy 後に `scripts/local-smoke.sh --use-existing-app` を必須実行し、`APP_BASE_URL`・`SMOKE_TEST_EMAIL`・`SMOKE_TEST_PASSWORD` を使って **ログイン / Pets 一覧** を確認する。`SMOKE_TEST_IMAGE_URL` が設定されている場合のみ **認可付き画像 GET** も確認する。

### 12.3 ロールバック/復旧（Runbook）
- [x] アプリの戻し方（例：デプロイスロット/直前ビルドへ戻す）を手順化
- 決定事項：現行構成では deployment slot は使わず、GitHub Actions の `Rollback Production` workflow を **手動実行**して、指定した既知の良品 `target_ref` を production に再デプロイする。rollback 後は `CD` と同じ smoke 条件で再確認する。
- [x] DB変更の扱い（基本は前進マイグレーション or バックアップ復元等）を方針化
- 決定事項：DB 変更は **前進マイグレーションを基本**とし、即時復旧が必要で schema 変更が後方互換でない場合は **migration 前バックアップからの復元**を正とする。`database update <oldMigration>` のような **直接の Down migration は通常運用にしない**。
- [x] 失敗検知の基準（エラー率/例外/応答時間など）と「戻す判断」を決める
- 決定事項：rollback 判断は **smoke 失敗を最優先**とし、Application Insights では `5xx >= 5% or 10件/5分`、`未処理例外 >= 10件/5分`、`平均応答時間がデプロイ前の2倍以上または5秒超で継続`、`availability test 連続失敗` を目安にする。

### 12.4 画像運用の紐づけ（Runbook）
- [x] 画像バックアップ/ライフサイクルの手順を「デプロイ後運用」に紐づけて文書化
- 決定事項：画像バックアップは **`Storage__RootPath` 配下全体**を対象にし、日次バックアップ + 画像処理変更前/削除系保守前のオンデマンドバックアップを正とする。復元は隔離先で確認後、必要な `images/...` のみ production に戻す。`tmp/` の残骸は週次点検で掃除する。
- [x] 画像削除失敗の再試行（リトライキュー/定期バッチ等）を運用タスクとして位置づけ
- 決定事項：初期リリースでは retry queue / 定期バッチはまだ入れず、**Application Insights の `Failed to delete image file` ログを起点にした運用再試行**を正とする。参照切れ確認後に手動削除し、失敗が継続する場合は別タスクで自動再試行を実装する。

### 12.5 完了条件/成果物
- [x] 「デプロイ→マイグレーション→スモーク→監視→ロールバック」まで1本の手順書になっている
- 決定事項：Azure 運用手順の正本は `README.md` とし、デプロイ・Migration・smoke・監視・rollback・画像運用 Runbook を同じ文書で更新していく。

---

## 追加タスク（初期リリース対象外 / 必要に応じて）
- 決定事項：このセクションの未チェック項目は第2段階以降または任意改善の候補とし、初期リリースの未完了要件としては扱わない。
- [x] **第1段階UI刷新**：正式アプリ名「うちの子健康カルテ」への表示統一、共通レイアウトのモバイルファースト化、既存機能（Home/MyPage/Pets/HealthLogs/ScheduleItems/Visits/Account）のスマホ向けカード/フォームUI化
- [x] **第1段階UIの範囲整理**：健康分析、月間カレンダー、通知設定、データバックアップ、利用規約、アプリについて等は新機能扱いとし、第1段階では未実装リンクやダミー画面を追加しない
- [x] **ペットプロフィール項目の仕様反映**：`Sex` / `BirthDate` / `AdoptedDate` は正式仕様に残し、Entity / Migration / ViewModel / View / テストへ反映済み
- [x] **モバイルUI/UX改善（2026-07 実施）**
- 決定事項：ボトムナビは **ホーム(/MyPage) / ペット(/Pets) / 記録(/HealthLogs/Record) / 設定(/Account/EditProfile)** の4項目（アイコン+ラベル、`aria-current` で現在地表示、768px 以上では非表示で上部ナビに一本化）を正とする。
- 決定事項：`GET /HealthLogs/Record` を追加し、日次記録の入口とする（ペット0匹→ `/Pets/Create`、1匹→作成へ302、2匹以上→ペット選択画面）。
- 決定事項：ログイン済みユーザーの `/` アクセスは `/MyPage` へ 302 リダイレクトする（トップは未ログイン専用）。
- 決定事項：POST 成功後は TempData（キー `StatusMessage`、文言は `Infrastructure/StatusMessages.cs`）による共通ステータスアラートで結果を表示する。
- 決定事項：削除系フォームは全画面で `confirm` ダイアログを必須にする。アカウント削除の導線は MyPage からプロフィール編集画面内の危険領域へ移動する。
- 決定事項：一覧のページャは「前へ / 現在・総ページ / 次へ」形式、一覧カードの空項目は非表示（「-」を出さない）を正とする。
- 決定事項：健康ログの `StoolCondition` はセレクト入力（未選択/良好/普通/軟便/下痢/血便/便秘。選択肢外の既存値は編集時に保持）とする。DB スキーマと最大長制約は変更しない。
- 決定事項：健康ログ一覧に体重推移のインライン SVG グラフ（体重2件以上で表示、直近最大20件）を表示する。外部チャートライブラリは導入しない。
- 決定事項：PWA 対応として `manifest.webmanifest` とアイコン（192/512/maskable/apple-touch-icon）、`theme-color` を配信する。Service Worker は導入しない。
- [x] **モバイルUI/UXフォローアップ（2026-07 実施・レビュー指摘対応）**
- 決定事項：アプリ共通のステータスアラートの TempData キーは **`AppStatusMessage`**（`Infrastructure/StatusMessages.cs`）とする。Identity 管理画面の `StatusMessage` キーとは共存させ、二重表示・スタイル誤適用を避ける。
- 決定事項：CSP の `script-src` は **`'self'` のみ**とする。確認ダイアログは `data-confirm`、変更時自動送信は `data-autosubmit` 属性 + `site.js` のイベントデリゲーションで実装し、inline handler は追加しない。`style-src` の `'unsafe-inline'` は style 属性が残る間のみ許可。
- 決定事項：OS のダークモード（`prefers-color-scheme: dark`）に追従した配色を `site.css` で提供する（JSやテーマ切替UIは持たない）。`theme-color` メタはライト/ダーク2値を配信する。
- 決定事項：`/HealthLogs/Record` は**記録ハブ**とし、ペット2匹以上の選択画面ではペットごとに健康ログ/予定/通院の作成リンクを出す。1匹なら健康ログ作成へ直行（最短動線を維持）。
- 決定事項：体重推移グラフは**一覧の1ページ目のみ**表示・クエリ実行する。ログはあるが体重2件未満の場合は案内文を表示する。
- 決定事項：一覧ページャは共有パーシャル **`Views/Shared/_ListPager.cshtml`**（`ListPagerViewModel`）に統一する（Admin 含む全5画面）。
- 決定事項：画像URLの組み立て・デフォルト画像は **`Helpers/ImageUrlHelper`**、便の様子の選択肢は **`Models/StoolConditionCatalog`** に集約する。
- 決定事項：`Areas/Admin/Views/_ViewImports.cshtml` を追加し、Admin エリアでも tag helper（フォームURL生成・antiforgery 注入）を有効化する（欠落による潜在バグの修正）。
- 決定事項：ボトムナビの余白（`padding-bottom`）はログイン時のみ `body.has-bottom-nav` で確保し、未ログインページに無駄な余白を残さない。apple-touch-icon は iOS が角丸マスクを適用するため**全面塗りの正方形**で生成する。
- [x] **削除処理のトランザクションを EF Core 実行戦略の中で実行（2026-09 実施・不具合修正）**
- 決定事項：明示的なトランザクションは **`Database.CreateExecutionStrategy()` のコールバック内で開始する**（`EnableRetryOnFailure` と併用するため）。戦略の外で開始すると `SaveChanges` が `InvalidOperationException` になり、SQL Server（本番・LocalDB）でアカウント削除（本人・Admin）/ペット/健康ログ/通院履歴の削除が失敗していた。
- 決定事項：コールバックは再試行で再実行されるため、中では DB 操作（トランザクション開始 → Remove → `SaveChanges` → Commit）だけを行う。画像ファイル削除と完了ログはコミット成功後に1回だけ行う。失敗時のロールバックはトランザクションの破棄（`await using`）で行う。
- 決定事項：`SaveChanges` は `acceptAllChangesOnSuccess: false` とし、コミット成功後に `ChangeTracker.AcceptAllChanges()` する（コミット失敗で再試行されても同じ変更を送り直すため）。画像使用量（`UsedImageBytes`）の減算後の値はコールバックの外で1回だけ求める。
- 決定事項：再試行する実行戦略との組み合わせは InMemory / 既定の SQLite では検出できないため、削除系のテストは再試行する実行戦略を設定した SQLite（`TestDbContextFactory.CreateRetryingSqliteInMemoryContextAsync`）でも検証する。
- [x] **ゲストログイン（お試し利用）（2026-09 実施）**：ポートフォリオの読み手（採用側のエンジニア）が新規登録なしでアプリを試せるようにする
  - [x] 仕様書（要件定義 FR-090〜093、基本設計、API仕様、画面項目定義、画面遷移図、UIワイヤー、テストケース）と README の更新
  - [x] `POST /Identity/Account/GuestLogin`（ゲスト作成・サンプルデータ・サインイン・レート制限・`GuestLogin` 設定）
  - [x] ゲストの利用制限（ペットは常に非公開、`/Identity/Account/Manage` 配下は 403、導線の非表示）と画面（Home/Login のボタン、共通レイアウトのバナー）
  - [x] 期限切れゲストの自動削除（`BackgroundService`）
  - [x] テスト（統合・自動削除・E2E）と LocalDB での確認
  - [ ] 本番でのゲストログイン確認と、レート制限の単位（`RemoteIpAddress`）の確認（マージ後に実施）
- 決定事項：ゲストは実際の Identity ユーザーとして作る（UserName `guest-{Guid:N}`、メールアドレス・パスワードなし、表示名「ゲスト」）。サインインは `PasswordSignInAsync` ではなく `SignInAsync` で行う。
- 決定事項：ゲストの識別と有効期限は、ユーザー claim `pethealth:guest-expires-at`（値は UTC の ISO 8601「O」形式）で持つ。本番の Migration は手動で適用するため、スキーマ変更によるデプロイ順序の制約を増やさない（Migration を追加しない）。
- 決定事項：有効期間は **8 時間**。認証 Cookie は `IsPersistent = false`、`AllowRefresh = false`、`ExpiresUtc = 期限` で発行し、延長しない。
- 決定事項：エンドポイントは `POST /Identity/Account/GuestLogin`（`Areas/Identity/Controllers/AccountController`、`AllowAnonymous`）。CSRF 対策は既存のグローバル antiforgery フィルタで行う。専用のレート制限（**IP 単位の固定窓、10 分に 5 回**。429 は既存の `OnRejected`）を掛ける。ログイン済みの場合はゲストを作らずにリダイレクトする。成功時は 302 で `/MyPage`（`returnUrl` はローカル URL のみ受け付ける）。
- 決定事項：設定 `GuestLogin:Enabled`（false の場合はボタンを表示せず、POST は 404）と `GuestLogin:CleanupEnabled`（自動削除の有効/無効。テストでは無効にする）を持つ。`appsettings.json` の既定はどちらも有効。
- 決定事項：ゲストにはサンプルデータとして、管理者用デモペット（こむぎ・ルナ・まめ と、その健康ログ・予定・通院履歴。ポートフォリオの画面キャプチャと同じデータ）を **`IsPublic = false`** で作る。画像は作らない。定義は `Services/DemoPetCatalog` を `DevelopmentSetupService` と共有する。ユーザー・claim・サンプルデータは 1 回の `SaveChanges` でまとめて保存し、一部だけ残らないようにする。
- 決定事項：ペット一覧は `OwnerId == userId || IsPublic` で他の利用者の公開ペットを表示するため、**ゲストのペットは常に非公開**にする。`Pets` の Create / Edit の POST ではゲストの `IsPublic` を false に固定し、`_PetForm` ではゲストに公開チェックボックスの代わりに説明文を表示する。
- 決定事項：`/Identity/Account/Manage` 配下（メールアドレス・パスワード・2FA・個人データなど）はゲストに **403** を返す。ゲスト claim を持たないことを条件にする認可ポリシー `NonGuest` を `ManageController` に適用する。Identity UI 既定の Razor Pages は公開しないため（10.2）、`SetPassword` などの既定ページはゲストを含め誰にも 404 になる。`_LoginPartial` の「アカウント」リンクと MyPage の「パスワード変更」はゲストに表示しない。`/Account/EditProfile` と `/Account/Delete`（本人による削除。パスワード不要）はゲストも使える。
- 決定事項：Home（未ログイン時）と Login に「ゲストとして試す」ボタン（POST フォーム、「登録不要」「8時間後に自動削除」の注記）を置く。ポートフォリオのデモリンクはサイトのトップを指すため、Home のボタンを主導線とする。共通レイアウトにゲスト用バナーを表示し、削除予定時刻を日本時間（`TimeSpan.FromHours(9)`）で示す。CSP は `script-src 'self'` のみのため、inline の JavaScript は使わない。
- 決定事項（2026-10-14、既存DBを維持して料金を抑制）：期限切れゲストは、HTTP リクエストによる実際の DB 利用後に `BackgroundService` で整理する。EF Core の接続クローズ時に通知し、最大 5 分に 1 回・待機キューは 1 件とする。起動時の整理と DB 定期ポーリングは行わず、整理自身の DB 接続や migration/seed は通知元にしない。期限に猶予 5 分を加えた時刻を過ぎたゲストを、1 回に最大 50 件、1 件ずつ別のスコープで `IUserDataDeletionService.DeleteUserAsync` により削除する（関連データ・画像ファイルを含む。claim は DB のカスケードで消える）。1 件ごとに例外をログに残して処理を続ける。Admin ロールを持つユーザーと、期限を読めない claim のユーザーは削除しない。
- 決定事項：DB を利用しない期間の期限切れゲストは、次の DB 利用後に整理する。認証 Cookie は 8 時間の期限で失効するため、物理削除が遅れても期限後にゲストとして操作されることはない。
- 決定事項：監視用の `GET /health` は匿名で 200・`text/plain` の `Healthy` を返す。ルーティング後に短絡し、Cookie 検証・DB 接続・ゲスト整理を行わない。Azure SQL の既存無料オファーと超過課金設定は維持し、最小 vCore・自動休止・接続ツールの切断・消費量の監視で費用を抑える。無料枠内を保証する仕様ではない。
- 決定事項（要確認）：レート制限の単位は `HttpContext.Connection.RemoteIpAddress`。アプリは転送ヘッダー（`X-Forwarded-For`）を処理していないため、App Service 上では前段のロードバランサーの IP になり、全利用者で 1 つの枠を共有する可能性がある。本番での値を確認し、必要なら `ASPNETCORE_FORWARDEDHEADERS_ENABLED` の設定などを別タスクで判断する。
- [x] **サイト全体の Basic 認証（2026-12 実施）**：本番サイトを普段は閉じておき、見せたい人にだけ URL とパスワードを渡す
  - [x] `SiteBasicAuthMiddleware` と設定 `SiteBasicAuth`、統合テスト
  - [x] デプロイ後・rollback 後の smoke（`scripts/local-smoke.sh`、`cd.yml`、`rollback-production.yml`）の対応
  - [x] 仕様書と README の更新
  - [ ] 本番の App Service と GitHub Environment `production` の設定（マージ前に実施）
- 決定事項：対象は `/health`（完全一致）を除く全パスとし、HTTPS への転送の後、ルーティングと Identity の認証より前で判定する。401 / 403 / 503 は共通エラーページに置き換えない。HTTPS へ転送できない HTTP のリクエストには、認証を求めず 403 を返す。AGENTS.md 0.1 のステータスコードの規則は、Basic 認証を通ったリクエストに適用する。
- 決定事項：既定は有効とし、Development（自動テストを含む）だけ無効にする。有効なのに ID かパスワードを使えない場合は、起動を止めずに `/health` 以外へ 503 を返す（`/health` を保ち、Free F1 での再起動の繰り返しを避けるため）。
- 決定事項：パスワードは Key Vault reference、ID は App Service の設定で渡す。smoke 用には同じ値を Secret `SITE_BASIC_AUTH_USERNAME` / `SITE_BASIC_AUTH_PASSWORD` に置き、スクリプトへは引数ではなく環境変数で渡す。
- 決定事項：デプロイ後の起動待ちは、認証ありのトップが 200、認証なしのトップが 401 の両方になるまで待つ（切り替え中は旧版が応答することがあるため）。
- 決定事項：smoke は、認証情報を渡されたときは `https://` のサイト自身にだけリクエストを送る。URL が別オリジンの場合や、オリジンを読み取れない場合は、送る前に失敗させる。
- 決定事項：`Rollback Production` は、サイトを Basic 認証で閉じない `target_ref` をデプロイ前に拒否する。ソースの記述だけでは本番で有効になる保証がないため、publish した成果物を Production として起動し、認証なしで 401 になることまで確かめる。同じ確認を CI でも実行する。これらの確認と rollback 後の smoke には `main` のスクリプトを使う。
- [ ] **第2段階以降の候補**：健康ログを使った分析画面、予定を使った月間カレンダー画面、設定画面の拡張（通知/バックアップ/規約/アプリ情報）
- [ ] 監査ログ（Admin削除など）
- [ ] UI改善（入力補助のさらなる拡充、削除確認のモーダル化、一覧の検索条件保持）
- [ ] 将来のストレージ差し替え（ファイル→Blob）
