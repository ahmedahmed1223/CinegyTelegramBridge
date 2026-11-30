using System.Globalization;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using CinegyBridge.Web.Accounts;
using Microsoft.AspNetCore.Authentication;
using Microsoft.Extensions.Options;

namespace CinegyBridge.Web.Auth;

internal sealed class NewsroomIntegrationAuth(
    IOptionsMonitor<AuthenticationSchemeOptions> options,
    ILoggerFactory logger,
    UrlEncoder encoder,
    IConfiguration config,
    NewsroomKeyStore keys,
    AccountStore accounts,
    BridgeIdentity identities) : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
{
    internal const string SchemeName = "NewsroomIntegration";
    internal const string KeyIdClaim = "cgb.newsroom.key";
    internal const string PermissionPrefix = "cgb.newsroom.permission.";
    private const string BearerPrefix = "Bearer ";

    internal static bool ManagedAirEnabled(IConfiguration config) =>
        config.GetValue<bool?>("NewsroomIntegration:AllowAir") != false;

    protected override async Task<AuthenticateResult> HandleAuthenticateAsync()
    {
        var header = Request.Headers.Authorization.ToString();
        if (!Request.IsHttps || header.Length != BearerPrefix.Length + 64 ||
            !header.StartsWith(BearerPrefix, StringComparison.OrdinalIgnoreCase) ||
            !header[BearerPrefix.Length..].All(Uri.IsHexDigit))
            return AuthenticateResult.NoResult();

        var supplied = SHA256.HashData(Encoding.UTF8.GetBytes(header[BearerPrefix.Length..]));
        var managed = await keys.FindAsync(Convert.ToHexString(supplied));
        if (managed is not null)
        {
            var account = await accounts.FindAsync(managed.Info.Username);
            if (account is not { WebOnly: true } || account.UserId != managed.ActorId)
                return AuthenticateResult.Fail("Integration account unavailable.");
            var actorIdentity = await identities.GetAsync(managed.ActorId, Context.RequestAborted);
            if (actorIdentity.User is not { WebOnly: true, Role: "operator" })
                return AuthenticateResult.Fail("Integration account unavailable.");
            var permissions = managed.Info.Permissions;
            return Accept(managed.ActorId,
                new(KeyIdClaim, managed.Info.Id.ToString("N")),
                new(PermissionPrefix + "urgent", permissions.Urgent),
                new(PermissionPrefix + "bulletins", permissions.Bulletins),
                new(PermissionPrefix + "ticker", permissions.Ticker));
        }

        var hash = config["NewsroomIntegration:TokenSha256"];
        if (hash is not { Length: 64 } || !hash.All(Uri.IsHexDigit) ||
            !long.TryParse(config["NewsroomIntegration:ActorId"], NumberStyles.None, CultureInfo.InvariantCulture, out var actor) ||
            actor < AccountsDocument.WebOnlyIdBase)
            return AuthenticateResult.NoResult();
        if (!CryptographicOperations.FixedTimeEquals(supplied, Convert.FromHexString(hash)))
            return AuthenticateResult.Fail("Invalid integration credential.");
        return Accept(actor);
    }

    private static AuthenticateResult Accept(long actor, params Claim[] claims)
    {
        var identity = new ClaimsIdentity(
            [new Claim(ClaimTypes.NameIdentifier, actor.ToString(CultureInfo.InvariantCulture)), .. claims], SchemeName);
        return AuthenticateResult.Success(new AuthenticationTicket(new ClaimsPrincipal(identity), SchemeName));
    }
}
