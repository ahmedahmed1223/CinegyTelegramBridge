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
        keys.MapPut("/{id:guid}/permissions", UpdatePermissions).Produces<NewsroomKeyResponse>()
            .Produces<ErrorResponse>(400).Produces<ErrorResponse>(403).Produces<ErrorResponse>(404);
        keys.MapGet("/{id:guid}/users", ListUsers).Produces<NewsroomUsersRequest>().Produces<ErrorResponse>(404);
        keys.MapPut("/{id:guid}/users", SetUsers).Produces<NewsroomUsersRequest>()
            .Produces<ErrorResponse>(400).Produces<ErrorResponse>(404).Produces<ErrorResponse>(503);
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
        if (!ValidPermissions(request.Permissions) ||
            (permissions.All(level => level == "none") && !request.Permissions.Capture))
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

    private static async Task<IResult> UpdatePermissions(Guid id, NewsroomKeyPermissions permissions,
        NewsroomKeyStore keys, IConfiguration config, HttpContext http, ILoggerFactory logs)
    {
        if (!ValidPermissions(permissions)) return ApiErrors.Of(400, "integration_key_permissions");
        if ((permissions.Urgent == "air" || permissions.Bulletins == "air" || permissions.Ticker == "air") &&
            !NewsroomIntegrationAuth.ManagedAirEnabled(config))
            return ApiErrors.Of(403, "integration_air_disabled");

        var key = await keys.UpdatePermissionsAsync(id, permissions);
        if (key is null) return ApiErrors.Of(404, "integration_key_missing");

        logs.CreateLogger("CinegyBridge.Web.Integrations").LogInformation(
            "Newsroom API key {KeyId} permissions updated by account {UserId}", id, http.User.UserId());
        return TypedResults.Ok(key);
    }

    private static async Task<IResult> ListUsers(Guid id, NewsroomKeyStore keys)
    {
        var key = await keys.FindByIdAsync(id);
        return key is null ? ApiErrors.Of(404, "integration_key_missing") :
            TypedResults.Ok(new NewsroomUsersRequest(key.Info.RequireExternalUser, key.Users?.Select(user => user.Info).ToArray() ?? []));
    }

    private static async Task<IResult> SetUsers(Guid id, NewsroomUsersRequest request, NewsroomKeyStore keys,
        AccountStore accounts, BridgeIdentity identities, HttpContext http, ILoggerFactory logs)
    {
        if (request.Users is not { Count: <= 100 }) return ApiErrors.Of(400, "integration_users_invalid");
        if (await keys.FindByIdAsync(id) is null) return ApiErrors.Of(404, "integration_key_missing");

        var subjects = new HashSet<string>(StringComparer.Ordinal);
        var actors = new HashSet<long>();
        var users = new List<NewsroomUserBinding>();
        foreach (var user in request.Users)
        {
            if (user is null || !NewsroomIntegrationAuth.ValidSubject(user.Subject) || !subjects.Add(user.Subject) ||
                !AccountStore.IsValidUsername(user.Username) || !ValidPermissions(user.Permissions))
                return ApiErrors.Of(400, "integration_users_invalid");
            var account = await accounts.FindAsync(user.Username);
            if (account is not { WebOnly: true } || !actors.Add(account.UserId))
                return ApiErrors.Of(400, "integration_key_account");
            var actor = await identities.GetAsync(account.UserId, http.RequestAborted);
            if (actor.State == IdentityState.Unavailable) return ApiErrors.BridgeUnavailable();
            if (actor.User is not { WebOnly: true, Role: "operator" })
                return ApiErrors.Of(400, "integration_key_account");
            users.Add(new(user with { Username = account.Username }, account.UserId));
        }

        if (!await keys.ReplaceUsersAsync(id, request.RequireExternalUser, users))
            return ApiErrors.Of(404, "integration_key_missing");
        logs.CreateLogger("CinegyBridge.Web.Integrations").LogInformation(
            "Newsroom API key {KeyId} mappings changed by account {UserId}; linked actors {ActorCount}",
            id, http.User.UserId(), users.Count);
        return TypedResults.Ok(new NewsroomUsersRequest(request.RequireExternalUser, users.Select(user => user.Info).ToArray()));
    }

    private static bool ValidPermissions(NewsroomKeyPermissions? permissions)
    {
        if (permissions is null) return false;
        string[] levels = [permissions.Urgent, permissions.Bulletins, permissions.Ticker];
        return levels.All(level => level is "none" or "read" or "edit" or "air");
    }

    private static async Task<IResult> Revoke(Guid id, NewsroomKeyStore keys, HttpContext http, ILoggerFactory logs)
    {
        if (await keys.RevokeAsync(id))
            logs.CreateLogger("CinegyBridge.Web.Integrations").LogInformation(
                "Newsroom API key {KeyId} revoked by account {UserId}", id, http.User.UserId());
        return TypedResults.NoContent();
    }
}
