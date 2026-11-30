using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using CinegyBridge.Web.Accounts;
using CinegyBridge.Web.Endpoints;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Xunit;

namespace CinegyBridge.Web.Tests;

public sealed class NewsroomIntegrationApiTests
{
    private const string Root = "/api/integrations/newsroom/v1";
    private const long Actor = AccountsDocument.WebOnlyIdBase + 1;
    private static readonly string Token = new('A', 64);

    [Fact]
    public async Task IntegrationCredentialIsRequiredAndCannotAccessBrowserRoutes()
    {
        using var app = new WebApp();
        using var configured = Configure(app);
        using var client = CreateClient(configured);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync(Root + "/urgent")).StatusCode);
        client.DefaultRequestHeaders.Authorization = new("Bearer", new string('B', 64));
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync(Root + "/urgent")).StatusCode);
        client.DefaultRequestHeaders.Authorization = new("Bearer", Token);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync("http://localhost" + Root + "/urgent")).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync("/api/content/urgent")).StatusCode);
        Assert.DoesNotContain(app.Bridge.Calls, call => call.Op == "content.list");
    }

    [Fact]
    public async Task ReadsEditorialCollectionsAndSavesUrgentAsConfiguredActor()
    {
        using var app = new WebApp();
        using var configured = Configure(app);
        using var client = CreateClient(configured);
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);
        foreach (var path in new[] { "/urgent", "/bulletins", "/ticker/published" })
            Assert.Equal(HttpStatusCode.OK, (await client.GetAsync(Root + path)).StatusCode);

        var response = await client.PostAsJsonAsync(Root + "/urgent",
            new { action = "add", revision = 3, actor = WebApp.Owner, row = new { enabled = true, values = new { headline = "خبر" } } });
        response.EnsureSuccessStatusCode();
        Assert.Equal(new UrgentWriteResult("urgent-one", 4), await response.Content.ReadFromJsonAsync<UrgentWriteResult>());
        var command = Assert.Single(app.Bridge.Calls, call => call.Op == "urgent.write");
        using var args = JsonDocument.Parse(command.Args);
        Assert.Equal(Actor, args.RootElement.GetProperty("actor").GetInt64());
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task AirRequiresOptInAndADeadlineAndPassesDeadlineToBridge(bool allowAir)
    {
        using var app = new WebApp();
        using var configured = Configure(app, allowAir);
        using var client = CreateClient(configured);
        client.DefaultRequestHeaders.Authorization = new("Bearer", Token);
        var url = Root + "/bulletins/playback";
        var body = new BulletinPlaybackRequest("start", "bulletin-one", Review: "review");
        Assert.Equal(allowAir ? HttpStatusCode.BadRequest : HttpStatusCode.Forbidden,
            (await client.PostAsJsonAsync(url, body)).StatusCode);
        Assert.DoesNotContain(app.Bridge.Calls, call => call.Op == "bulletin.playback");

        if (!allowAir) return;
        var deadline = DateTimeOffset.UtcNow.AddSeconds(10).ToUnixTimeMilliseconds();
        client.DefaultRequestHeaders.Add("X-Command-Expires-At", deadline.ToString(CultureInfo.InvariantCulture));
        var response = await client.PostAsJsonAsync(url, body);
        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
        var command = Assert.Single(app.Bridge.Calls, call => call.Op == "bulletin.playback");
        using var args = JsonDocument.Parse(command.Args);
        Assert.Equal(deadline, args.RootElement.GetProperty("integrationExpiresAt").GetInt64());
    }

    [Fact]
    public async Task ExpandedWorkflowsGateBroadcastChangesAndDoNotExposeGeneralTimers()
    {
        using var app = new WebApp();
        using var configured = Configure(app);
        using var client = CreateClient(configured);
        client.DefaultRequestHeaders.Authorization = new("Bearer", Token);

        Assert.Equal(HttpStatusCode.Forbidden, (await client.PostAsJsonAsync(Root + "/bulletins/schedule",
            new BulletinScheduleRequest("add", "bulletin-one", 3))).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.PostAsJsonAsync(Root + "/ticker/backups",
            new TickerBackupRequest("restore", "backup-one"))).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync(Root + "/urgent/layers/5/exit-timer",
            new AirTimerCommand("apply", 10))).StatusCode);
        Assert.DoesNotContain(app.Bridge.Calls, call =>
            call.Op is "bulletin.schedule" or "ticker.backups" or "air.timer");
    }

    private static WebApplicationFactory<Program> Configure(WebApp app, bool allowAir = false) =>
        app.WithWebHostBuilder(builder => builder
            .UseSetting("NewsroomIntegration:ActorId", Actor.ToString(CultureInfo.InvariantCulture))
            .UseSetting("NewsroomIntegration:TokenSha256", Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Token))))
            .UseSetting("NewsroomIntegration:AllowAir", allowAir.ToString()));

    private static HttpClient CreateClient(WebApplicationFactory<Program> app) =>
        app.CreateClient(new WebApplicationFactoryClientOptions
        {
            BaseAddress = new Uri("https://localhost"),
            AllowAutoRedirect = false,
        });
}
