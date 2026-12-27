namespace PetHealthManagement.Web.Infrastructure;

public sealed class SiteBasicAuthOptions
{
    public const string SectionName = "SiteBasicAuth";

    // 設定の読み込み漏れや環境名の誤りで公開しないよう、既定は有効にする。無効にするのは appsettings.Development.json だけ
    public bool Enabled { get; set; } = true;

    public string? Username { get; set; }

    public string? Password { get; set; }
}
