using System.Globalization;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using CinegyBridge.Web.Accounts;
using CinegyBridge.Web.Endpoints;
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
    internal const string SubjectHeader = "X-Newsroom-Subject";
    internal const string SubjectClaim = "cgb.newsroom.subject";

    internal static bool ValidSubject(string? subject) => subject is { Length: > 0 and <= 128 } &&
        subject.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.' or ':' or '@');

    private static string Intersect(string first, string second)
    {
        static int Rank(string level) => level switch { "air" => 3, "edit" => 2, "read" => 1, _ => 0 };
        return Math.Min(Rank(first), Rank(second)) switch { 3 => "air", 2 => "edit", 1 => "read", _ => "none" };
    }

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
        var hasSubject = Request.Headers.TryGetValue(SubjectHeader, out var subjectValues);
        if (managed is not null)
        {
            var subject = subjectValues.ToString();
            var binding = hasSubject && ValidSubject(subject)
                ? managed.Users?.FirstOrDefault(user => string.Equals(user.Info.Subject, subject, StringComparison.Ordinal))
                : null;
            if ((hasSubject || managed.Info.RequireExternalUser) && binding is null)
                return AuthenticateResult.Fail("Integration identity unavailable.");
            var actorId = binding?.ActorId ?? managed.ActorId;
            var account = await accounts.FindAsync(binding?.Info.Username ?? managed.Info.Username);
            if (account is not { WebOnly: true } || account.UserId != actorId)
                return AuthenticateResult.Fail("Integration account unavailable.");
            var actorIdentity = await identities.GetAsync(actorId, Context.RequestAborted);
            if (actorIdentity.User is not { WebOnly: true, Role: "operator" })
                return AuthenticateResult.Fail("Integration account unavailable.");
            var permissions = managed.Info.Permissions;
            if (binding is not null)
            {
                var scoped = binding.Info.Permissions;
                permissions = new NewsroomKeyPermissions(
                    Intersect(permissions.Urgent, scoped.Urgent),
                    Intersect(permissions.Bulletins, scoped.Bulletins),
                    Intersect(permissions.Ticker, scoped.Ticker),
                    permissions.Capture && scoped.Capture);
            }
            var claims = new List<Claim>
            {
                new(ClaimTypes.Name, account.Username),
                new(PermissionPrefix + "capture", permissions.Capture ? "true" : "false"),
                new(KeyIdClaim, managed.Info.Id.ToString("N")),
                new(PermissionPrefix + "urgent", permissions.Urgent),
                new(PermissionPrefix + "bulletins", permissions.Bulletins),
                new(PermissionPrefix + "ticker", permissions.Ticker),
            };
            if (binding is not null) claims.Add(new(SubjectClaim, subject));
            return Accept(actorId, claims.ToArray());
        }

        if (hasSubject) return AuthenticateResult.Fail("Integration identity unavailable.");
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
