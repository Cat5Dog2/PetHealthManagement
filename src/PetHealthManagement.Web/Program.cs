using System.Globalization;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection.Extensions;
using PetHealthManagement.Web.Data;
using PetHealthManagement.Web.Infrastructure;
using PetHealthManagement.Web.Models;
using PetHealthManagement.Web.Services;

var builder = WebApplication.CreateBuilder(args);
DotEnvConfiguration.Add(builder.Configuration, builder.Environment.ContentRootPath);
EnvironmentConfigurationGuard.Validate(builder.Configuration, builder.Environment.EnvironmentName);

// Add services to the container.
var connectionString = builder.Configuration.GetConnectionString("DefaultConnection") ?? throw new InvalidOperationException("Connection string 'DefaultConnection' not found.");
builder.WebHost.ConfigureKestrel(options =>
{
    options.Limits.MaxRequestBodySize = UploadRequestLimits.MaxMultipartRequestBodySizeBytes;
});
builder.Services.AddHttpContextAccessor();
builder.Services.AddSingleton<GuestAccountCleanupQueue>();
builder.Services.AddSingleton<GuestAccountCleanupConnectionInterceptor>();
builder.Services.AddDbContext<ApplicationDbContext>((services, options) =>
{
    options.UseSqlServer(connectionString, sqlOptions =>
    {
        sqlOptions.EnableRetryOnFailure(
            maxRetryCount: 5,
            maxRetryDelay: TimeSpan.FromSeconds(30),
            errorNumbersToAdd: null);
    });
    options.AddInterceptors(services.GetRequiredService<GuestAccountCleanupConnectionInterceptor>());
});
builder.Services.AddDatabaseDeveloperPageExceptionFilter();
builder.Services.AddHsts(options =>
{
    options.MaxAge = TimeSpan.FromDays(180);
    options.IncludeSubDomains = false;
    options.Preload = false;
});
builder.Services.Configure<FormOptions>(options =>
{
    options.MultipartBodyLengthLimit = UploadRequestLimits.MaxMultipartRequestBodySizeBytes;
});
builder.Services.AddConfiguredDataProtection(builder.Configuration);
builder.Services.AddConfiguredAzureMonitorTelemetry(builder.Configuration);
builder.Services.AddAntiforgery(options =>
{
    options.Cookie.Name = "__Host-PetHealthManagement.AntiForgery";
    options.Cookie.Path = "/";
    options.Cookie.HttpOnly = true;
    options.Cookie.SecurePolicy = CookieSecurePolicy.Always;
    options.Cookie.SameSite = SameSiteMode.Strict;
    options.Cookie.IsEssential = true;
});

builder.Services.AddDefaultIdentity<ApplicationUser>(options => options.SignIn.RequireConfirmedAccount = true)
    .AddRoles<IdentityRole>()
    .AddEntityFrameworkStores<ApplicationDbContext>();
builder.Services.Configure<StorageOptions>(builder.Configuration.GetSection("Storage"));
builder.Services.Configure<DevelopmentSetupOptions>(builder.Configuration.GetSection(DevelopmentSetupOptions.SectionName));
builder.Services.Configure<GuestLoginOptions>(builder.Configuration.GetSection(GuestLoginOptions.SectionName));
builder.Services.Configure<SiteBasicAuthOptions>(builder.Configuration.GetSection(SiteBasicAuthOptions.SectionName));
builder.Services.TryAddSingleton(TimeProvider.System);
builder.Services.AddScoped<IImageStorageService, FileSystemImageStorageService>();
builder.Services.AddScoped<IDevelopmentSetupService, DevelopmentSetupService>();
builder.Services.AddScoped<IOwnershipAuthorizer, OwnershipAuthorizer>();
builder.Services.AddScoped<IPetPhotoService, PetPhotoService>();
builder.Services.AddScoped<IPetDeletionService, PetDeletionService>();
builder.Services.AddScoped<IHealthLogImageService, HealthLogImageService>();
builder.Services.AddScoped<IVisitImageService, VisitImageService>();
builder.Services.AddScoped<IHealthLogDeletionService, HealthLogDeletionService>();
builder.Services.AddScoped<IVisitDeletionService, VisitDeletionService>();
builder.Services.AddScoped<IUserAvatarService, UserAvatarService>();
builder.Services.AddScoped<IUserDataDeletionService, UserDataDeletionService>();
builder.Services.AddScoped<IGuestAccountService, GuestAccountService>();
builder.Services.AddSingleton<GuestAccountCleanupService>();
builder.Services.AddHostedService<GuestAccountCleanupWorker>();
builder.Services.AddAuthorizationBuilder()
    .AddPolicy(GuestIdentity.NonGuestPolicyName, policy => policy
        .RequireAuthenticatedUser()
        .RequireAssertion(context => !GuestIdentity.IsGuest(context.User)));
builder.Services.ConfigureApplicationCookie(options =>
{
    options.Cookie.Name = "__Host-PetHealthManagement.Auth";
    options.Cookie.Path = "/";
    options.Cookie.HttpOnly = true;
    options.Cookie.SecurePolicy = CookieSecurePolicy.Always;
    options.Cookie.SameSite = SameSiteMode.Lax;
    options.Cookie.IsEssential = true;

    options.Events.OnRedirectToAccessDenied = context =>
    {
        context.Response.StatusCode = StatusCodes.Status403Forbidden;
        return Task.CompletedTask;
    };
});
builder.Services.AddControllersWithViews(options =>
{
    options.Filters.Add(new AutoValidateAntiforgeryTokenAttribute());
});
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    options.OnRejected = (context, cancellationToken) =>
    {
        var logger = context.HttpContext.RequestServices
            .GetRequiredService<ILoggerFactory>()
            .CreateLogger("UploadRateLimiting");

        if (context.Lease.TryGetMetadata(MetadataName.RetryAfter, out var retryAfter))
        {
            context.HttpContext.Response.Headers.RetryAfter =
                Math.Ceiling(retryAfter.TotalSeconds).ToString(CultureInfo.InvariantCulture);
        }

        logger.LogWarning(
            "Rejected upload request due to rate limiting. path={Path}, partitionKey={PartitionKey}",
            context.HttpContext.Request.Path,
            UploadRateLimiting.ResolvePartitionKey(context.HttpContext));

        return ValueTask.CompletedTask;
    };
    options.AddPolicy(UploadRateLimiting.ImageUploadPolicyName, UploadRateLimiting.BuildImageUploadPolicy());
    options.AddPolicy(GuestLoginRateLimiting.PolicyName, GuestLoginRateLimiting.BuildPolicy());
});

var app = builder.Build();

if (await DevelopmentSetupCommand.TryExecuteAsync(app, args))
{
    return;
}

var uploadRequestLimitLogger = app.Services.GetRequiredService<ILoggerFactory>().CreateLogger("UploadRequestLimits");
var unhandledExceptionLogger = app.Services.GetRequiredService<ILoggerFactory>().CreateLogger("UnhandledRequestExceptions");

// Configure the HTTP request pipeline.
if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Error/500");
    // The default HSTS value is 30 days. You may want to change this for production scenarios, see https://aka.ms/aspnetcore-hsts.
    app.UseHsts();
}

app.UseStatusCodePagesWithReExecute("/Error/{0}");
app.Use(async (context, next) =>
{
    context.Response.OnStarting(() =>
    {
        SecurityHeaders.Apply(context.Response.Headers);
        return Task.CompletedTask;
    });

    await next();
});
app.Use(async (context, next) =>
{
    try
    {
        await next();
    }
    catch (InvalidDataException ex) when (IsMultipartRequestParsingFailure(context, ex))
    {
        if (context.Response.HasStarted)
        {
            throw;
        }

        uploadRequestLimitLogger.LogWarning(
            ex,
            "Rejected multipart request that exceeded the configured upload limit. path={Path}",
            context.Request.Path);

        WriteBadRequestResponse(context);
    }
    catch (BadHttpRequestException ex) when (ex.StatusCode == StatusCodes.Status413PayloadTooLarge)
    {
        if (context.Response.HasStarted)
        {
            throw;
        }

        uploadRequestLimitLogger.LogWarning(
            ex,
            "Rejected request that exceeded the configured upload limit. path={Path}",
            context.Request.Path);

        WriteBadRequestResponse(context);
    }
    catch (AntiforgeryValidationException ex)
    {
        if (context.Response.HasStarted)
        {
            throw;
        }

        uploadRequestLimitLogger.LogWarning(
            ex,
            "Rejected request due to antiforgery validation failure. path={Path}",
            context.Request.Path);

        WriteBadRequestResponse(context);
    }
});
app.Use(async (context, next) =>
{
    try
    {
        await next();
    }
    catch (Exception ex)
    {
        ApplicationOperationLogging.LogUnhandledRequestException(unhandledExceptionLogger, ex, context);
        throw;
    }
});
app.UseHttpsRedirection();
// サイト全体の Basic 認証。ID とパスワードを平文で送らせないよう HTTPS への転送の後、
// 静的ファイルを含む全エンドポイントを閉じられるようルーティングと認証の前に置く。
app.UseMiddleware<SiteBasicAuthMiddleware>();
if (app.Environment.IsDevelopment())
{
    app.UseMigrationsEndPoint();
}

app.UseRouting();

app.UseAuthentication();
app.UseRateLimiter();
app.UseAuthorization();

app.MapStaticAssets();

// 監視リクエストは認証や DB を実行せず、SQL の休止状態を維持する。
app.MapGet("/health", (HttpContext context) =>
    {
        context.Response.Headers.CacheControl = "no-store";
        return Results.Text("Healthy");
    })
    .ShortCircuit();

app.MapControllerRoute(
    name: "identity_manage",
    pattern: "Identity/Account/Manage/{action=Index}",
    defaults: new { area = "Identity", controller = "Manage" });

app.MapControllerRoute(
    name: "areas",
    pattern: "{area:exists}/{controller=Home}/{action=Index}/{id?}");

app.MapControllerRoute(
    name: "default",
    pattern: "{controller=Home}/{action=Index}/{id?}")
    .WithStaticAssets();

app.MapControllers();

// Razor Pages はマップしない。AddDefaultIdentity が登録する Identity UI の既定ページ（英語）を公開しないため。
// ログイン・登録・ログアウト・アカウント管理は Areas/Identity のコントローラーで提供する。
app.Run();

static bool IsMultipartRequestParsingFailure(HttpContext context, InvalidDataException exception)
{
    return context.Request.HasFormContentType
           && exception.Message.Contains("multipart", StringComparison.OrdinalIgnoreCase);
}

static void WriteBadRequestResponse(HttpContext context)
{
    context.Response.Clear();
    context.Response.StatusCode = StatusCodes.Status400BadRequest;
}

public partial class Program;
