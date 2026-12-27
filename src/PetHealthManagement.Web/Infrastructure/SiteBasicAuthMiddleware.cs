using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Diagnostics;
using Microsoft.Extensions.Options;
using Microsoft.Extensions.Primitives;

namespace PetHealthManagement.Web.Infrastructure;

// サイト全体を閉じておくための Basic 認証。アプリのログイン（Identity）とは独立し、その手前で判定する。
public sealed class SiteBasicAuthMiddleware
{
    public const string HealthPath = "/health";
    public const string Challenge = "Basic realm=\"PetHealthManagement\", charset=\"UTF-8\"";

    private const string UnresolvedKeyVaultReferencePrefix = "@Microsoft.KeyVault(";

    private readonly RequestDelegate _next;
    private readonly bool _enabled;
    private readonly ExpectedCredentials? _expected;

    public SiteBasicAuthMiddleware(
        RequestDelegate next,
        IOptions<SiteBasicAuthOptions> options,
        ILogger<SiteBasicAuthMiddleware> logger)
    {
        _next = next;

        var settings = options.Value;
        _enabled = settings.Enabled;
        if (!_enabled)
        {
            return;
        }

        var unusableSettings = FindUnusableSettings(settings);
        if (unusableSettings.Count > 0)
        {
            // 起動は止めない。/health を生かしたまま、ほかのリクエストをすべて拒否する。値はログに出さない
            logger.LogError(
                "Site Basic auth is enabled but not usable, so every request except {HealthPath} is refused. unusableSettings={UnusableSettings}",
                HealthPath,
                string.Join(", ", unusableSettings));
            return;
        }

        _expected = new ExpectedCredentials(HashUtf8(settings.Username!), HashUtf8(settings.Password!));
    }

    public Task InvokeAsync(HttpContext context)
    {
        if (!_enabled || IsHealthPath(context.Request.Path))
        {
            return _next(context);
        }

        if (_expected is null)
        {
            return RefuseAsync(
                context,
                StatusCodes.Status503ServiceUnavailable,
                "サイトの設定が完了していないため、表示できません。");
        }

        // UseHttpsRedirection は転送先のポートが分からないと素通しする。ID とパスワードを平文で送らせないよう、
        // HTTPS でなければ認証を求めず、送られてきた値も受け付けない
        if (!context.Request.IsHttps)
        {
            return RefuseAsync(
                context,
                StatusCodes.Status403Forbidden,
                "このサイトは HTTPS で開いてください。");
        }

        if (HasValidCredentials(context.Request.Headers.Authorization, _expected))
        {
            return _next(context);
        }

        context.Response.Headers.WWWAuthenticate = Challenge;
        return RefuseAsync(
            context,
            StatusCodes.Status401Unauthorized,
            "このサイトを開くには、ID とパスワードが必要です。");
    }

    private static bool IsHealthPath(PathString path)
    {
        // PathString の比較は大文字小文字を区別しないため、文字列として完全一致で比べる
        return string.Equals(path.Value, HealthPath, StringComparison.Ordinal);
    }

    private static Task RefuseAsync(HttpContext context, int statusCode, string message)
    {
        // エラーページの再実行（UseStatusCodePagesWithReExecute）に 401 / 403 / 503 を書き換えさせない
        if (context.Features.Get<IStatusCodePagesFeature>() is { } statusCodePages)
        {
            statusCodePages.Enabled = false;
        }

        context.Response.StatusCode = statusCode;
        context.Response.Headers.CacheControl = "no-store";
        context.Response.ContentType = "text/plain; charset=utf-8";
        return context.Response.WriteAsync(message, context.RequestAborted);
    }

    private static bool HasValidCredentials(StringValues authorization, ExpectedCredentials expected)
    {
        if (authorization.Count != 1
            || !AuthenticationHeaderValue.TryParse(authorization[0], out var header)
            || !string.Equals(header.Scheme, "Basic", StringComparison.OrdinalIgnoreCase)
            || string.IsNullOrEmpty(header.Parameter))
        {
            return false;
        }

        var buffer = new byte[header.Parameter.Length];
        if (!Convert.TryFromBase64String(header.Parameter, buffer, out var length))
        {
            return false;
        }

        // ID にコロンは使えないため、最初のコロンで分ける（パスワードには使える。RFC 7617）
        var credentials = buffer.AsSpan(0, length);
        var separatorIndex = credentials.IndexOf((byte)':');
        if (separatorIndex < 0)
        {
            return false;
        }

        // 長さの違いが処理時間に出ないよう、ハッシュ同士を固定時間で比べる。
        // ID の誤りだけで早く返さないよう、&& ではなく & で両方を必ず評価する。
        return MatchesHash(credentials[..separatorIndex], expected.UsernameHash)
               & MatchesHash(credentials[(separatorIndex + 1)..], expected.PasswordHash);
    }

    private static bool MatchesHash(ReadOnlySpan<byte> value, byte[] expectedHash)
    {
        Span<byte> hash = stackalloc byte[SHA256.HashSizeInBytes];
        SHA256.HashData(value, hash);
        return CryptographicOperations.FixedTimeEquals(hash, expectedHash);
    }

    private static byte[] HashUtf8(string value) => SHA256.HashData(Encoding.UTF8.GetBytes(value));

    private static List<string> FindUnusableSettings(SiteBasicAuthOptions settings)
    {
        var unusableSettings = new List<string>();
        if (IsMissing(settings.Username) || settings.Username!.Contains(':'))
        {
            unusableSettings.Add($"{SiteBasicAuthOptions.SectionName}:{nameof(SiteBasicAuthOptions.Username)}");
        }

        if (IsMissing(settings.Password))
        {
            unusableSettings.Add($"{SiteBasicAuthOptions.SectionName}:{nameof(SiteBasicAuthOptions.Password)}");
        }

        return unusableSettings;
    }

    // App Service は解決できない Key Vault 参照を、参照の文字列のままアプリに渡す。それをパスワードとして受け入れない
    private static bool IsMissing(string? value)
    {
        return string.IsNullOrWhiteSpace(value)
               || value.TrimStart().StartsWith(UnresolvedKeyVaultReferencePrefix, StringComparison.OrdinalIgnoreCase);
    }

    private sealed record ExpectedCredentials(byte[] UsernameHash, byte[] PasswordHash);
}
