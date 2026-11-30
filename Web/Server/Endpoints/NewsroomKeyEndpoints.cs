using System.Security.Cryptography;
using CinegyBridge.Web.Accounts;
using CinegyBridge.Web.Auth;

namespace CinegyBridge.Web.Endpoints;

internal static class NewsroomKeyEndpoints
{
    internal static void MapNewsroomKeyEndpoints(this IEndpointRouteBuilder app)
    {
        var keys = app.MapGroup("/api/accounts/newsroom-keys").WithTags("Accounts")
            .RequireAuthorization(AccountEndpoints.AdminPolicy)
            .AddEndpointFilter((context, next) =>
            {
                context.HttpContext.Response.Headers.CacheControl = "no-store";
                return next(context);
            });
        keys.MapGet("", List).Produces<NewsroomKeysResponse>();
        keys.MapPost("", Create).Produces<CreatedNewsroomKey>(201)
            .Produces<ErrorResponse>(400).Produces<ErrorResponse>(403).Produces<ErrorResponse>(503);
        keys.MapDelete("/{id:guid}", Revoke).Produces(204);
    }

    private static async Task<NewsroomKeysResponse> List(NewsroomKeyStore keys, IConfiguration config) =>
        new(await keys.ListAsync(), NewsroomIntegrationAuth.ManagedAirEnabled(config));

    private static async Task<IResult> Create(NewsroomKeyRequest request, NewsroomKeyStore keys, AccountStore accounts,
        BridgeIdentity identities, IConfiguration config, TimeProvider clock, HttpContext http, ILoggerFactory logs)
    {
        var label = request.Label?.Trim();
        if (label is not { Length: > 0 and <= 80 } || label.Any(char.IsControl) ||
            !AccountStore.IsValidUsername(request.Username) || request.Permissions is null)
            return ApiErrors.Of(400, "integration_key_invalid");

        string[] permissions = [request.Permissions.Urgent, request.Permissions.Bulletins, request.Permissions.Ticker];
        if (permissions.Any(level => level is not ("none" or "read" or "edit" or "air")) ||
            permissions.All(level => level == "none"))
            return ApiErrors.Of(400, "integration_key_permissions");
        if (permissions.Contains("air") && !NewsroomIntegrationAuth.ManagedAirEnabled(config))
            return ApiErrors.Of(403, "integration_air_disabled");

        var account = await accounts.FindAsync(request.Username);
        if (account is not { WebOnly: true }) return ApiErrors.Of(400, "integration_key_account");
        var actor = await identities.GetAsync(account.UserId, http.RequestAborted);
        if (actor.State == IdentityState.Unavailable) return ApiErrors.BridgeUnavailable();
        if (actor.User is not { WebOnly: true, Role: "operator" })
            return ApiErrors.Of(400, "integration_key_account");

        var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
        var info = new NewsroomKeyResponse(Guid.NewGuid(), label, account.Username, request.Permissions, clock.GetUtcNow());
        await keys.AddAsync(new(info, account.UserId, NewsroomKeyStore.Digest(token)));
        logs.CreateLogger("CinegyBridge.Web.Integrations").LogInformation(
            "Newsroom API key {KeyId} created by account {UserId} for actor {ActorId}", info.Id, http.User.UserId(), account.UserId);
        return TypedResults.Created($"/api/accounts/newsroom-keys/{info.Id}", new CreatedNewsroomKey(info, token));
    }

    private static async Task<IResult> Revoke(Guid id, NewsroomKeyStore keys, HttpContext http, ILoggerFactory logs)
    {
        if (await keys.RevokeAsync(id))
            logs.CreateLogger("CinegyBridge.Web.Integrations").LogInformation(
                "Newsroom API key {KeyId} revoked by account {UserId}", id, http.User.UserId());
        return TypedResults.NoContent();
    }
}
