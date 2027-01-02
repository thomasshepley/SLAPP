using System.Text.Json.Serialization;

namespace TitanDeckHost.Core.Titan;

/// <summary>The ways a keypad line can get to the desk's own command line.</summary>
public enum DeskRoute
{
    /// The Host window types it on this PC (SendInput): the only way before Host 0.21, and the default.
    Typing,
    /// Titan's own keys pressed through its WebAPI (<see cref="TitanInputs"/>).
    TitanKeys,
    /// Titan's own keys pressed by sACN through its Triggers window (<see cref="TriggerKeys"/>).
    SacnKeys,
}

/// <summary>How a route's last self test went. Outcome is "worked", "missed" or "cantTell".</summary>
public sealed record RouteTestResult(string Outcome, int? Fixture, int? Milliseconds, string Message, DateTimeOffset At)
{
    public const string Worked = "worked";
    public const string Missed = "missed";
    public const string CantTell = "cantTell";
}

public static class DeskRoutes
{
    public static readonly IReadOnlyList<DeskRoute> All = [DeskRoute.Typing, DeskRoute.TitanKeys, DeskRoute.SacnKeys];

    /// <summary>The route's name in the API and in the settings file.</summary>
    public static string Id(DeskRoute route) => route switch
    {
        DeskRoute.TitanKeys => "titanKeys",
        DeskRoute.SacnKeys => "sacnKeys",
        _ => "typing",
    };

    public static DeskRoute? Parse(string? id) => All.Where(r => Id(r) == id).Select(r => (DeskRoute?)r).FirstOrDefault();

    /// <summary>In plain words, for the iPad and the Titan log.</summary>
    public static string Name(DeskRoute route) => route switch
    {
        DeskRoute.TitanKeys => "Titan's own keys",
        DeskRoute.SacnKeys => "sACN keys",
        _ => "Typing",
    };

    /// <summary>A key as it's printed on the desk ("@", "Thro").</summary>
    public static string KeyName(string key) =>
        TriggerKeys.Find(key)?.Label ?? (key.Length == 1 ? key : char.ToUpperInvariant(key[0]) + key[1..]);
}

/// <summary>
/// What's set up and proved on this PC (Data\deskroutes.json), and the rules
/// for changing it: a new route can only be chosen once its self test has
/// seen the desk's selection change, and stops being the chosen one when a
/// test says it no longer gets there. Pure, so it's tested.
/// </summary>
public sealed record DeskRouteState
{
    public string Chosen { get; init; } = DeskRoutes.Id(DeskRoute.Typing);
    /// <summary>Routes whose last telling self test worked.</summary>
    public IReadOnlyList<string> Proved { get; init; } = [];
    public IReadOnlyDictionary<string, RouteTestResult> Results { get; init; } = new Dictionary<string, RouteTestResult>();
    /// <summary>The sACN universe the triggers are on, and the priority sent.</summary>
    public int Universe { get; init; } = TriggerKeys.DefaultUniverse;
    public byte Priority { get; init; } = 100;
    /// <summary>Who the sACN comes from (E1.31 wants one id per source, kept).</summary>
    public Guid Source { get; init; } = Guid.NewGuid();
    /// <summary>Keys the user says Titan has a trigger for.</summary>
    public IReadOnlyList<string> Taught { get; init; } = [];

    [JsonIgnore]
    public DeskRoute Route => DeskRoutes.Parse(Chosen) ?? DeskRoute.Typing;

    /// <summary>Why a route can't be chosen, or null when it can.</summary>
    public string? CantChoose(DeskRoute route) =>
        route == DeskRoute.Typing || Proved.Contains(DeskRoutes.Id(route))
            ? null
            : $"{DeskRoutes.Name(route)} hasn't passed its test on this PC yet, so it can't be used. Run Find the best way in first.";

    public DeskRouteState Choose(DeskRoute route) => CantChoose(route) is null ? this with { Chosen = DeskRoutes.Id(route) } : this;

    /// <summary>A self test's result. "Can't tell" changes nothing that was known before.</summary>
    public DeskRouteState WithResult(DeskRoute route, RouteTestResult result)
    {
        var id = DeskRoutes.Id(route);
        var results = new Dictionary<string, RouteTestResult>(Results) { [id] = result };
        return result.Outcome switch
        {
            RouteTestResult.Worked => this with { Results = results, Proved = Proved.Append(id).Distinct().ToList() },
            RouteTestResult.Missed => this with
            {
                Results = results,
                Proved = Proved.Where(p => p != id).ToList(),
                Chosen = Chosen == id ? DeskRoutes.Id(DeskRoute.Typing) : Chosen,
            },
            _ => this with { Results = results },
        };
    }

    /// <summary>Another universe: Titan's triggers are for the old one, so they're to be taught and tested again.</summary>
    public DeskRouteState WithUniverse(int universe)
    {
        if (universe == Universe) return this;
        var id = DeskRoutes.Id(DeskRoute.SacnKeys);
        return this with
        {
            Universe = universe,
            Taught = [],
            Proved = Proved.Where(p => p != id).ToList(),
            Results = Results.Where(r => r.Key != id).ToDictionary(r => r.Key, r => r.Value),
            Chosen = Chosen == id ? DeskRoutes.Id(DeskRoute.Typing) : Chosen,
        };
    }

    public DeskRouteState WithTaught(string key, bool taught) => TriggerKeys.Find(key) is null ? this : this with
    {
        Taught = taught ? Taught.Append(key).Distinct().ToList() : Taught.Where(k => k != key).ToList(),
    };

    /// <summary>Why a route can't press these keys, or null when it can press every one.</summary>
    public string? CantCarry(DeskRoute route, IEnumerable<string> keys)
    {
        switch (route)
        {
            case DeskRoute.TitanKeys:
                return keys.FirstOrDefault(k => TitanInputs.Calls(k) is null) is { } unknown
                    ? $"Titan's own name for the {DeskRoutes.KeyName(unknown)} key isn't known" : null;
            case DeskRoute.SacnKeys:
                return keys.FirstOrDefault(k => TriggerKeys.Find(k) is null || !Taught.Contains(k)) is { } untaught
                    ? $"Titan hasn't been taught the {DeskRoutes.KeyName(untaught)} key" : null;
            default:
                return null;
        }
    }
}

/// <summary>Which way a request's keys go. Problem: they can't go at all.</summary>
public sealed record DeskRoutePick(DeskRoute Route, string? Why = null, string? Problem = null);

/// <summary>
/// Decides, before any key goes out, which way each request goes: the chosen
/// route, or typing for a line with a key that route can't press. Never
/// changes its mind afterwards: a line that failed part way isn't sent again
/// another way (it could be typed twice), and a long line the iPad sends in
/// pieces (a big group) goes the same way to the end, its Exit too.
/// </summary>
public sealed class DeskLineRouter
{
    /// <summary>The iPad sends a line's pieces straight after each other; past this, a new line has started.</summary>
    public static readonly TimeSpan PieceGap = TimeSpan.FromSeconds(10);

    private readonly object _gate = new();
    private DeskRoute? _open;
    private DateTimeOffset _openAt;

    public DeskRoutePick Pick(DeskRouteState state, IReadOnlyList<string> keys, DateTimeOffset now)
    {
        lock (_gate)
        {
            var finished = keys[^1] is "enter" or "exit";
            if (_open is { } open && now - _openAt < PieceGap)
            {
                _open = finished ? null : open;
                _openAt = now;
                return new DeskRoutePick(open, open == state.Route ? null : "the rest of a line that started this way",
                    state.CantCarry(open, keys) is { } cant ? cant + ", and the line had already started going that way." : null);
            }
            var route = state.Route;
            string? why = null;
            // The first piece of a longer line: whatever comes next has to be pressable too.
            var needed = finished ? keys : keys.Concat(TriggerKeys.All.Select(k => k.Key));
            if (state.CantCarry(route, needed) is { } problem)
            {
                why = $"{problem}, so this line is typed";
                route = DeskRoute.Typing;
            }
            _open = finished ? null : route;
            _openAt = now;
            return new DeskRoutePick(route, why);
        }
    }
}

/// <summary>
/// The self test's thinking: which fixture to select, and what the desk's
/// selection (CITP) says about whether the keys got there. Pure, so it's tested.
/// </summary>
public static class RouteTest
{
    /// <summary>How long the desk's selection is watched after the last key went out.</summary>
    public static readonly TimeSpan Watch = TimeSpan.FromSeconds(2);

    /// <summary>The line that selects a fixture: "1 0 1 enter".</summary>
    public static IReadOnlyList<string> Line(int fixture) =>
        fixture.ToString(System.Globalization.CultureInfo.InvariantCulture).Select(c => c.ToString()).Append("enter").ToList();

    /// <summary>
    /// A fixture whose arrival in the desk's selection means something: the
    /// one asked for (else the first patched) unless it's selected already,
    /// then the next that isn't. `avoid` is the last one tried when it never
    /// arrived, so a late one isn't taken for this route's work.
    /// </summary>
    public static (int? Fixture, string? Problem) Pick(int? wanted, IEnumerable<int> patched, IReadOnlyCollection<int> selected, int? avoid)
    {
        var patch = patched.Where(n => n > 0).Distinct().Order().ToList();
        if (wanted is { } asked && patch.Count > 0 && !patch.Contains(asked))
            return (null, $"Fixture {asked} isn't in the patch TitanDeck Host has from Titan. Pick one that is.");
        var candidates = (wanted is { } first ? patch.Where(n => n != first).Prepend(first) : patch).ToList();
        if (candidates.Count == 0) return (null, "TitanDeck Host doesn't have Titan's patch yet, so pick a fixture number for the test.");
        var free = candidates.Where(n => !selected.Contains(n)).ToList();
        if (free.Count == 0)
            return (null, $"Fixture {candidates[0]} is already selected on the desk, so selecting it wouldn't show anything. Clear the desk's selection, or pick another fixture.");
        return (free.FirstOrDefault(n => n != avoid, free[0]), null);
    }

    public static bool Arrived(IReadOnlyCollection<int> before, IReadOnlyCollection<int> now, int fixture) =>
        !before.Contains(fixture) && now.Contains(fixture);

    /// <summary>What it means that the fixture never arrived in time.</summary>
    /// <param name="guessed">Titan hasn't shared its fixture list, so the selection's numbers are Titan's ids and not fixture numbers.</param>
    public static (string Outcome, string Message) NotArrived(IReadOnlyCollection<int> before, IReadOnlyCollection<int> now, int fixture, bool guessed)
    {
        if (now.ToHashSet().SetEquals(before))
            return (RouteTestResult.Missed, $"The keys for fixture {fixture} went out, but the desk's selection didn't change.");
        if (guessed)
            return (RouteTestResult.CantTell, "The desk's selection changed, but Titan hasn't shared its fixture list, so which fixture it is can't be told.");
        var has = now.Count == 0 ? "nothing" : string.Join(", ", now.Take(8)) + (now.Count > 8 ? "..." : "");
        return (RouteTestResult.Missed, $"The desk's selection changed to {has}, not fixture {fixture}. A key may have been missed, or something was already typed on the desk.");
    }
}
