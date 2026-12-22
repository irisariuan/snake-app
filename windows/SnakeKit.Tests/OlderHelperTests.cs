using System.IO.Pipes;
using System.Text;
using Xunit;

namespace SnakeKit.Tests;

/// How a helper that does not know a call yet is told from a refusal.
public class OlderHelperTests
{
    /// Asks a helper that gives one answer to check a tunnel.
    private static async Task<HelperException> Refused(string status, string body)
    {
        var name = "snake-test-" + Guid.NewGuid().ToString("N");
        await using var pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
        var serve = Task.Run(async () =>
        {
            await pipe.WaitForConnectionAsync();
            var got = new StringBuilder();
            var part = new byte[4096];
            while (!got.ToString().Contains("\r\n\r\n")) got.Append(Encoding.UTF8.GetString(part, 0, await pipe.ReadAsync(part)));
            await pipe.WriteAsync(Encoding.UTF8.GetBytes($"HTTP/1.1 {status}\r\nContent-Length: {Encoding.UTF8.GetByteCount(body)}\r\nConnection: close\r\n\r\n{body}"));
        });
        using var helper = new HelperClient(name);
        var said = await Assert.ThrowsAsync<HelperException>(() => helper.CheckTunnelAsync("nl"));
        await serve;
        return said;
    }

    [Fact]
    public async Task ACallItDoesNotKnow() =>
        Assert.Contains("is older and cannot check a tunnel", (await Refused("404 Not Found", "404 page not found\n")).Message);

    [Theory]
    [InlineData("404 Not Found", """{"error":"there is no tunnel nl"}""", "there is no tunnel nl")]
    [InlineData("400 Bad Request", """{"error":"192.0.2.1:4040 did not answer"}""", "192.0.2.1:4040 did not answer")]
    public async Task ARefusalKeepsItsWords(string status, string body, string words) =>
        Assert.Equal(words, (await Refused(status, body)).Message);
}
