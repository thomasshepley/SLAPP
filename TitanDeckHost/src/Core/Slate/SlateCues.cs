using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using TitanDeckHost.Core.Titan;

namespace TitanDeckHost.Core.Slate;

/// <summary>
/// A line of the Slate Book recorded as a cue on Titan. It's found again by
/// Titan's id AND the legend the Host gave it, so a cue that's been recorded
/// over, renamed, or belongs to another show is never fired as a slate.
/// </summary>
public sealed record SlateCue(string Id, string Day, long EntryId, string Slate, int Take, bool Night, bool Fx,
                              DateTimeOffset Saved, int TitanId, int Page, int Index, string Legend)
{
    public static string IdFor(string day, long entryId) => $"{day}-{entryId.ToString(CultureInfo.InvariantCulture)}";
}

/// <summary>One of Titan's handles, as far as the slate cues need to know it (page and index from 0).</summary>
public sealed record TitanHandle(int TitanId, string Group, int Page, int Index, string Legend, bool Active)
{
    /// <summary>"Playback window page 1, button 24", counting from 1 as the desk does.</summary>
    public string Place => $"{(Group == SlateCueRecipes.Group ? "Playback window" : Group)} page {Page + 1}, button {Index + 1}";
}

/// <summary>What Titan has done with a saved slate cue.</summary>
public enum SlateCueState
{
    /// On Titan, not playing.
    Ready,
    /// On Titan and playing.
    Live,
    /// No such handle on Titan (deleted, or another show).
    Missing,
    /// The handle is there under another legend: not the cue the Host recorded.
    Changed,
    /// Titan didn't say.
    Unknown,
}

/// <summary>
/// The Titan 19 calls and the decisions behind slates as Titan cues. Recorded
/// "by stage" (what's lit in Titan's output), because Titan's WebAPI is its
/// own user with its own, empty, programmer. Calls checked against Avolites'
/// 19.2 API reference and macro wiki, not yet on a desk. Pure, so it's tested.
/// </summary>
public static class SlateCueRecipes
{
    /// <summary>Titan's Playbacks workspace window: room for cues without touching any fader.</summary>
    public const string Group = "PlaybackWindow";
    public const string StageMode = "RecordCueModeStage";
    private const string FixtureMode = "RecordCueModeFixture";
    private const string ModeProperty = "Playbacks.RecordMode";

    public static TitanCall AllHandles() => new("GET", "/titan/handles");
    public static TitanCall WindowHandles() => new("GET", "/titan/handles/" + Group);

    public static TitanCall ReadRecordMode() => new("GET", "/titan/get/2/Playbacks/RecordMode");
    public static TitanCall SetRecordMode(string mode) =>
        TitanCall.Script("ActionScript/SetProperty/Enum", ("id", ModeProperty), ("value", mode));
    public static TitanCall SetFixtureMode() => SetRecordMode(FixtureMode);

    /// <summary>
    /// Records on a button of the page showing. Titan refuses a button that's
    /// in use ("already in use"); replacing is another call, which the Host never makes.
    /// </summary>
    public static TitanCall Store(int index) =>
        TitanCall.Script("Playbacks/StoreCue", ("group", Group), ("index", Number(index)), ("updateOnly", "false"));

    /// <summary>
    /// Names a cue, as Titan's macros do. The source handles are emptied
    /// first: SetLegend renames every one of them.
    /// </summary>
    public static IReadOnlyList<TitanCall> Label(int titanId, string legend) =>
    [
        TitanCall.Script("Handles/ClearSelection"),
        TitanCall.Script("Handles/SetSourceHandleFromHandle", ("handle_titanId", Number(titanId))),
        TitanCall.Script("ActionScript/SetProperty", ("id", "Handles.PendingLegend"), ("value", legend)),
        TitanCall.Script("Handles/SetLegend"),
    ];

    public static TitanCall ClearSourceHandles() => TitanCall.Script("Handles/ClearSelection");

    public static TitanCall Fire(int titanId) => TitanCall.Script("Playbacks/FirePlaybackAtLevel",
        ("handle_titanId", Number(titanId)), ("level_level", "1"), ("alwaysRefire", "false"));

    public static TitanCall Release(int titanId) => TitanCall.Script("Playbacks/ReleasePlayback",
        ("handle_titanId", Number(titanId)), ("fadeTime", "0"), ("useMasterReleaseTime", "true"));

    /// <summary>"SL 112A TK3 14:32": the time keeps two cues of one take, or of two shows, apart.</summary>
    public static string Legend(SlateEntry entry) =>
        $"SL {entry.Slate} TK{Number(entry.Take)} {entry.Time.ToString("HH:mm", CultureInfo.InvariantCulture)}";

    /// <summary>Titan's handles, or null when the answer isn't a list of them.</summary>
    public static IReadOnlyList<TitanHandle>? Handles(string? json)
    {
        if (json is null) return null;
        JsonArray? list;
        try { list = JsonNode.Parse(json) as JsonArray; }
        catch (JsonException) { return null; }
        if (list is null) return null;
        var handles = new List<TitanHandle>();
        foreach (var item in list)
        {
            if (item is not JsonObject handle) return null;
            // No id: an empty button perhaps. Kept as 0, so it still counts as used.
            var id = Int(Find(handle, "titanId")) ?? 0;
            var at = Find(handle, "handleLocation") as JsonObject;
            handles.Add(new TitanHandle(id, Text(at is null ? null : Find(at, "group")),
                Int(at is null ? null : Find(at, "page")) ?? -1, Int(at is null ? null : Find(at, "index")) ?? -1,
                Text(Find(handle, "legend")), Find(handle, "active") is JsonValue v && v.TryGetValue(out bool on) && on));
        }
        return handles;
    }

    /// <summary>
    /// The button after the last one used on ANY page of the window. StoreCue
    /// records on whichever page is showing, so a button free on every page
    /// can't land on a cue whatever page that is. Null when a handle in the
    /// window doesn't say where it is: then there's no telling what's free.
    /// </summary>
    public static int? FreeIndex(IEnumerable<TitanHandle> handles)
    {
        var inWindow = handles.Where(h => h.Group == Group).ToList();
        if (inWindow.Any(h => h.Index < 0)) return null;
        return inWindow.Count == 0 ? 0 : inWindow.Max(h => h.Index) + 1;
    }

    /// <summary>The cue that's new on that button, or null.</summary>
    public static TitanHandle? Recorded(IReadOnlyList<TitanHandle> before, IReadOnlyList<TitanHandle> after, int index)
    {
        var old = before.Select(h => h.TitanId).ToHashSet();
        var made = after.Where(h => h.Group == Group && h.Index == index && h.TitanId > 0 && !old.Contains(h.TitanId)).ToList();
        return made.Count == 1 ? made[0] : null;
    }

    /// <summary>
    /// Handles that were there before and are now gone, moved or renamed.
    /// Should always be none; said out loud if it isn't.
    /// </summary>
    public static IReadOnlyList<TitanHandle> Disturbed(IReadOnlyList<TitanHandle> before, IReadOnlyList<TitanHandle> after)
    {
        var now = after.ToLookup(h => (h.TitanId, h.Group, h.Page, h.Index));
        return before.Where(b => !now[(b.TitanId, b.Group, b.Page, b.Index)].Any(a => a.Legend == b.Legend)).ToList();
    }

    public static SlateCueState State(SlateCue cue, IReadOnlyList<TitanHandle>? handles)
    {
        if (handles is null) return SlateCueState.Unknown;
        var found = handles.Where(h => h.TitanId == cue.TitanId).ToList();
        if (found.Count == 0) return SlateCueState.Missing;
        var mine = found.Where(h => h.Legend.Trim() == cue.Legend).ToList();
        if (mine.Count == 0) return SlateCueState.Changed;
        return mine.Any(h => h.Active) ? SlateCueState.Live : SlateCueState.Ready;
    }

    /// <summary>The record mode as Titan reads it back: a name, or a number.</summary>
    public static string? Mode(string? answer)
    {
        var text = answer?.Trim().Trim('"');
        return string.IsNullOrEmpty(text) || text.Length > 60 || !text.All(char.IsLetterOrDigit) ? null : text;
    }

    public static bool IsStage(string mode) => mode.Contains("Stage", StringComparison.OrdinalIgnoreCase);
    public static bool IsNumber(string mode) => mode.All(char.IsAsciiDigit);

    private static JsonNode? Find(JsonObject obj, string key) =>
        obj.FirstOrDefault(p => p.Key.Equals(key, StringComparison.OrdinalIgnoreCase)).Value;
    private static int? Int(JsonNode? node) => node is JsonValue v && v.TryGetValue(out int n) ? n : null;
    private static string Text(JsonNode? node) => node is JsonValue v && v.TryGetValue(out string? s) ? s : "";
    private static string Number(int n) => n.ToString(CultureInfo.InvariantCulture);
}
