using System.Security.Cryptography;
using System.Text;
using CinegyBridge.Web.Endpoints;
using CinegyBridge.Web.Storage;

namespace CinegyBridge.Web.Auth;

internal sealed record NewsroomUserBinding(NewsroomUserRequest Info, long ActorId);
internal sealed record NewsroomKeyRecord(NewsroomKeyResponse Info, long ActorId, string TokenSha256,
    IReadOnlyList<NewsroomUserBinding>? Users = null);
internal sealed record NewsroomKeysDocument(IReadOnlyList<NewsroomKeyRecord> Keys);

internal sealed class NewsroomKeyStore(WebOptions options)
{
    private readonly JsonFileStore<NewsroomKeysDocument> _store = new(
        Path.Combine(options.StateDirectory, "newsroom-api-keys.json"), () => new([]));

    internal static string Digest(string token) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token)));

    internal Task<NewsroomKeyResponse[]> ListAsync() => _store.ReadAsync(document =>
        document.Keys.Select(key => key.Info).OrderByDescending(key => key.CreatedAt).ToArray());

    internal Task<NewsroomKeyRecord?> FindAsync(string digest) =>
        _store.ReadAsync(document => document.Keys.FirstOrDefault(key => key.TokenSha256 == digest));

    internal Task<bool> AddAsync(NewsroomKeyRecord key) =>
        _store.ReplaceAsync(document => (new NewsroomKeysDocument([.. document.Keys, key]), true));

    internal Task<NewsroomKeyRecord?> FindByIdAsync(Guid id) =>
        _store.ReadAsync(document => document.Keys.FirstOrDefault(key => key.Info.Id == id));

    internal Task<NewsroomKeyResponse?> UpdatePermissionsAsync(Guid id, NewsroomKeyPermissions permissions) =>
        _store.ReplaceAsync<NewsroomKeyResponse?>(document =>
        {
            var key = document.Keys.FirstOrDefault(key => key.Info.Id == id);
            if (key is null) return (null, null);
            var info = key.Info with { Permissions = permissions };
            var updated = document.Keys.Select(candidate => candidate.Info.Id == id ? candidate with { Info = info } : candidate).ToArray();
            return (new NewsroomKeysDocument(updated), info);
        });

    internal Task<bool> ReplaceUsersAsync(Guid id, bool requireExternalUser, IReadOnlyList<NewsroomUserBinding> users) =>
        _store.ReplaceAsync(document =>
        {
            if (!document.Keys.Any(key => key.Info.Id == id)) return (null, false);
            var updated = document.Keys.Select(key => key.Info.Id == id
                ? key with { Info = key.Info with { RequireExternalUser = requireExternalUser }, Users = users }
                : key).ToArray();
            return (new NewsroomKeysDocument(updated), true);
        });

    internal Task<bool> RevokeAsync(Guid id) =>
        _store.ReplaceAsync(document =>
        {
            var remaining = document.Keys.Where(key => key.Info.Id != id).ToArray();
            return remaining.Length == document.Keys.Count ? (null, false) : (new NewsroomKeysDocument(remaining), true);
        });
}
