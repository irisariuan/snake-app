using System.Text.Json;
using SnakeKit;
using Xunit;

namespace SnakeKit.Tests;

public class BrowserHostsTests
{
    [Fact]
    public void AllowingAndForbidding()
    {
        var folder = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        var keys = new Dictionary<string, string>();
        var hosts = new BrowserHosts(folder, k => keys.GetValueOrDefault(k), (k, v) => keys[k] = v, k => keys.Remove(k));
        JsonElement Read(HostBrowser b) => JsonDocument.Parse(File.ReadAllText(keys[b.Key])).RootElement;
        try
        {
            var (chrome, firefox) = (HostBrowser.All[0], HostBrowser.All[1]);
            hosts.Renew(@"C:\old\snake.exe");
            Assert.Empty(keys);
            hosts.Allow(chrome, @"C:\old\snake.exe");
            hosts.Allow(firefox, @"C:\old\snake.exe");
            Assert.Equal(@"Software\Google\Chrome\NativeMessagingHosts\com.ariuan.snake", chrome.Key);
            Assert.Equal(@"C:\old\snake.exe", Read(chrome).GetProperty("path").GetString());
            Assert.Equal(["chrome-extension://bmhhbcfmckkhlgfnnobenpkljklacjec/", "chrome-extension://bkbgmdopoafplhgkdnkjbgpejbajccko/"],
                Read(chrome).GetProperty("allowed_origins").EnumerateArray().Select(e => e.GetString()));
            Assert.Equal("snake@ariuan.com", Read(firefox).GetProperty("allowed_extensions")[0].GetString());
            hosts.Forbid(firefox);
            hosts.Renew(@"C:\new\snake.exe");
            Assert.False(hosts.Allowed(firefox));
            Assert.Equal(@"C:\new\snake.exe", Read(chrome).GetProperty("path").GetString());
            Assert.Single(Directory.GetFiles(folder));
            hosts.Forbid(chrome);
            Assert.Empty(keys);
            Assert.Empty(Directory.GetFiles(folder));
        }
        finally { Directory.Delete(folder, true); }
    }
}
