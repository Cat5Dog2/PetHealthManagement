using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Hosting;
using PetHealthManagement.Web.Infrastructure;

namespace PetHealthManagement.Web.Tests.Infrastructure;

public class EnvironmentConfigurationGuardTests
{
    [Theory]
    [InlineData("Development", "StorageRoot/Development", "Server=(localdb)\\mssqllocaldb;Database=PetHealthManagement;Trusted_Connection=True;MultipleActiveResultSets=true")]
    [InlineData("Staging", "StorageRoot/Staging", null)]
    [InlineData("Production", "/home/pethealth-storage", null)]
    public void EnvironmentSpecificAppSettings_AreLoaded(string environmentName, string expectedStorageRoot, string? expectedConnectionString)
    {
        var configuration = BuildConfiguration(environmentName);

        Assert.Equal(expectedStorageRoot, configuration["Storage:RootPath"]);
        Assert.Equal(expectedConnectionString, configuration.GetConnectionString("DefaultConnection"));
    }

    [Theory]
    [InlineData("Development", false)]
    [InlineData("Staging", true)]
    [InlineData("Production", true)]
    public void EnvironmentSpecificAppSettings_EnableSiteBasicAuthOutsideDevelopment_WithoutCredentials(string environmentName, bool expectedEnabled)
    {
        var options = BuildConfiguration(environmentName)
            .GetSection(SiteBasicAuthOptions.SectionName)
            .Get<SiteBasicAuthOptions>();

        Assert.NotNull(options);
        Assert.Equal(expectedEnabled, options.Enabled);
        Assert.Null(options.Username);
        Assert.Null(options.Password);
    }

    [Fact]
    public void SiteBasicAuth_IsEnabled_WhenConfigurationIsMissing()
    {
        Assert.True(new SiteBasicAuthOptions().Enabled);
    }

    [Fact]
    public void Validate_AllowsDevelopmentConfiguration()
    {
        var configuration = BuildConfiguration(Environments.Development);

        var exception = Record.Exception(() => EnvironmentConfigurationGuard.Validate(configuration, Environments.Development));

        Assert.Null(exception);
    }

    [Fact]
    public void Validate_RejectsMissingConnectionStringOutsideDevelopment()
    {
        var configuration = BuildConfiguration("Staging");

        var exception = Assert.Throws<InvalidOperationException>(() => EnvironmentConfigurationGuard.Validate(configuration, "Staging"));

        Assert.Contains("ConnectionStrings__DefaultConnection", exception.Message, StringComparison.Ordinal);
    }

    [Fact]
    public void Validate_RejectsLocalDbOutsideDevelopment()
    {
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:DefaultConnection"] = "Server=(localdb)\\mssqllocaldb;Database=PetHealthManagement;Trusted_Connection=True;MultipleActiveResultSets=true",
                ["Storage:RootPath"] = "/home/pethealth-storage"
            })
            .Build();

        var exception = Assert.Throws<InvalidOperationException>(() => EnvironmentConfigurationGuard.Validate(configuration, "Production"));

        Assert.Contains("cannot use the Development LocalDB connection string", exception.Message, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData("StorageRoot/Production")]
    [InlineData("/home/../tmp")]
    [InlineData("\\home\\pethealth-storage")]
    public void Validate_RejectsProductionStorageOutsideHome(string storageRoot)
    {
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:DefaultConnection"] = "Server=tcp:pethealth.database.windows.net,1433;Initial Catalog=PetHealthManagement;Encrypt=True;",
                ["Storage:RootPath"] = storageRoot,
                ["DataProtection:BlobUri"] = "https://pethealthstorage.blob.core.windows.net/dataprotection/keys.xml",
                ["DataProtection:KeyVaultKeyIdentifier"] = "https://pethealth-kv.vault.azure.net/keys/data-protection"
            })
            .Build();

        var exception = Assert.Throws<InvalidOperationException>(() => EnvironmentConfigurationGuard.Validate(configuration, "Production"));

        Assert.Contains("/home", exception.Message, StringComparison.Ordinal);
    }

    [Fact]
    public void Validate_RejectsMissingDataProtectionConfigurationOutsideDevelopment()
    {
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:DefaultConnection"] = "Server=tcp:pethealth.database.windows.net,1433;Initial Catalog=PetHealthManagement;Encrypt=True;",
                ["Storage:RootPath"] = "/home/pethealth-storage"
            })
            .Build();

        var exception = Assert.Throws<InvalidOperationException>(() => EnvironmentConfigurationGuard.Validate(configuration, "Production"));

        Assert.Contains("DataProtection__BlobUri", exception.Message, StringComparison.Ordinal);
        Assert.Contains("DataProtection__KeyVaultKeyIdentifier", exception.Message, StringComparison.Ordinal);
    }

    [Fact]
    public void Validate_RejectsPartialDataProtectionConfiguration()
    {
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:DefaultConnection"] = "Server=(localdb)\\mssqllocaldb;Database=PetHealthManagement;Trusted_Connection=True;MultipleActiveResultSets=true",
                ["Storage:RootPath"] = "StorageRoot/Development",
                ["DataProtection:BlobUri"] = "https://pethealthstorage.blob.core.windows.net/dataprotection/keys.xml"
            })
            .Build();

        var exception = Assert.Throws<InvalidOperationException>(() => EnvironmentConfigurationGuard.Validate(configuration, Environments.Development));

        Assert.Contains("configured together", exception.Message, StringComparison.Ordinal);
    }

    [Fact]
    public void Validate_AllowsProductionConfigurationWithDataProtection()
    {
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:DefaultConnection"] = "Server=tcp:pethealth.database.windows.net,1433;Initial Catalog=PetHealthManagement;Encrypt=True;",
                ["Storage:RootPath"] = "/home/pethealth-storage",
                ["DataProtection:BlobUri"] = "https://pethealthstorage.blob.core.windows.net/dataprotection/keys.xml",
                ["DataProtection:KeyVaultKeyIdentifier"] = "https://pethealth-kv.vault.azure.net/keys/data-protection"
            })
            .Build();

        var exception = Record.Exception(() => EnvironmentConfigurationGuard.Validate(configuration, "Production"));

        Assert.Null(exception);
    }

    private static IConfigurationRoot BuildConfiguration(string environmentName)
    {
        return new ConfigurationBuilder()
            .SetBasePath(GetWebProjectPath())
            .AddJsonFile("appsettings.json", optional: false)
            .AddJsonFile($"appsettings.{environmentName}.json", optional: true)
            .Build();
    }

    private static string GetWebProjectPath()
    {
        return Path.GetFullPath(
            Path.Combine(
                AppContext.BaseDirectory,
                "..",
                "..",
                "..",
                "..",
                "..",
                "src",
                "PetHealthManagement.Web"));
    }
}
