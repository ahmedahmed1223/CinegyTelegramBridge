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

    [Theory]
    [InlineData("add", null)]
    [InlineData("insert", "anchor")]
    public async Task ReadsEditorialCollectionsAndSavesUrgentAsConfiguredActor(string action, string? id)
    {
        using var app = new WebApp();
        using var configured = Configure(app);
        using var client = CreateClient(configured);
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);
        foreach (var path in new[] { "/urgent", "/bulletins", "/ticker/published" })
            Assert.Equal(HttpStatusCode.OK, (await client.GetAsync(Root + path)).StatusCode);

        var response = await client.PostAsJsonAsync(Root + "/urgent",
            new { action, id, revision = 3, actor = WebApp.Owner, row = new { enabled = true, values = new { headline = "خبر" } } });
        response.EnsureSuccessStatusCode();
        Assert.Equal(new UrgentWriteResult("urgent-one", 4), await response.Content.ReadFromJsonAsync<UrgentWriteResult>());
        var command = Assert.Single(app.Bridge.Calls, call => call.Op == "urgent.write");
        using var args = JsonDocument.Parse(command.Args);
        Assert.Equal(Actor, args.RootElement.GetProperty("actor").GetInt64());
        Assert.Equal(action, args.RootElement.GetProperty("action").GetString());
        Assert.Equal(id, args.RootElement.GetProperty("id").GetString());
    }

    [Fact]
    public async Task PhotoRowInsertionStagesTheImageAndForwardsTheSameAnchorForBothPhases()
    {
        using var app = new WebApp();
        using var configured = Configure(app);
        using var client = CreateClient(configured);
        client.DefaultRequestHeaders.Authorization = new("Bearer", Token);
        var directory = Path.Combine(app.Root, "bulletin-insert-uploads");
        app.Bridge.BulletinPhotoDirectory = directory;
        app.Bridge.BulletinPhotoActor = Actor;
        var bytes = new byte[] { 137, 80, 78, 71 };
        using var payload = new MultipartFormDataContent();
        payload.Add(new ByteArrayContent(bytes), "image", "fixture.png");
        payload.Add(JsonContent.Create(new Dictionary<string, string> { ["Subject.Text"] = "Story" }), "values");

        using var response = await client.PostAsync(Root + "/bulletins/photo-row/insert?id=b_1&beforeRowId=anchor&field=mojaz_img&revision=1", payload);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(bytes, app.Bridge.BulletinPhotoBytes);
        Assert.Collection(app.Bridge.Calls.Where(call => call.Op == "bulletin.photo"),
            prepare => CheckPhase(prepare.Args, "prepareInsert"),
            apply => CheckPhase(apply.Args, "applyInsert"));
        Assert.Empty(Directory.EnumerateFiles(directory));

        static void CheckPhase(string args, string action)
        {
            using var document = JsonDocument.Parse(args);
            Assert.Equal(action, document.RootElement.GetProperty("action").GetString());
            Assert.Equal("anchor", document.RootElement.GetProperty("beforeRowId").GetString());
            Assert.Equal(1, document.RootElement.GetProperty("revision").GetInt32());
        }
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
        client.DefaultRequestHeaders.Add("X-Newsroom-Operator-Name",
            Microsoft.AspNetCore.WebUtilities.WebEncoders.Base64UrlEncode(Encoding.UTF8.GetBytes(" سلمى\nحمد ")));
        var deadline = DateTimeOffset.UtcNow.AddSeconds(10).ToUnixTimeMilliseconds();
        client.DefaultRequestHeaders.Add("X-Command-Expires-At", deadline.ToString(CultureInfo.InvariantCulture));
        var response = await client.PostAsJsonAsync(url, body);
        Assert.Equal(HttpStatusCode.Conflict, response.StatusCode);
        var command = Assert.Single(app.Bridge.Calls, call => call.Op == "bulletin.playback");
        using var args = JsonDocument.Parse(command.Args);
        Assert.Equal(deadline, args.RootElement.GetProperty("integrationExpiresAt").GetInt64());
        Assert.Equal("سلمى حمد", args.RootElement.GetProperty("integrationOperatorName").GetString());

        client.DefaultRequestHeaders.Remove("X-Newsroom-Operator-Name");
        client.DefaultRequestHeaders.Add("X-Newsroom-Operator-Name", "not+a+base64url+name");
        Assert.Equal(HttpStatusCode.Conflict, (await client.PostAsJsonAsync(url, body)).StatusCode);
        using var invalidArgs = JsonDocument.Parse(app.Bridge.Calls.Last().Args);
        Assert.False(invalidArgs.RootElement.TryGetProperty("integrationOperatorName", out _));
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

    [Fact]
    public async Task ManagedKeysEnforcePerSectionPermissionsAndCanBeRevoked()
    {
        const string keysPath = "/api/accounts/newsroom-keys";
        using var app = new WebApp();
        var admin = await app.SignedInAsync("admin", WebApp.Admin);
        var browserOperator = await app.SignedInAsync("operator", WebApp.Operator);
        var accountResponse = await admin.PostAsync("/api/accounts",
            new CreateAccountRequest("webOnly", "madar", "a long enough password", "Madar", null, "operator"));
        accountResponse.EnsureSuccessStatusCode();

        var request = new NewsroomKeyRequest("Madar", "madar", new("read", "none", "edit"));
        Assert.Equal(HttpStatusCode.Forbidden, (await browserOperator.PostAsync(keysPath, request)).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await admin.PostAsync(keysPath, request with { Username = "admin" })).StatusCode);

        var response = await admin.PostAsync(keysPath, request);
        Assert.Equal(HttpStatusCode.Created, response.StatusCode);
        Assert.True(response.Headers.CacheControl?.NoStore);
        var issued = (await response.Content.ReadFromJsonAsync<CreatedNewsroomKey>())!;
        Assert.Equal(64, issued.Token.Length);
        var listing = await admin.Client.GetStringAsync(keysPath);
        Assert.Contains(issued.Key.Id.ToString(), listing);
        Assert.DoesNotContain(issued.Token, listing);
        var stored = await File.ReadAllTextAsync(Path.Combine(app.Root, "logs", "web", "newsroom-api-keys.json"));
        Assert.DoesNotContain(issued.Token, stored);
        Assert.Contains(Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(issued.Token))), stored);

        using var client = CreateClient(app);
        client.DefaultRequestHeaders.Authorization = new("Bearer", issued.Token);
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync(Root + "/urgent")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.GetAsync(Root + "/bulletins")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.PostAsJsonAsync(Root + "/urgent",
            new { action = "add", revision = 3 })).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.PostAsJsonAsync(Root + "/urgent",
            new { action = "insert", id = "anchor", revision = 3 })).StatusCode);
        Assert.DoesNotContain(app.Bridge.Calls, call => call.Op == "urgent.write");

        Assert.Equal(HttpStatusCode.NoContent, (await admin.Client.DeleteAsync($"{keysPath}/{issued.Key.Id}")).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync(Root + "/urgent")).StatusCode);
    }

    [Fact]
    public async Task LinkedIdentityRequiresAnApprovedSubjectAndIntersectsBothPermissionSets()
    {
        const string keys = "/api/accounts/newsroom-keys";
        using var app = new WebApp();
        var admin = await app.SignedInAsync("admin", WebApp.Admin);
        var editorId = 0L;
        foreach (var username in new[] { "madar", "editor" })
        {
            var account = await admin.PostAsync("/api/accounts",
                new CreateAccountRequest("webOnly", username, "a long enough password", username, null, "operator"));
            account.EnsureSuccessStatusCode();
            if (username == "editor") editorId = (await account.Content.ReadFromJsonAsync<WebAccountResponse>())!.UserId;
        }
        var created = await admin.PostAsync(keys, new NewsroomKeyRequest("Madar", "madar", new("edit", "none", "air", true)));
        created.EnsureSuccessStatusCode();
        var issued = (await created.Content.ReadFromJsonAsync<CreatedNewsroomKey>())!;
        var usersUrl = $"{keys}/{issued.Key.Id}/users";
        var mappings = new NewsroomUsersRequest(true, [new("editor:42", "editor", new("air", "edit", "read", false))]);
        Assert.Equal(HttpStatusCode.OK, (await admin.PutAsync(usersUrl, mappings)).StatusCode);

        using var client = CreateClient(app);
        client.DefaultRequestHeaders.Authorization = new("Bearer", issued.Token);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync(Root + "/identity")).StatusCode);
        client.DefaultRequestHeaders.Add("X-Newsroom-Subject", "editor:43");
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync(Root + "/identity")).StatusCode);
        client.DefaultRequestHeaders.Remove("X-Newsroom-Subject");
        client.DefaultRequestHeaders.Add("X-Newsroom-Subject", "editor:42");

        var identity = await client.GetFromJsonAsync<NewsroomIdentity>(Root + "/identity");
        Assert.Equal("editor", identity?.Username);
        Assert.Equal("editor:42", identity?.Subject);
        Assert.Equal(new NewsroomKeyPermissions("edit", "none", "read"), identity?.Permissions);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.GetAsync(Root + "/bulletins")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.PostAsync(Root + "/output/captures", null)).StatusCode);
        Assert.DoesNotContain(app.Bridge.Calls, call => call.Op == "media.capture");
        Assert.Equal(HttpStatusCode.Forbidden, (await client.PostAsJsonAsync(Root + "/urgent/layers/7/text",
            new AirTextCommand("apply"))).StatusCode);
        var changed = await client.PostAsJsonAsync(Root + "/urgent", new
        {
            action = "add", revision = 3, actor = WebApp.Owner, row = new { enabled = true, values = new { headline = "خبر" } }
        });
        changed.EnsureSuccessStatusCode();
        var command = Assert.Single(app.Bridge.Calls, call => call.Op == "urgent.write");
        using var args = JsonDocument.Parse(command.Args);
        var delegatedActor = args.RootElement.GetProperty("actor").GetInt64();
        Assert.Equal(editorId, delegatedActor);

        app.Bridge.CaptureActor = delegatedActor;
        app.Bridge.CaptureKind = "photo";
        app.Bridge.CapturePath = Path.Combine(app.Root, $"snapshot-web-{app.Bridge.CaptureId}.jpg");
        byte[] jpeg = [0xff, 0xd8, 0xff, 0xd9];
        await File.WriteAllBytesAsync(app.Bridge.CapturePath, jpeg);
        Assert.Equal(HttpStatusCode.OK, (await admin.PutAsync(usersUrl,
            mappings with { Users = [mappings.Users[0] with { Permissions = mappings.Users[0].Permissions with { Capture = true } }] })).StatusCode);
        var capture = await client.PostAsync(Root + "/output/captures", null);
        capture.EnsureSuccessStatusCode();
        Assert.Equal("photo", (await capture.Content.ReadFromJsonAsync<OutputCapture>())?.Kind);
        var status = await client.GetFromJsonAsync<OutputCapture>(Root + $"/output/captures/{app.Bridge.CaptureId}");
        Assert.Equal("ready", status?.State);
        var file = await client.GetAsync(Root + $"/output/captures/{app.Bridge.CaptureId}/file");
        file.EnsureSuccessStatusCode();
        Assert.Equal("image/jpeg", file.Content.Headers.ContentType?.MediaType);
        Assert.Equal(jpeg, await file.Content.ReadAsByteArrayAsync());

        var permissionsUrl = $"{keys}/{issued.Key.Id}/permissions";
        var operatorSession = await app.SignedInAsync("operator", WebApp.Operator);
        var lower = new NewsroomKeyPermissions("read", "none", "none");
        Assert.Equal(HttpStatusCode.Forbidden, (await operatorSession.PutAsync(permissionsUrl, lower)).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await admin.PutAsync(permissionsUrl, lower with { Urgent = "owner" })).StatusCode);
        var updated = await admin.PutAsync(permissionsUrl, lower);
        updated.EnsureSuccessStatusCode();
        var updatedKey = await updated.Content.ReadFromJsonAsync<NewsroomKeyResponse>();
        Assert.Equal(issued.Key with { RequireExternalUser = true, Permissions = lower }, updatedKey);
        identity = await client.GetFromJsonAsync<NewsroomIdentity>(Root + "/identity");
        Assert.Equal(lower, identity?.Permissions);
        Assert.Equal("editor:42", identity?.Subject);
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync(Root + "/urgent")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.GetAsync(Root + "/ticker")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await client.PostAsync(Root + "/output/captures", null)).StatusCode);

        Assert.Equal(HttpStatusCode.OK, (await admin.PutAsync(usersUrl, mappings with { Users = [] })).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync(Root + "/identity")).StatusCode);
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
