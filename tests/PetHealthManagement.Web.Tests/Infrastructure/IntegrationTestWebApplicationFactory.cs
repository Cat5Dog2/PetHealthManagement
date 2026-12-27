using System.Security.Claims;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using PetHealthManagement.Web.Data;
using PetHealthManagement.Web.Services;

namespace PetHealthManagement.Web.Tests.Infrastructure;

internal sealed class IntegrationTestWebApplicationFactory : WebApplicationFactory<Program>
{
    private readonly string _databaseName = $"integration-tests-{Guid.NewGuid():N}";
    private readonly TemporaryStorageRoot _storageRoot = new("PetHealthManagement.IntegrationTests");

    public bool GuestLoginEnabled { get; init; } = true;

    // appsettings や環境変数と同じキーで上書きする設定（例：SiteBasicAuth:Enabled）。null は未設定として上書きする
    public IReadOnlyDictionary<string, string?> Settings { get; init; } = new Dictionary<string, string?>();

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Development");
        builder.ConfigureAppConfiguration((_, configuration) =>
        {
            // 開発者の環境変数・user-secrets・.env にある値でテストの結果が変わらないよう、最後に上書きする
            configuration.AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["SiteBasicAuth:Enabled"] = "false",
                ["SiteBasicAuth:Username"] = null,
                ["SiteBasicAuth:Password"] = null
            });
            configuration.AddInMemoryCollection(Settings);
        });

        builder.ConfigureServices(services =>
        {
            services.RemoveAll<ApplicationDbContext>();
            services.RemoveAll<DbContextOptions<ApplicationDbContext>>();
            services.RemoveAll<IDbContextOptionsConfiguration<ApplicationDbContext>>();

            services.AddDbContext<ApplicationDbContext>(options =>
            {
                options.UseInMemoryDatabase(_databaseName);
            });

            services.PostConfigure<StorageOptions>(options =>
            {
                options.RootPath = _storageRoot.RootPath;
            });

            // DB 利用後の自動削除がテストデータを消さないよう止める（削除処理は個別に検証する）
            services.PostConfigure<GuestLoginOptions>(options =>
            {
                options.Enabled = GuestLoginEnabled;
                options.CleanupEnabled = false;
            });

            services.AddAuthentication(options =>
                {
                    options.DefaultScheme = TestAuthenticationDefaults.CompositeScheme;
                    options.DefaultAuthenticateScheme = TestAuthenticationDefaults.CompositeScheme;
                    options.DefaultForbidScheme = TestAuthenticationDefaults.CompositeScheme;
                    options.DefaultChallengeScheme = IdentityConstants.ApplicationScheme;
                })
                .AddPolicyScheme(TestAuthenticationDefaults.CompositeScheme, displayName: null, options =>
                {
                    options.ForwardDefaultSelector = context =>
                        context.Request.Headers.ContainsKey(TestAuthenticationDefaults.UserIdHeaderName)
                            ? TestAuthenticationDefaults.HeaderScheme
                            : IdentityConstants.ApplicationScheme;
                })
                .AddScheme<AuthenticationSchemeOptions, HeaderTestAuthenticationHandler>(
                    TestAuthenticationDefaults.HeaderScheme,
                    _ => { });
        });
    }

    public HttpClient CreateAnonymousClient(bool allowAutoRedirect = false)
    {
        return CreateClient(new WebApplicationFactoryClientOptions
        {
            AllowAutoRedirect = allowAutoRedirect,
            HandleCookies = true,
            BaseAddress = new Uri("https://localhost")
        });
    }

    public HttpClient CreateAuthenticatedClient(
        string userId,
        string? userName = null,
        IEnumerable<string>? roles = null,
        bool allowAutoRedirect = false)
    {
        var client = CreateAnonymousClient(allowAutoRedirect);
        client.DefaultRequestHeaders.Add(TestAuthenticationDefaults.UserIdHeaderName, userId);

        if (!string.IsNullOrWhiteSpace(userName))
        {
            client.DefaultRequestHeaders.Add(TestAuthenticationDefaults.UserNameHeaderName, userName);
        }

        var normalizedRoles = roles?
            .Where(role => !string.IsNullOrWhiteSpace(role))
            .Select(role => role.Trim())
            .ToArray();

        if (normalizedRoles is { Length: > 0 })
        {
            client.DefaultRequestHeaders.Add(
                TestAuthenticationDefaults.RolesHeaderName,
                string.Join(',', normalizedRoles));
        }

        return client;
    }

    public async Task ResetDatabaseAsync(Func<ApplicationDbContext, Task> seedAsync)
    {
        ArgumentNullException.ThrowIfNull(seedAsync);

        await using var scope = Services.CreateAsyncScope();
        var dbContext = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();

        await dbContext.Database.EnsureDeletedAsync();
        await dbContext.Database.EnsureCreatedAsync();

        await seedAsync(dbContext);
        await dbContext.SaveChangesAsync();
    }

    public async Task<TResult> ExecuteDbContextAsync<TResult>(Func<ApplicationDbContext, Task<TResult>> action)
    {
        ArgumentNullException.ThrowIfNull(action);

        await using var scope = Services.CreateAsyncScope();
        var dbContext = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();
        return await action(dbContext);
    }

    public Task<AntiforgeryRequestData> CreateAntiforgeryRequestDataAsync(
        string userId,
        string? userName = null,
        IEnumerable<string>? roles = null)
    {
        return CreateAntiforgeryRequestDataAsync(CreatePrincipal(userId, userName, roles));
    }

    public Task<AntiforgeryRequestData> CreateAnonymousAntiforgeryRequestDataAsync()
    {
        return CreateAntiforgeryRequestDataAsync(new ClaimsPrincipal(new ClaimsIdentity()));
    }

    private async Task<AntiforgeryRequestData> CreateAntiforgeryRequestDataAsync(ClaimsPrincipal principal)
    {
        await using var scope = Services.CreateAsyncScope();
        var antiforgery = scope.ServiceProvider.GetRequiredService<IAntiforgery>();

        var httpContext = new DefaultHttpContext
        {
            RequestServices = scope.ServiceProvider,
            User = principal
        };
        httpContext.Request.Scheme = Uri.UriSchemeHttps;

        var tokenSet = antiforgery.GetAndStoreTokens(httpContext);
        var cookieHeaderValue = httpContext.Response.Headers.SetCookie.ToString().Split(';', 2)[0];

        return new AntiforgeryRequestData(
            cookieHeaderValue,
            tokenSet.FormFieldName!,
            tokenSet.RequestToken!);
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);

        if (!disposing)
        {
            return;
        }

        try
        {
            _storageRoot.Dispose();
        }
        catch
        {
            // Best effort cleanup for test storage.
        }
    }

    private static ClaimsPrincipal CreatePrincipal(string userId, string? userName, IEnumerable<string>? roles)
    {
        var claims = new List<Claim>
        {
            new(ClaimTypes.NameIdentifier, userId),
            new(ClaimTypes.Name, string.IsNullOrWhiteSpace(userName) ? userId : userName)
        };

        if (roles is not null)
        {
            foreach (var role in roles.Where(role => !string.IsNullOrWhiteSpace(role)))
            {
                claims.Add(new Claim(ClaimTypes.Role, role.Trim()));
            }
        }

        return new ClaimsPrincipal(new ClaimsIdentity(claims, IdentityConstants.ApplicationScheme));
    }
}

internal sealed record AntiforgeryRequestData(
    string CookieHeaderValue,
    string FormFieldName,
    string RequestToken);
