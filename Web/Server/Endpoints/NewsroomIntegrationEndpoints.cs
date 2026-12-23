using System.Globalization;
using System.Security.Claims;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.WebUtilities;
using System.Text.Json.Nodes;
using CinegyBridge.Web.Auth;
using CinegyBridge.Web.Bridge;

namespace CinegyBridge.Web.Endpoints;

internal sealed class NewsroomIntegrationEndpoint;

public static partial class ContentEndpoints
{
    public static void MapNewsroomIntegrationEndpoints(this IEndpointRouteBuilder app)
    {
        var api = app.MapGroup("/api/integrations/newsroom/v1")
            .WithTags("Newsroom integration")
            .WithMetadata(new NewsroomIntegrationEndpoint())
            .RequireAuthorization(NewsroomIntegrationAuth.SchemeName)
            .RequireRateLimiting(NewsroomIntegrationAuth.SchemeName)
            .AddEndpointFilter(AdmitIntegrationRequest);

        api.MapGet("/identity", IntegrationIdentity).Produces<NewsroomIdentity>();
        var captures = api.MapGroup("/output/captures").WithMetadata(new IntegrationCapture());
        captures.MapPost("", (IBridgeChannel bridge, HttpContext http) =>
            StatusEndpoints.ReadCapture(bridge, http, "start", null, "photo")).Produces<OutputCapture>();
        captures.MapGet("/{id}", (string id, IBridgeChannel bridge, HttpContext http) =>
            StatusEndpoints.ReadCapture(bridge, http, "status", id, null)).Produces<OutputCapture>();
        captures.MapGet("/{id}/file", StatusEndpoints.ReadCapturePhoto).Produces(200, contentType: "image/jpeg");

        api.MapGet("/urgent", (int? page, string? search, IBridgeChannel bridge, HttpContext http) =>
            List("urgent", page, search, null, bridge, http)).Produces<ContentPage>();
        api.MapPost("/urgent", WriteUrgent).Produces<UrgentWriteResult>();
        api.MapGet("/urgent/on-air", ReadIntegrationUrgentAir).Produces<NewsroomUrgentAir>()
            .Produces<ErrorResponse>(403).Produces<ErrorResponse>(404).Produces<ErrorResponse>(503);
        api.MapGet("/urgent/manual", (IBridgeChannel bridge, HttpContext http) =>
            UrgentManual(new("status"), bridge, http)).Produces<UrgentManualResponse>();
        api.MapPost("/urgent/manual", UrgentManual).Produces<UrgentManualResponse>();
        api.MapGet("/urgent/playback", (IBridgeChannel bridge, HttpContext http) =>
            UrgentPlayback(new("status"), bridge, http)).Produces<UrgentPlaybackResponse>();
        api.MapPost("/urgent/playback", UrgentPlayback).Produces<UrgentPlaybackResponse>();
        api.MapGet("/urgent/timing", (IBridgeChannel bridge, HttpContext http) =>
            UrgentTiming(new("status"), bridge, http)).Produces<UrgentTimingState>();
        api.MapPost("/urgent/timing", UrgentTiming).Produces<UrgentTimingState>();
        api.MapPost("/urgent/layers/{layer:int}/text", AirTextEndpoints.Correct).Produces<AirTextResult>();
        api.MapPost("/urgent/layers/{layer:int}/removal", AirLayerRemovalEndpoints.Remove).Produces<AirLayerRemovalResult>();
        api.MapPost("/urgent/layers/{layer:int}/exit-timer", AirTimerEndpoints.Timer).Produces<AirTimerResult>();

        api.MapGet("/bulletins", (int? page, string? search, IBridgeChannel bridge, HttpContext http) =>
            List("bulletins", page, search, null, bridge, http)).Produces<ContentPage>();
        api.MapGet("/bulletins/designs", GetBulletinDesigns).Produces<BulletinDesignOptions>();
        api.MapGet("/bulletins/{id}/editor", (string id, int? page, IBridgeChannel bridge, HttpContext http) =>
            EditBulletin(new("read", Id: id, Page: page), bridge, http)).Produces<BulletinEditor>();
        api.MapPost("/bulletins/editor", EditBulletin).Produces<BulletinEditor>();
        api.MapGet("/bulletins/{id}/playback", (string id, IBridgeChannel bridge, HttpContext http) =>
            ControlBulletinPlayback(new("status", id), bridge, http)).Produces<BulletinPlayback>();
        api.MapPost("/bulletins/playback", ControlBulletinPlayback).Produces<BulletinPlayback>();
        api.MapGet("/bulletins/{id}/schedule", (string id, int? page, IBridgeChannel bridge, HttpContext http) =>
            ScheduleBulletin(new("list", id, Page: page), bridge, http)).Produces<BulletinSchedulePage>();
        api.MapPost("/bulletins/schedule", ScheduleBulletin).Produces<BulletinSchedulePage>();
        api.MapGet("/bulletins/preview", PreviewBulletin).Produces<BulletinPreview>();
        api.MapPost("/bulletins/paste", PasteBulletin).Produces<BulletinPasteResult>();
        var bulletinMedia = api.MapGroup("/bulletins").WithMetadata(new EditorialUpload());
        BulletinPhotoEndpoints.Map(bulletinMedia, includeInsert: true);
        BulletinSceneImageEndpoints.Map(bulletinMedia);
        BulletinManagementEndpoints.Map(api.MapGroup("/bulletins/management"));
        BulletinAfterUrgentEndpoints.Map(api.MapGroup("/bulletins/after-urgent"));
        BulletinReportEndpoints.Map(api.MapGroup("/reports/bulletins"));
        TickerReportEndpoints.Map(api.MapGroup("/reports/ticker"));

        api.MapGet("/ticker", (int? pausedPage, IBridgeChannel bridge, HttpContext http) =>
            TickerEditor(new("status", PausedPage: pausedPage), bridge, http)).Produces<TickerEditorState>();
        api.MapGet("/ticker/published", (int? page, string? search, IBridgeChannel bridge, HttpContext http) =>
            List("ticker", page, search, null, bridge, http)).Produces<ContentPage>();
        api.MapPost("/ticker", TickerEditor).Produces<TickerEditorState>();
        api.MapGet("/ticker/sets", (IBridgeChannel bridge, HttpContext http) =>
            TickerSets(new("status"), bridge, http)).Produces<TickerSetsState>();
        api.MapPost("/ticker/sets", TickerSets).Produces<TickerSetsState>();
        api.MapGet("/ticker/backups", (int? page, IBridgeChannel bridge, HttpContext http) =>
            TickerBackups(new("list", Page: page), bridge, http)).Produces<TickerBackupResponse>();
        api.MapPost("/ticker/backups", TickerBackups).Produces<TickerBackupResponse>().Produces(204);
        api.MapPost("/ticker/sheet", TickerSheet).Produces<TickerSheetPreview>().Produces(204);
        TickerTxtEndpoints.Map(api.MapGroup("/ticker").WithMetadata(new EditorialUpload()));
    }

    private static async Task<IResult> ReadIntegrationUrgentAir(IBridgeChannel bridge, HttpContext http)
    {
        var reply = await bridge.SendAsync("urgent.on-air", new { actor = http.User.UserId() }, http.RequestAborted);
        return reply.Ok ? TypedResults.Ok(reply.Data.Deserialize<NewsroomUrgentAir>(JsonDefaults.Options)) : reply.Error switch
        {
            "forbidden" => ApiErrors.Of(403, reply.Error),
            "content_disabled" => ApiErrors.Of(404, reply.Error),
            _ => ApiErrors.BridgeUnavailable(),
        };
    }

    private static IResult IntegrationIdentity(HttpContext http, IConfiguration config)
    {
        var user = http.User;
        if (!user.HasClaim(claim => claim.Type == NewsroomIntegrationAuth.KeyIdClaim))
            return ApiErrors.Of(403, "integration_key_scope");
        string Scope(string section) => user.FindFirstValue(NewsroomIntegrationAuth.PermissionPrefix + section) ?? "none";
        return TypedResults.Ok(new NewsroomIdentity(user.Identity?.Name, user.FindFirstValue(NewsroomIntegrationAuth.SubjectClaim),
            new(Scope("urgent"), Scope("bulletins"), Scope("ticker"), Scope("capture") == "true"),
            NewsroomIntegrationAuth.ManagedAirEnabled(config)));
    }

    private static ValueTask<object?> AdmitIntegrationRequest(EndpointFilterInvocationContext request, EndpointFilterDelegate next)
    {
        var http = request.HttpContext;
        http.Response.Headers.CacheControl = "no-store";
        // This filter runs after integration authentication. Timestamp the response
        // as headers leave, so time spent waiting for the worker is not clock skew.
        var clock = http.RequestServices.GetRequiredService<TimeProvider>();
        http.Response.OnStarting(() =>
        {
            http.Response.Headers["X-Newsroom-Time-Ms"] =
                clock.GetUtcNow().ToUnixTimeMilliseconds().ToString(CultureInfo.InvariantCulture);
            return Task.CompletedTask;
        });
        if (http.GetEndpoint()?.Metadata.GetMetadata<IntegrationCapture>() is not null)
            return http.User.HasClaim(NewsroomIntegrationAuth.PermissionPrefix + "capture", "true")
                ? next(request)
                : ValueTask.FromResult<object?>(ApiErrors.Of(403, "integration_key_scope"));
        if (http.Request.Path == "/api/integrations/newsroom/v1/identity") return next(request);
        var access = HttpMethods.IsGet(http.Request.Method) ? IntegrationAccess.Read :
            request.Arguments.Select(ClassifyIntegrationCommand).FirstOrDefault(value => value != IntegrationAccess.Unknown);
        if (access == IntegrationAccess.Unknown && http.GetEndpoint()?.Metadata.GetMetadata<EditorialUpload>() is not null)
            access = IntegrationAccess.Edit;
        if (access == IntegrationAccess.Unknown)
            return ValueTask.FromResult<object?>(ApiErrors.Of(400, "integration_action_invalid"));
        var managed = http.User.HasClaim(claim => claim.Type == NewsroomIntegrationAuth.KeyIdClaim);
        if (managed && !ManagedKeyAllows(http, access))
            return ValueTask.FromResult<object?>(ApiErrors.Of(403, "integration_key_scope"));
        if (access != IntegrationAccess.Air) return next(request);
        var config = http.RequestServices.GetRequiredService<IConfiguration>();
        if (!(managed ? NewsroomIntegrationAuth.ManagedAirEnabled(config) : config.GetValue<bool>("NewsroomIntegration:AllowAir")))
            return ValueTask.FromResult<object?>(ApiErrors.Of(403, "integration_air_disabled"));

        var now = clock.GetUtcNow();
        if (!long.TryParse(http.Request.Headers["X-Command-Expires-At"].ToString(), NumberStyles.None,
                CultureInfo.InvariantCulture, out var expires) ||
            expires <= now.ToUnixTimeMilliseconds() || expires > now.AddSeconds(15).ToUnixTimeMilliseconds())
            return ValueTask.FromResult<object?>(ApiErrors.Of(400, "integration_expiry_invalid"));

        var index = request.Arguments.IndexOf(request.Arguments.First(value => value is IBridgeChannel));
        var operatorName = ReadOperatorDisplayName(http.Request.Headers["X-Newsroom-Operator-Name"].ToString());
        request.Arguments[index] = new ExpiringIntegrationChannel((IBridgeChannel)request.Arguments[index]!, expires, operatorName);
        return next(request);
    }

    private static string? ReadOperatorDisplayName(string encoded)
    {
        if (encoded.Length is 0 or > 540 ||
            !encoded.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_')) return null;
        try
        {
            var decoded = new UTF8Encoding(false, true).GetString(WebEncoders.Base64UrlDecode(encoded));
            var name = Regex.Replace(decoded, @"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+", " ").Trim();
            return name.Length is > 0 and <= 100 ? name : null;
        }
        catch (FormatException) { return null; }
        catch (DecoderFallbackException) { return null; }
    }

    private static bool ManagedKeyAllows(HttpContext http, IntegrationAccess required)
    {
        if (!http.Request.Path.StartsWithSegments("/api/integrations/newsroom/v1", out var path)) return false;
        var section = path.StartsWithSegments("/urgent") ? "urgent" :
            path.StartsWithSegments("/bulletins") || path.StartsWithSegments("/reports/bulletins") ? "bulletins" :
            path.StartsWithSegments("/ticker") || path.StartsWithSegments("/reports/ticker") ? "ticker" : "";
        if (section.Length == 0) return false;
        var granted = http.User.FindFirstValue(NewsroomIntegrationAuth.PermissionPrefix + section) switch
        {
            "read" => IntegrationAccess.Read,
            "edit" => IntegrationAccess.Edit,
            "air" => IntegrationAccess.Air,
            _ => IntegrationAccess.Unknown,
        };
        return granted >= required;
    }

    private static IntegrationAccess ClassifyIntegrationCommand(object? command) => command switch
        {
            UrgentWriteRequest { Action: "add" or "insert" or "update" or "remove" or "up" or "down" or "timing" } => IntegrationAccess.Edit,
            UrgentManualRequest { Action: "options" or "preview" or "rehearse-preview" } => IntegrationAccess.Edit,
            UrgentManualRequest { Action: "show" or "hide" or "rehearse" } => IntegrationAccess.Air,
            UrgentTimingRequest { Action: "save" } => IntegrationAccess.Air,
            AirTextCommand { Action: "inspect" or "preview" } or AirLayerRemovalCommand { Action: "preview" } => IntegrationAccess.Edit,
            AirTextCommand { Action: "apply" } or AirLayerRemovalCommand { Action: "apply" } => IntegrationAccess.Air,
            AirTimerCommand { Action: "inspectExit" or "previewExit" } => IntegrationAccess.Edit,
            AirTimerCommand { Action: "applyExit" } => IntegrationAccess.Air,
            UrgentPlaybackRequest { Action: "preview" or "preview-selected" } => IntegrationAccess.Edit,
            UrgentPlaybackRequest { Action: "start" or "start-selected" or "pause" or "resume" or "skip" or "stop" } => IntegrationAccess.Air,
            BulletinEditRequest { Action: "create" or "copy" or "rename" or "design" or "timing" or "add" or "insert" or "update"
                or "remove" or "up" or "down" or "skip" } => IntegrationAccess.Edit,
            BulletinPlaybackRequest { Action: "review" } => IntegrationAccess.Edit,
            BulletinPlaybackRequest { Action: "start" or "stop" } => IntegrationAccess.Air,
            BulletinScheduleRequest { Action: "add" or "cancel" } => IntegrationAccess.Air,
            BulletinPasteRequest { Action: "preview" or "commit" } => IntegrationAccess.Edit,
            BulletinManagementReviewCommand or BulletinAfterUrgentReviewCommand => IntegrationAccess.Edit,
            BulletinManagementConfirmCommand or BulletinAfterUrgentConfirmCommand => IntegrationAccess.Air,
            TickerDraftRequest { Action: "start" or "start_shared" or "add" or "insert" or "update" or "remove" or "move" or "up" or "down"
                or "discard" or "clear" or "pause" or "resume" or "share" or "handover" or "review_conflict"
                or "preview_paste" or "apply_paste" or "request_lock" or "approve_lock" or "deny_lock" or "force_release" } => IntegrationAccess.Edit,
            TickerDraftRequest { Action: "publish" or "append" or "replace" or "schedule" or "unschedule" } => IntegrationAccess.Air,
            TickerSetRequest { Action: "save" or "replace" or "load" or "delete" } => IntegrationAccess.Edit,
            TickerBackupRequest { Action: "preview" } or TickerSheetRequest { Action: "preview" } => IntegrationAccess.Edit,
            TickerBackupRequest { Action: "restore" } or TickerSheetRequest { Action: "apply", Target: "air" } => IntegrationAccess.Air,
            TickerSheetRequest { Action: "apply", Target: "draft" } => IntegrationAccess.Edit,
            _ => IntegrationAccess.Unknown,
        };

    private sealed class EditorialUpload;
    private sealed class IntegrationCapture;
    private enum IntegrationAccess { Unknown, Read, Edit, Air }

    private sealed class ExpiringIntegrationChannel(IBridgeChannel channel, long expires, string? operatorName) : IBridgeChannel
    {
        public Task<BridgeReply> SendAsync(string op, object? args, CancellationToken cancellationToken)
        {
            var arguments = JsonSerializer.SerializeToNode(args, JsonDefaults.Options)!.AsObject();
            arguments["integrationExpiresAt"] = JsonValue.Create(expires);
            if (operatorName is not null) arguments["integrationOperatorName"] = JsonValue.Create(operatorName);
            return channel.SendAsync(op, arguments, cancellationToken);
        }
    }
}
