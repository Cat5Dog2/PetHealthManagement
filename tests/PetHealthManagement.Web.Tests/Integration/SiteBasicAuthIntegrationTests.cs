using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using PetHealthManagement.Web.Infrastructure;
using PetHealthManagement.Web.Tests.Infrastructure;

namespace PetHealthManagement.Web.Tests.Integration;

[Trait("CiTier", "Critical")]
public partial class SiteBasicAuthIntegrationTests
{
    private const string Username = "reviewer";
    private const string Password = "p@ss:word/テスト";
    private const string GuestLoginPath = "/Identity/Account/GuestLogin";
    private const string LoginPath = "/Identity/Account/Login";

    [Theory]
    [InlineData("/")]
    [InlineData("/Identity/Account/Login")]
    [InlineData("/Identity/Account/Register")]
    [InlineData("/MyPage")]
    [InlineData("/Admin/Users")]
    [InlineData("/images/3fa85f64-5717-4562-b3fc-2c963f66afa6")]
    [InlineData("/css/site.css")]
    [InlineData("/js/site.js")]
    [InlineData("/favicon.ico")]
    [InlineData("/manifest.webmanifest")]
    [InlineData("/Error/404")]
    [InlineData("/no-such-path")]
    public async Task RequestWithoutCredentials_IsChallenged(string path)
    {
        await using var factory = CreateGatedFactory();
        using var client = factory.CreateAnonymousClient();

        using var response = await client.GetAsync(path);

        await AssertChallengedAsync(response);
    }

    [Theory]
    [InlineData(LoginPath)]
    [InlineData("/Identity/Account/Register")]
    [InlineData(GuestLoginPath)]
    public async Task PostWithoutCredentials_IsChallenged_AndCreatesNoUser(string path)
    {
        await using var factory = CreateGatedFactory();
        await factory.ResetDatabaseAsync(_ => Task.CompletedTask);
        // antiforgery まで正しいリクエストでも、Basic 認証がなければ処理しない
        var antiforgery = await factory.CreateAnonymousAntiforgeryRequestDataAsync();
        using var client = factory.CreateAnonymousClient();
        client.DefaultRequestHeaders.Add("Cookie", antiforgery.CookieHeaderValue);
        using var form = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            [antiforgery.FormFieldName] = antiforgery.RequestToken
        });

        using var response = await client.PostAsync(path, form);

        await AssertChallengedAsync(response);
        Assert.Equal(0, await factory.ExecuteDbContextAsync(dbContext => dbContext.Users.CountAsync()));
    }

    [Theory]
    [InlineData(Username, "wrong")]
    [InlineData("wrong", Password)]
    [InlineData("wrong", "wrong")]
    [InlineData(Username, "")]
    [InlineData("", "")]
    [InlineData("Reviewer", Password)]
    [InlineData(Username, Password + "x")]
    [InlineData(Username, "p@ss")]
    public async Task RequestWithWrongCredentials_IsChallenged(string username, string password)
    {
        await using var factory = CreateGatedFactory();
        using var client = factory.CreateAnonymousClient();
        client.DefaultRequestHeaders.Authorization = CreateBasicHeader(username, password);

        using var pageResponse = await client.GetAsync("/");
        using var staticFileResponse = await client.GetAsync("/css/site.css");

        await AssertChallengedAsync(pageResponse);
        await AssertChallengedAsync(staticFileResponse);
    }

    [Theory]
    [InlineData("Basic")]
    [InlineData("Basic not-base64!")]
    [InlineData("Basic cmV2aWV3ZXI=")] // コロンのない "reviewer"
    [InlineData("Bearer cmV2aWV3ZXI6cGFzcw==")]
    public async Task RequestWithMalformedAuthorizationHeader_IsChallenged(string authorization)
    {
        await using var factory = CreateGatedFactory();
        using var client = factory.CreateAnonymousClient();
        client.DefaultRequestHeaders.TryAddWithoutValidation("Authorization", authorization);

        using var response = await client.GetAsync("/");

        await AssertChallengedAsync(response);
    }

    [Fact]
    public async Task CorrectCredentials_KeepExistingPagesAndErrorHandling()
    {
        await using var factory = CreateGatedFactory();
        await factory.ResetDatabaseAsync(_ => Task.CompletedTask);
        using var client = CreateAuthorizedClient(factory);

        using var homeResponse = await client.GetAsync("/");
        using var loginResponse = await client.GetAsync(LoginPath);
        using var staticFileResponse = await client.GetAsync("/css/site.css");
        using var protectedResponse = await client.GetAsync("/MyPage");
        using var notFoundResponse = await client.GetAsync("/no-such-path");

        Assert.Equal(HttpStatusCode.OK, homeResponse.StatusCode);
        AssertSecurityHeaders(homeResponse);
        // この属性がないと、ブラウザは manifest だけ認証情報なしで取得して 401 になる
        Assert.Contains(
            "<link rel=\"manifest\" href=\"/manifest.webmanifest\" crossorigin=\"use-credentials\" />",
            await homeResponse.Content.ReadAsStringAsync(),
            StringComparison.Ordinal);
        Assert.Equal(HttpStatusCode.OK, loginResponse.StatusCode);
        Assert.Equal(HttpStatusCode.OK, staticFileResponse.StatusCode);
        Assert.Equal("text/css", staticFileResponse.Content.Headers.ContentType?.MediaType);
        // アプリの未ログインの扱い（ログイン画面へ 302）は変わらない
        Assert.Equal(HttpStatusCode.Redirect, protectedResponse.StatusCode);
        Assert.Equal(LoginPath, protectedResponse.Headers.Location?.AbsolutePath);
        // エラーページは再実行でもう一度 Basic 認証を通るが、同じヘッダーなので表示できる
        Assert.Equal(HttpStatusCode.NotFound, notFoundResponse.StatusCode);
        Assert.Contains("404 Not Found", await notFoundResponse.Content.ReadAsStringAsync(), StringComparison.Ordinal);
    }

    [Fact]
    public async Task CorrectCredentials_KeepGuestLoginWorking()
    {
        await using var factory = CreateGatedFactory();
        await factory.ResetDatabaseAsync(_ => Task.CompletedTask);
        using var client = CreateAuthorizedClient(factory);
        var loginHtml = await client.GetStringAsync(LoginPath);
        using var form = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["__RequestVerificationToken"] = AntiforgeryTokenRegex().Match(loginHtml).Groups[1].Value
        });

        using var guestLoginResponse = await client.PostAsync(GuestLoginPath, form);
        using var myPageResponse = await client.GetAsync("/MyPage");

        Assert.Equal(HttpStatusCode.Redirect, guestLoginResponse.StatusCode);
        Assert.Equal("/MyPage", guestLoginResponse.Headers.Location?.OriginalString);
        Assert.Equal(HttpStatusCode.OK, myPageResponse.StatusCode);
    }

    // アプリのログイン Cookie だけでは通さない（Basic 認証とアプリの認証は独立している）
    [Fact]
    public async Task SignedInUserWithoutBasicCredentials_IsChallenged()
    {
        await using var factory = CreateGatedFactory();
        using var client = factory.CreateAuthenticatedClient("owner-user");

        using var response = await client.GetAsync("/MyPage");

        await AssertChallengedAsync(response);
    }

    [Fact]
    public async Task Health_IsOpenWithoutCredentials()
    {
        await using var factory = CreateGatedFactory();
        using var client = factory.CreateAnonymousClient();

        using var response = await client.GetAsync("/health?source=monitor");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("Healthy", await response.Content.ReadAsStringAsync());
    }

    [Theory]
    [InlineData("GET", "/health/")]
    [InlineData("GET", "/Health")]
    [InlineData("GET", "/healthz")]
    [InlineData("GET", "/health/details")]
    // /health 自体は対象外だが、405 の後に再実行されるエラーページは Basic 認証の対象になる
    [InlineData("POST", "/health")]
    public async Task OnlyTheExactHealthEndpoint_IsOpen(string method, string path)
    {
        await using var factory = CreateGatedFactory();
        using var client = factory.CreateAnonymousClient();
        using var request = new HttpRequestMessage(new HttpMethod(method), path);

        using var response = await client.SendAsync(request);

        await AssertChallengedAsync(response);
    }

    [Theory]
    [InlineData(null, null)]
    [InlineData(Username, null)]
    [InlineData(null, Password)]
    [InlineData("", "")]
    [InlineData(Username, "   ")]
    [InlineData("name:with-colon", Password)]
    [InlineData(Username, "@Microsoft.KeyVault(SecretUri=https://example.vault.azure.net/secrets/site-password)")]
    public async Task EnabledWithoutUsableCredentials_RefusesEverythingExceptHealth(string? username, string? password)
    {
        await using var factory = CreateFactory(username, password);
        using var client = factory.CreateAnonymousClient();
        client.DefaultRequestHeaders.Authorization = CreateBasicHeader(username ?? string.Empty, password ?? string.Empty);

        foreach (var path in new[] { "/", LoginPath, "/css/site.css", "/Error/500", "/no-such-path" })
        {
            using var response = await client.GetAsync(path);

            Assert.Equal(HttpStatusCode.ServiceUnavailable, response.StatusCode);
            Assert.Empty(response.Headers.WwwAuthenticate);
            Assert.DoesNotContain("<html", await response.Content.ReadAsStringAsync(), StringComparison.OrdinalIgnoreCase);
        }

        using var healthResponse = await client.GetAsync("/health");
        Assert.Equal(HttpStatusCode.OK, healthResponse.StatusCode);
    }

    // ID とパスワードを平文で送らせないため、HTTP では認証を求めずに HTTPS へ転送する
    [Fact]
    public async Task HttpRequest_IsRedirectedToHttpsBeforeChallenge()
    {
        await using var factory = CreateFactory(Username, Password, ("https_port", "443"));
        using var client = factory.CreateClient(new WebApplicationFactoryClientOptions
        {
            AllowAutoRedirect = false,
            BaseAddress = new Uri("http://localhost")
        });

        using var response = await client.GetAsync("/");

        Assert.Equal(HttpStatusCode.TemporaryRedirect, response.StatusCode);
        Assert.Equal("https://localhost/", response.Headers.Location?.OriginalString);
        Assert.Empty(response.Headers.WwwAuthenticate);
    }

    // HTTPS のポートが分からないと UseHttpsRedirection は転送せずに素通しする。その場合も HTTP では認証を求めず、
    // 正しい ID とパスワードを送られても受け付けない
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task HttpRequestThatCannotBeRedirected_IsRefusedWithoutChallenge(bool sendsCredentials)
    {
        // ASPNETCORE_HTTPS_PORT などの環境変数があっても、転送先のポートが分からない条件に固定する
        await using var factory = CreateFactory(
            Username,
            Password,
            ("https_port", null),
            ("ANCM_HTTPS_PORT", null));
        using var client = factory.CreateClient(new WebApplicationFactoryClientOptions
        {
            AllowAutoRedirect = false,
            BaseAddress = new Uri("http://localhost")
        });
        if (sendsCredentials)
        {
            client.DefaultRequestHeaders.Authorization = CreateBasicHeader(Username, Password);
        }

        using var pageResponse = await client.GetAsync("/");
        using var healthResponse = await client.GetAsync("/health");

        Assert.Equal(HttpStatusCode.Forbidden, pageResponse.StatusCode);
        Assert.Empty(pageResponse.Headers.WwwAuthenticate);
        Assert.Equal("このサイトは HTTPS で開いてください。", await pageResponse.Content.ReadAsStringAsync());
        AssertSecurityHeaders(pageResponse);
        Assert.Equal(HttpStatusCode.OK, healthResponse.StatusCode);
    }

    // Development だけの Migration 適用用エンドポイントも、有効にしたときは対象になる
    [Fact]
    public async Task DevelopmentMigrationsEndpoint_IsChallenged_AndStaysAvailableWithCredentials()
    {
        const string migrationsPath = "/ApplyDatabaseMigrations";
        await using var factory = CreateGatedFactory();
        using var anonymousClient = factory.CreateAnonymousClient();
        using var authorizedClient = CreateAuthorizedClient(factory);
        using var anonymousForm = new FormUrlEncodedContent([]);
        using var authorizedForm = new FormUrlEncodedContent([]);

        using var anonymousResponse = await anonymousClient.PostAsync(migrationsPath, anonymousForm);
        using var authorizedResponse = await authorizedClient.PostAsync(migrationsPath, authorizedForm);

        await AssertChallengedAsync(anonymousResponse);
        // DbContext を指定していないため、エンドポイント自身が 400 を返す（存在しない URL の 404 とは区別できる）
        Assert.Equal(HttpStatusCode.BadRequest, authorizedResponse.StatusCode);
    }

    [Fact]
    public async Task Credentials_AreNeverLogged()
    {
        const string wrongPassword = "mistyped-secret";
        using var loggerProvider = new CapturingLoggerProvider();
        await using var gatedFactory = CreateFactory(
            Username,
            Password,
            ("Logging:LogLevel:Default", "Trace"),
            ("Logging:LogLevel:Microsoft.AspNetCore", "Trace"));
        await using var factory = gatedFactory.WithWebHostBuilder(builder =>
            builder.ConfigureTestServices(services => services.AddSingleton<ILoggerProvider>(loggerProvider)));
        using var client = factory.CreateClient(new WebApplicationFactoryClientOptions
        {
            BaseAddress = new Uri("https://localhost")
        });
        var correctHeader = CreateBasicHeader(Username, Password);
        var wrongHeader = CreateBasicHeader(Username, wrongPassword);

        foreach (var header in new[] { correctHeader, wrongHeader })
        {
            client.DefaultRequestHeaders.Authorization = header;
            using var response = await client.GetAsync("/no-such-path");
        }

        var logs = string.Join('\n', loggerProvider.Messages);
        Assert.Contains("/no-such-path", logs, StringComparison.Ordinal);
        foreach (var secret in new[] { Username, Password, wrongPassword, correctHeader.Parameter!, wrongHeader.Parameter! })
        {
            Assert.DoesNotContain(secret, logs, StringComparison.Ordinal);
        }
    }

    [Fact]
    public async Task UnusableSettings_AreLoggedByNameOnly()
    {
        using var loggerProvider = new CapturingLoggerProvider();
        await using var gatedFactory = CreateFactory("name:with-colon", Password);
        await using var factory = gatedFactory.WithWebHostBuilder(builder =>
            builder.ConfigureTestServices(services => services.AddSingleton<ILoggerProvider>(loggerProvider)));
        using var client = factory.CreateClient();

        var message = Assert.Single(
            loggerProvider.Messages,
            x => x.Contains("Site Basic auth is enabled but not usable", StringComparison.Ordinal));
        Assert.Contains("SiteBasicAuth:Username", message, StringComparison.Ordinal);
        Assert.DoesNotContain("SiteBasicAuth:Password", message, StringComparison.Ordinal);
        Assert.DoesNotContain("name:with-colon", message, StringComparison.Ordinal);
        Assert.DoesNotContain(Password, message, StringComparison.Ordinal);
    }

    private static IntegrationTestWebApplicationFactory CreateGatedFactory() => CreateFactory(Username, Password);

    private static IntegrationTestWebApplicationFactory CreateFactory(
        string? username,
        string? password,
        params (string Key, string? Value)[] additionalSettings)
    {
        var settings = new Dictionary<string, string?>
        {
            ["SiteBasicAuth:Enabled"] = "true",
            ["SiteBasicAuth:Username"] = username,
            ["SiteBasicAuth:Password"] = password
        };
        foreach (var (key, value) in additionalSettings)
        {
            settings[key] = value;
        }

        return new IntegrationTestWebApplicationFactory { Settings = settings };
    }

    private static HttpClient CreateAuthorizedClient(IntegrationTestWebApplicationFactory factory)
    {
        var client = factory.CreateAnonymousClient();
        client.DefaultRequestHeaders.Authorization = CreateBasicHeader(Username, Password);
        return client;
    }

    private static AuthenticationHeaderValue CreateBasicHeader(string username, string password)
    {
        return new AuthenticationHeaderValue(
            "Basic",
            Convert.ToBase64String(Encoding.UTF8.GetBytes($"{username}:{password}")));
    }

    private static async Task AssertChallengedAsync(HttpResponseMessage response)
    {
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
        Assert.Equal(SiteBasicAuthMiddleware.Challenge, Assert.Single(response.Headers.WwwAuthenticate).ToString());
        Assert.True(response.Headers.CacheControl?.NoStore);
        Assert.False(response.Headers.Contains("Set-Cookie"));
        AssertSecurityHeaders(response);

        // エラーページ（HTML）に置き換わっていないこと
        Assert.Equal("text/plain", response.Content.Headers.ContentType?.MediaType);
        Assert.Equal(
            "このサイトを開くには、ID とパスワードが必要です。",
            await response.Content.ReadAsStringAsync());
    }

    private static void AssertSecurityHeaders(HttpResponseMessage response)
    {
        Assert.Equal(SecurityHeaders.ContentSecurityPolicy, response.Headers.GetValues("Content-Security-Policy").Single());
        Assert.Equal("nosniff", response.Headers.GetValues("X-Content-Type-Options").Single());
        Assert.Equal("DENY", response.Headers.GetValues("X-Frame-Options").Single());
    }

    [GeneratedRegex("name=\"__RequestVerificationToken\" type=\"hidden\" value=\"([^\"]+)\"")]
    private static partial Regex AntiforgeryTokenRegex();

    private sealed class CapturingLoggerProvider : ILoggerProvider
    {
        private readonly ConcurrentQueue<string> _messages = new();

        public IReadOnlyCollection<string> Messages => _messages;

        public ILogger CreateLogger(string categoryName) => new CapturingLogger(_messages);

        public void Dispose()
        {
        }

        private sealed class CapturingLogger(ConcurrentQueue<string> messages) : ILogger
        {
            public IDisposable? BeginScope<TState>(TState state)
                where TState : notnull => null;

            public bool IsEnabled(LogLevel logLevel) => true;

            public void Log<TState>(
                LogLevel logLevel,
                EventId eventId,
                TState state,
                Exception? exception,
                Func<TState, Exception?, string> formatter)
            {
                messages.Enqueue($"{formatter(state, exception)} {exception}");
            }
        }
    }
}
