namespace TitanDeckHost.Core.Titan;

/// <summary>The desk's own selection as last heard over CITP (only ever read here), and when it last changed.</summary>
public sealed record DeskSelectionNow(bool Linked, bool Guessed, IReadOnlyList<int> Fixtures, DateTimeOffset? At)
{
    public static readonly DeskSelectionNow Unknown = new(false, false, [], null);
}

/// <summary>
/// Two devices on one desk (Host 0.21.1). The desk has one selection and one
/// command line, so a level pressed on the iPad just as another device picked
/// other fixtures used to land on those. A level line now goes with the
/// fixtures it was meant for: named in front of it when another device has
/// just selected something else, and not typed at all when somebody has just
/// changed the selection on the desk itself. The device says which fixtures it
/// means (`Selected`); for one that doesn't, it's what it last selected, for as
/// long as it can't have seen the change. Not thread safe and no clock of its
/// own: <see cref="DeskTypeQueue"/> uses it inside its lock, in typing order.
/// </summary>
public sealed class DeskSharing
{
    /// <summary>How long a deck may still show its own selection after another's: read over CITP three times a second.</summary>
    public static readonly TimeSpan SeenBy = TimeSpan.FromSeconds(1);
    /// <summary>How long the desk may still be answering a line that was typed.</summary>
    public static readonly TimeSpan Settled = TimeSpan.FromSeconds(3);
    /// <summary>A change on the desk itself this recent may not have reached the deck.</summary>
    public static readonly TimeSpan JustChanged = TimeSpan.FromSeconds(1.5);

    /// <summary>A line that selected something: null fixtures when it can't be told what.</summary>
    public sealed class Selecting(string device, IReadOnlySet<int>? fixtures, DateTimeOffset at)
    {
        public string Device { get; } = device;
        public IReadOnlySet<int>? Fixtures { get; internal set; } = fixtures;
        public DateTimeOffset At { get; internal set; } = at;
    }

    private readonly List<Selecting> _lines = [];

    /// <summary>A level for a device's selection, as it should be typed now: the keys, or why not.</summary>
    /// <param name="wanted">The fixtures the device says it's for, when it says.</param>
    public (IReadOnlyList<string> Keys, string? Problem) Plan(string device, IReadOnlyList<string> keys,
        IReadOnlyList<int>? wanted, DeskSelectionNow desk, DateTimeOffset now)
    {
        if (keys.Count == 0 || keys[0] != "@") return (keys, null);
        var last = _lines.LastOrDefault();
        var says = wanted is { Count: > 0 };
        // Heard from the desk since the last line that selected something.
        var heard = desk is { Linked: true, Guessed: false, Fixtures.Count: > 0 } && (last is null || desk.At > last.At);
        if (says && heard)
        {
            if (desk.Fixtures.All(wanted!.Contains)) return (keys, null);
            if (now - desk.At < JustChanged
                // Not one of the lines typed just now, coming back late over CITP.
                && !_lines.Any(l => now - l.At < Settled && (l.Fixtures is null || l.Fixtures.IsSupersetOf(desk.Fixtures))))
                return (keys, "The selection on the desk has just changed, so the level wasn't typed on something else. Press it again if it's for what's selected now.");
        }
        if (last is null || last.Device == device) return (keys, null);
        // Linked, a device that doesn't say has seen the other selection by now, and means that.
        if (!says && desk.Linked && now - last.At > SeenBy) return (keys, null);
        // Titan's own ids can't be typed as fixture numbers.
        if (says && desk.Guessed && now - last.At > Settled) return (keys, null);
        var meant = says ? wanted!.ToHashSet() : _lines.LastOrDefault(l => l.Device == device)?.Fixtures;
        if (meant is null || meant.Count == 0 || last.Fixtures?.SetEquals(meant) == true) return (keys, null);
        var named = DeskKeys.Naming(meant).Concat(keys).ToList();
        return named.Count <= DeskKeys.MaxPerRequest
            ? (named, null)
            : (keys, "Another device has selected something else on the desk, so the level wasn't typed. Select your fixtures again.");
    }

    /// <summary>Whole keypad lines are about to be typed: what they select, if they do.</summary>
    public Selecting? Typing(string device, IReadOnlyList<string> keys, DateTimeOffset now) =>
        DeskKeys.Selects(keys, out var fixtures) ? Add(new Selecting(device, fixtures, now)) : null;

    /// <summary>A device's CLEAR: nothing is selected now.</summary>
    public void Cleared(string device, DateTimeOffset now) => Add(new Selecting(device, new HashSet<int>(), now));

    /// <summary>What became of a line that selects.</summary>
    public void Typed(Selecting line, bool typed, bool nothingTyped, DateTimeOffset now)
    {
        line.At = now;
        if (typed) return;
        if (nothingTyped) _lines.Remove(line);
        else line.Fixtures = null;
    }

    private Selecting Add(Selecting line)
    {
        _lines.Add(line);
        // The newest from each device, and any the desk may still be answering.
        _lines.RemoveAll(l => line.At - l.At > Settled && _lines.Last(other => other.Device == l.Device) != l);
        return line;
    }
}
