using System.Security.Cryptography;
using System.Text;
using CinegyBridge.Web.Endpoints;
using CinegyBridge.Web.Storage;

namespace CinegyBridge.Web.Auth;

internal sealed record NewsroomKeyRecord(NewsroomKeyResponse Info, long ActorId, string TokenSha256);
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

    internal Task<bool> RevokeAsync(Guid id) =>
        _store.ReplaceAsync(document =>
        {
            var remaining = document.Keys.Where(key => key.Info.Id != id).ToArray();
            return remaining.Length == document.Keys.Count ? (null, false) : (new NewsroomKeysDocument(remaining), true);
        });
}
