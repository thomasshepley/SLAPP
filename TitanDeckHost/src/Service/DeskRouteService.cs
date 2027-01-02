using System.Diagnostics;
using System.Text.Json;
using TitanDeckHost.Core.Api;
using TitanDeckHost.Core.Sacn;
using TitanDeckHost.Core.Titan;

namespace TitanDeckHost.Service;

/// <summary>What became of a line: typed whole or why not, and the way it went.</summary>
public sealed record DeskLineResult(bool Typed, string? Problem, DeskRoute Route, string? Why = null, bool NothingTyped = false);

/// <summary>
/// The ways a keypad line gets to the desk (Host 0.21): typed by the Host
/// window as always (the default), Titan's own keys through its WebAPI, or
/// Titan's own keys through its Triggers window by sACN. The two new ones
/// aren't proven on Titan 19, so neither can be chosen until the self test
/// has seen the desk's own selection (CITP, only ever read here) change
/// because of it on this PC. Which way a line goes is decided before any key
/// goes out, and a line that fails is reported, never sent again another way.
/// Kept in Data\deskroutes.json.
/// </summary>
public sealed class DeskRouteService
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web) { WriteIndented = true };
    /// <summary>How long a key is held for Titan's Learn: a clear press, not a flicker.</summary>
    private const int LearnHold = 20;
    /// <summary>A fixture whose test missed isn't used for the next one within this, in case it arrives late.</summary>
    private static readonly TimeSpan LateArrival = TimeSpan.FromSeconds(30);

    private readonly string _file;
    private readonly DeskTypeQueue _queue;
    private readonly TitanActions _actions;
    private readonly SacnKeySender _sacn;
    private readonly CitpService _citp;
    private readonly PatchReader _patch;
    private readonly DmxUniverses _heard;
    private readonly SacnListener _listener;
    private readonly TitanLog _log;
    private readonly ILogger<DeskRouteService> _logger;

    private readonly object _gate = new();
    private readonly DeskLineRouter _router = new();
    /// <summary>One line at a time on the new routes, and nothing else during a test.</summary>
    private readonly SemaphoreSlim _line = new(1, 1);
    private volatile bool _testing;
    private DeskRouteState _state;
    private (int Fixture, DateTimeOffset At)? _missed;

    public DeskRouteService(HostPaths paths, DeskTypeQueue queue, TitanActions actions, SacnKeySender sacn, CitpService citp,
                            PatchReader patch, DmxUniverses heard, SacnListener listener, TitanLog log, ILogger<DeskRouteService> logger)
    {
        _file = Path.Combine(paths.Data, "deskroutes.json");
        _queue = queue;
        _actions = actions;
        _sacn = sacn;
        _citp = citp;
        _patch = patch;
        _heard = heard;
        _listener = listener;
        _log = log;
        _logger = logger;
        _state = Read() ?? new DeskRouteState();
        if (!File.Exists(_file)) Keep(_state);   // the sACN source id stays the same from now on
        _heard.Ignore = _state.Source;   // our own key presses aren't lighting
        if (_state.Taught.Count > 0) _listener.Want(_state.Universe);   // to hear anything else on the triggers' universe
    }

    private DeskRouteState State
    {
        get { lock (_gate) return _state; }
    }

    public DeskRoutesDto Status()
    {
        var state = State;
        var routes = DeskRoutes.All.Select(route => new DeskRouteDto(DeskRoutes.Id(route), DeskRoutes.Name(route),
            state.CantChoose(route) is null, NotReady(route, state), state.Results.GetValueOrDefault(DeskRoutes.Id(route)))).ToList();
        var patch = _patch.Fixtures();
        return new DeskRoutesDto(state.Chosen, routes, state.Universe,
            TriggerKeys.All.Select(k => new TriggerKeyDto(k.Key, k.Label, k.Address, state.Taught.Contains(k.Key))).ToList(),
            patch.Count == 0 ? null : patch.Min(f => f.UserNumber), CantWatch());
    }

    // --- Lines from the deck ---

    /// <summary>A line from the iPad, by the chosen way. Same answer whichever way it goes.
    /// Only typing keeps two devices' lines apart (<see cref="DeskSharing"/>).</summary>
    /// <param name="device">Whose line it is.</param>
    /// <param name="selected">The fixtures a level on its own is for, when the device says.</param>
    public async Task<DeskLineResult> Send(IReadOnlyList<string> keys, string device, IReadOnlyList<int>? selected, CancellationToken cancel)
    {
        if (_testing)
            return new DeskLineResult(false, "TitanDeck Host is testing the ways in to the desk at the moment, so nothing was sent. Press it again when the test is done.", State.Route, NothingTyped: true);
        var state = State;
        var pick = _router.Pick(state, keys, DateTimeOffset.UtcNow);
        if (pick.Problem is { } problem) return new DeskLineResult(false, problem, pick.Route, NothingTyped: true);
        // Typing on its own is exactly as it was before there were other ways.
        if (state.Route == DeskRoute.Typing && pick.Route == DeskRoute.Typing)
            return await Carry(pick, keys, state, logAll: false, cancel, device, selected);
        if (!await _line.WaitAsync(DeskTypeQueue.TooOld, cancel))
            return new DeskLineResult(false, "The keys before these were still going out, so these weren't sent late.", pick.Route, NothingTyped: true);
        try
        {
            return await Carry(pick, keys, state, logAll: false, cancel, device, selected);
        }
        finally
        {
            _line.Release();
        }
    }

    private async Task<DeskLineResult> Carry(DeskRoutePick pick, IReadOnlyList<string> keys, DeskRouteState state, bool logAll, CancellationToken cancel,
        string device = "", IReadOnlyList<int>? selected = null)
    {
        if (Blocked(pick.Route, state) is { } blocked) return new DeskLineResult(false, blocked, pick.Route, pick.Why, NothingTyped: true);
        switch (pick.Route)
        {
            case DeskRoute.TitanKeys:
                var pressed = await _actions.PressKeys(keys, logAll, cancel);
                return new DeskLineResult(pressed.Typed, pressed.Problem, pick.Route, pick.Why);
            case DeskRoute.SacnKeys:
                var addresses = keys.Select(k => TriggerKeys.Find(k)!.Address).ToList();   // the router checked every key
                var problem = await _sacn.Press(state.Universe, state.Priority, state.Source, addresses);
                return new DeskLineResult(problem is null, problem, pick.Route, pick.Why);
            default:
                var typed = await _queue.Enqueue(keys, cancel: cancel, device: device, selected: selected);
                return new DeskLineResult(typed.Typed, typed.Problem, pick.Route, pick.Why, typed.NothingTyped);
        }
    }

    /// <summary>Why nothing can go this way at the moment, before a key is sent; null when it can.</summary>
    private string? Blocked(DeskRoute route, DeskRouteState state)
    {
        if (route == DeskRoute.Typing && !_queue.WindowListening)
            return "TitanDeck Host's window isn't running on the PC, so it can't type on the desk. Open TitanDeck Host there.";
        if (!WindowsProbe.IsTitanRunning()) return "Titan isn't running, so the keypad isn't typed on the PC.";
        return route == DeskRoute.SacnKeys ? UniverseProblem(state.Universe) : null;
    }

    private string? UniverseProblem(int universe) => TriggerKeys.UniverseProblem(universe,
        _patch.Fixtures().Select(f => f.Line), _heard.Known(DateTimeOffset.UtcNow));

    // --- Choosing and testing ---

    /// <summary>Uses a route from now on; why not when it hasn't been proved here.</summary>
    public string? Choose(DeskRoute route)
    {
        lock (_gate)
        {
            if (_state.CantChoose(route) is { } cant) return cant;
            Keep(_state.Choose(route));
        }
        Note("USE", $"{DeskRoutes.Name(route)} for the deck's keypad");
        return null;
    }

    private string? CantWatch()
    {
        var selection = _citp.Selection();
        if (!selection.Enabled) return "Follow selection via CITP is off in TitanDeck Host, so the desk's selection can't be watched. Switch it on in the Host window on the Titan PC.";
        return selection.Linked ? null : "Titan isn't connected to TitanDeck Host over CITP, so the desk's selection can't be watched.";
    }

    private static string? NotReady(DeskRoute route, DeskRouteState state) =>
        route == DeskRoute.SacnKeys && state.CantCarry(route, TriggerKeys.NeededToTest) is not null
            ? "Teach Titan the keys first (at least 0 to 9 and Enter)."
            : null;

    /// <summary>
    /// Sends "fixture Enter" one way and watches the desk's real selection for
    /// it. Null result: it couldn't be tried at all, and why.
    /// </summary>
    public async Task<string?> Test(DeskRoute route, int? wanted, CancellationToken cancel)
    {
        if (!await _line.WaitAsync(TimeSpan.FromSeconds(5), cancel)) return "Keys are still going to the desk. Try again in a moment.";
        _testing = true;
        try
        {
            var state = State;
            if (NotReady(route, state) is { } notReady) return notReady;
            if (Blocked(route, state) is { } blocked) return blocked;
            var name = DeskRoutes.Name(route);
            if (CantWatch() is { } blind)
            {
                // Nothing is sent: it couldn't be told whether it got there.
                Finish(route, new RouteTestResult(RouteTestResult.CantTell, null, null, blind + " Nothing was sent.", DateTimeOffset.UtcNow));
                return null;
            }
            var before = _citp.Selection().Fixtures;
            var avoid = _missed is { } late && DateTimeOffset.UtcNow - late.At < LateArrival ? late.Fixture : (int?)null;
            var (picked, problem) = RouteTest.Pick(wanted, _patch.Fixtures().Select(f => f.UserNumber), before, avoid);
            if (picked is not { } fixture) return problem;

            // Titan's WebAPI user has a selection of its own, which the keys may change instead of the desk's.
            var putBack = route == DeskRoute.TitanKeys ? await _actions.HoldSelection(cancel) : null;
            var watch = Stopwatch.StartNew();
            var sending = Carry(new DeskRoutePick(route), RouteTest.Line(fixture), state, logAll: true, CancellationToken.None);
            var seen = await Watch(before, fixture, sending, watch);
            var sent = await sending;
            RouteTestResult result;
            if (!sent.Typed)
            {
                result = new RouteTestResult(RouteTestResult.Missed, fixture, null, sent.Problem ?? "The keys didn't all go out.", DateTimeOffset.UtcNow);
            }
            else if (seen is { } took)
            {
                result = new RouteTestResult(RouteTestResult.Worked, fixture, took,
                    $"Fixture {fixture} was selected on the desk {took} ms after the keys started.", DateTimeOffset.UtcNow);
            }
            else
            {
                var now = _citp.Selection();
                var (outcome, message) = now.Linked
                    ? RouteTest.NotArrived(before, now.Fixtures, fixture, guessed: _citp.NumbersAreGuessed)
                    : (RouteTestResult.CantTell, "Titan's CITP link dropped during the test, so the desk's selection couldn't be watched.");
                result = new RouteTestResult(outcome, fixture, null, message, DateTimeOffset.UtcNow);
            }
            _missed = result.Outcome == RouteTestResult.Worked ? null : (fixture, DateTimeOffset.UtcNow);
            // Some of the number may be sitting on a command line: back it out the
            // same way, so the next line doesn't carry on from it.
            if (result.Outcome != RouteTestResult.Worked && state.CantCarry(route, ["exit"]) is null)
                await Carry(new DeskRoutePick(route), ["exit"], state, logAll: true, CancellationToken.None);
            if (putBack is not null) await putBack();
            Finish(route, result);
            _logger.LogInformation("Way in test, {Route}: {Outcome}. {Message}", name, result.Outcome, result.Message);
            return null;
        }
        finally
        {
            _testing = false;
            _line.Release();
        }
    }

    /// <summary>Milliseconds until the fixture joined the desk's selection, or null once it's had long enough.</summary>
    private async Task<int?> Watch(IReadOnlyList<int> before, int fixture, Task<DeskLineResult> sending, Stopwatch watch)
    {
        TimeSpan? sentAt = null;
        while (true)
        {
            if (RouteTest.Arrived(before, _citp.Selection().Fixtures, fixture)) return (int)watch.ElapsedMilliseconds;
            if (sending.IsCompleted)
            {
                if (!sending.IsCompletedSuccessfully || !sending.Result.Typed) return null;
                sentAt ??= watch.Elapsed;
                if (watch.Elapsed - sentAt > RouteTest.Watch) return null;
            }
            await Task.Delay(20);
        }
    }

    private void Finish(DeskRoute route, RouteTestResult result)
    {
        string? dropped = null;
        lock (_gate)
        {
            var was = _state.Chosen;
            var next = _state.WithResult(route, result);
            if (next.Chosen != was)
            {
                dropped = " The deck's keypad is back to Typing.";
                next = next.WithResult(route, result with { Message = result.Message + dropped });
            }
            Keep(next);
        }
        Note("TEST", $"{DeskRoutes.Name(route)}: {result.Message}{dropped}", flagged: result.Outcome != RouteTestResult.Worked);
    }

    // --- Teaching Titan's Triggers window ---

    public string? SetUniverse(int universe)
    {
        if (TriggerKeys.UniverseProblem(universe, _patch.Fixtures().Select(f => f.Line), _heard.Known(DateTimeOffset.UtcNow)) is { } problem)
            return problem;
        lock (_gate) Keep(_state.WithUniverse(universe));
        _listener.Want(universe);   // so anything else sending on it is heard before the keys are next used
        Note("TRIGGERS", $"key presses go on sACN universe {universe}");
        return null;
    }

    /// <summary>One key's address up and down once, for Titan's Learn. Only that address moves.</summary>
    public async Task<string?> SendForLearn(string key, CancellationToken cancel)
    {
        if (TriggerKeys.Find(key) is not { } trigger) return $"\"{key}\" isn't a key TitanDeck Host sends.";
        var state = State;
        if (UniverseProblem(state.Universe) is { } problem) return problem;
        if (!await _line.WaitAsync(DeskTypeQueue.TooOld, cancel)) return "Keys are still going to the desk. Try again in a moment.";
        try
        {
            var failed = await _sacn.Press(state.Universe, state.Priority, state.Source, [trigger.Address], LearnHold);
            Note("LEARN", $"{trigger.Label}: sACN universe {state.Universe}, address {trigger.Address}" + (failed is null ? "" : " - " + failed), failed is not null);
            return failed;
        }
        finally
        {
            _line.Release();
        }
    }

    public string? SetTaught(string key, bool taught)
    {
        if (TriggerKeys.Find(key) is null) return $"\"{key}\" isn't a key TitanDeck Host sends.";
        lock (_gate) Keep(_state.WithTaught(key, taught));
        return null;
    }

    // --- Keeping it ---

    private void Note(string method, string what, bool flagged = false) =>
        _log.Add("Desk keys", "Host", method, what, "", 200, 0, null, null, flagged, DateTimeOffset.Now);

    /// <summary>Call inside the gate.</summary>
    private void Keep(DeskRouteState state)
    {
        _state = state;
        try
        {
            File.WriteAllText(_file, JsonSerializer.Serialize(state, Json));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            _logger.LogWarning("Couldn't save {File}: {Error}", _file, error.Message);
        }
    }

    private DeskRouteState? Read()
    {
        try
        {
            return File.Exists(_file) ? JsonSerializer.Deserialize<DeskRouteState>(File.ReadAllText(_file), Json) : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException)
        {
            // Unreadable: typing, as before there was a choice.
            _logger.LogWarning("Couldn't read {File}: {Error}", _file, error.Message);
            return null;
        }
    }
}
