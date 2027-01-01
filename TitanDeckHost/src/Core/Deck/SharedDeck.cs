using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace TitanDeckHost.Core.Deck;

/// <summary>Deck keys a TitanDeck sent, with who sent them and when. Revision
/// changes when the keys do.</summary>
public sealed record SharedDeckLayout(string Revision, DateTimeOffset SharedAt, string SharedBy, JsonElement Deck);

/// <summary>
/// The deck keys one TitanDeck passes to another, such as the cart's screen
/// (TitanDeckPi). Only the last lot is kept. What's in them is TitanDeck's
/// business: here they only have to look like a deck profile and not be huge.
/// </summary>
public sealed class SharedDeckStore
{
    public const int MaxBytes = 1_000_000;

    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly string? _path;
    private readonly object _lock = new();
    private SharedDeckLayout? _layout;

    /// <param name="path">JSON file they're kept in, or null to keep them in memory.</param>
    public SharedDeckStore(string? path = null)
    {
        _path = path;
        if (path is null || !File.Exists(path)) return;
        try { _layout = JsonSerializer.Deserialize<SharedDeckLayout>(File.ReadAllText(path), Json); }
        catch (Exception error) when (error is JsonException or IOException) { }   // unreadable: send them again
    }

    public SharedDeckLayout? Current { get { lock (_lock) return _layout; } }

    /// <summary>Why this isn't a set of deck keys, or null when it is.</summary>
    public static string? Problem(JsonElement deck) =>
        deck.ValueKind == JsonValueKind.Object
        && deck.TryGetProperty("profile", out var profile) && profile.ValueKind == JsonValueKind.Object
        && profile.TryGetProperty("keyCount", out var count) && count.ValueKind == JsonValueKind.Number
        && profile.TryGetProperty("pages", out var pages) && pages.ValueKind == JsonValueKind.Array && pages.GetArrayLength() > 0
            ? null
            : "That isn't a TitanDeck deck profile.";

    public SharedDeckLayout Share(JsonElement deck, string by, DateTimeOffset now)
    {
        var revision = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(deck.GetRawText())))[..16];
        var layout = new SharedDeckLayout(revision, now, by, deck.Clone());
        lock (_lock)
        {
            if (_path is not null)
            {
                File.WriteAllText(_path + ".tmp", JsonSerializer.Serialize(layout, Json));
                File.Move(_path + ".tmp", _path, overwrite: true);
            }
            _layout = layout;
        }
        return layout;
    }
}
