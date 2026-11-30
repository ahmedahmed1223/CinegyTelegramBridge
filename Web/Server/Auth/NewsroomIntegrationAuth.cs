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
    IConfiguration config) : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
{
    internal const string SchemeName = "NewsroomIntegration";
    private const string BearerPrefix = "Bearer ";

    protected override Task<AuthenticateResult> HandleAuthenticateAsync()
    {
        var header = Request.Headers.Authorization.ToString();
        var hash = config["NewsroomIntegration:TokenSha256"];
        if (!Request.IsHttps || hash is not { Length: 64 } || !hash.All(Uri.IsHexDigit) ||
            !long.TryParse(config["NewsroomIntegration:ActorId"], NumberStyles.None, CultureInfo.InvariantCulture, out var actor) ||
            actor < AccountsDocument.WebOnlyIdBase ||
            header.Length != BearerPrefix.Length + 64 || !header.StartsWith(BearerPrefix, StringComparison.OrdinalIgnoreCase) ||
            !header[BearerPrefix.Length..].All(Uri.IsHexDigit))
            return Task.FromResult(AuthenticateResult.NoResult());

        var supplied = SHA256.HashData(Encoding.UTF8.GetBytes(header[BearerPrefix.Length..]));
        if (!CryptographicOperations.FixedTimeEquals(supplied, Convert.FromHexString(hash)))
            return Task.FromResult(AuthenticateResult.Fail("Invalid integration credential."));

        var identity = new ClaimsIdentity(
            [new Claim(ClaimTypes.NameIdentifier, actor.ToString(CultureInfo.InvariantCulture))], SchemeName);
        return Task.FromResult(AuthenticateResult.Success(new AuthenticationTicket(new ClaimsPrincipal(identity), SchemeName)));
    }
}
