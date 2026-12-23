using Xunit;

namespace SnakeKit.Tests;

public class DiagnosticsTests
{
    private static List<LogLine> Lines(params long[] seqs) => seqs.Select(s => new LogLine { Seq = s, Time = DateTimeOffset.UnixEpoch, Text = $"line {s}" }).ToList();

    [Fact]
    public void LogKeepsTheNewest()
    {
        var log = new HelperLog();
        Assert.Equal(0, log.Last);
        Assert.True(log.Add(Lines(1, 2), 0));
        Assert.Null(log.Add([], 2));
        Assert.True(log.Add(Lines([.. Enumerable.Range(3, 598).Select(n => (long)n)]), 2));
        // A slower reading of the same lines.
        Assert.Null(log.Add(Lines(3), 2));
        Assert.Equal((500, 101, 600), (log.Lines.Count, log.Lines[0].Seq, log.Last));
        // The helper started again with an earlier clock.
        Assert.False(log.Add(Lines(5, 6), 600));
        Assert.Equal("1970-01-01T00:00:00Z line 5\n1970-01-01T00:00:00Z line 6", log.Text);
    }

    [Fact]
    public void WhatDoesNotShowIsWrittenOut()
    {
        Assert.Equal("a\\u{a}b\\u{202e}c \u00e9\u65e5", "a\nb\u202ec \u00e9\u65e5".ControlsShown());
        const string joined = "\U0001F469\u200D\U0001F4BB \u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645";
        Assert.Equal(joined, joined.ControlsShown());
        Assert.Equal("TXT  x\\u{d}\\u{a}y", new LookupAnswer.Entry { Type = "TXT", Data = "x\r\ny" }.Title);
    }

    [Fact]
    public void QuestionIsTrimmed() =>
        Assert.Equal(new LookupQuestion { Name = "example.com", Server = "9.9.9.9" }, new LookupQuestion { Name = " example.com\n", Server = " 9.9.9.9 " }.Trimmed);

    [Theory]
    [InlineData("https://www.example.com/a?b", "www.example.com")]
    [InlineData("https://[2001:db8::1]/", "2001:db8::1")]
    [InlineData("example.com/path", "example.com")]
    [InlineData("example.com:8080", "example.com")]
    [InlineData("https://me@a.example:443/?q=1#x", "a.example")]
    [InlineData("2001:db8::1", "2001:db8::1")]
    [InlineData("[2001:db8::1]:53", "2001:db8::1")]
    [InlineData("\u65e5\u672c\u8a9e.jp", "xn--wgv71a119e.jp")]
    [InlineData("_dmarc.example.com", "_dmarc.example.com")]
    [InlineData("0/25.2.0.192.in-addr.arpa", "0/25.2.0.192.in-addr.arpa")]
    [InlineData("https://a.example/x.arpa", "a.example")]
    public void NameOfWhatWasTyped(string typed, string name) => Assert.Equal(name, new LookupQuestion { Name = typed }.Trimmed.Name);

    [Fact]
    public void Answer()
    {
        var a = Json.Read<LookupAnswer>("""{"name":"example.com","type":"A","server":"10.0.0.53:53","via":"nl","policy_name":"Work","rcode":"NOERROR","took_ms":12.6,"records":[{"section":"answer","name":"example.com","type":"A","ttl":60,"data":"192.0.2.7"},{"section":"authority","name":"example.com","type":"NS","ttl":60,"data":"ns.example.com"}]}""");
        Assert.Null(a.Problem);
        Assert.Equal("192.0.2.7", Assert.Single(a.Answers).Data);
        Assert.Equal("ns.example.com", Assert.Single(a.Others).Data);
        Assert.Equal("example.com \u00b7 keep 60 s", a.Answers[0].Detail);
        Assert.Equal("Sent through \u201cAmsterdam\u201d \u00b7 DNS server 10.0.0.53:53 \u00b7 policy \u201cWork\u201d \u00b7 13 ms", a.Way(id => id == "nl" ? "Amsterdam" : "?"));
    }

    [Fact]
    public void NoAnswer()
    {
        var a = Json.Read<LookupAnswer>("""{"name":"x.example","type":"A","via":"","took_ms":0,"records":null,"error":"no tunnel could ask"}""");
        Assert.Equal(("No tunnel could ask", "Not sent"), (a.Problem, a.Way(id => id)));
        Assert.Equal("The answer could not be read.", new LookupAnswer { Rcode = "NOERROR", Cut = true }.Problem);
        Assert.Equal("The name exists, but it has no record of this type.", new LookupAnswer { Rcode = "NOERROR" }.Problem);
        Assert.Equal("There is no such name.", new LookupAnswer { Rcode = "NXDOMAIN" }.Problem);
        var own = new LookupAnswer { Via = "block", Rcode = "NXDOMAIN" };
        Assert.Equal(("Snake itself answered that there is no such name.", "Answered by Snake itself"), (own.Problem, own.Way(id => id)));
    }
}
