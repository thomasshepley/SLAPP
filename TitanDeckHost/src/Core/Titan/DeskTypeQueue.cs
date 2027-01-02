using TitanDeckHost.Core.Api;

namespace TitanDeckHost.Core.Titan;

/// <summary>What became of keys a device asked to have typed. NothingTyped: refused before the
/// first key, so the line can be sent again as it is (Host 0.21.1).</summary>
public sealed record DeskTypeResult(bool Typed, string? Problem, bool NothingTyped = false);

/// <summary>
/// Keypad lines from the iPad, waiting for the Host window app to type them
/// (the service runs in session 0 and can't type on the desktop), and what
/// became of each (Host 0.19). The window app long-polls for jobs, types each
/// one whole and reports back, so the iPad is told what happened and never
/// just "sent": typed, or exactly why not. A line is all or nothing: one
/// that has waited over a couple of seconds is refused rather than typed
/// late (an Enter long after it was pressed would be a surprise), and so is
/// one the window never confirms. With two devices (Host 0.21.1), a level goes
/// with the fixtures it was meant for (<see cref="DeskSharing"/>), and nobody
/// else's keys go in the middle of a line sent in pieces. No real clock or
/// thread in here, so it's tested.
/// </summary>
/// <param name="desk">The desk's own selection over CITP.</param>
public sealed class DeskTypeQueue(Func<DateTimeOffset>? clock = null, Func<DeskSelectionNow>? desk = null)
{
    public static readonly TimeSpan TooOld = TimeSpan.FromSeconds(2);
    /// <summary>About how long the window takes over one key (hold, gap), for how long to wait on a line.</summary>
    public static readonly TimeSpan PerKey = TimeSpan.FromMilliseconds(90);

    /// <summary>About as many keys as the window is given at once. The rest keep
    /// waiting here, where they can still be refused: in the window's hands, a
    /// line far down the list was typed after its device had given up on it.</summary>
    public const int KeysAtOnce = 16;
    /// <summary>How long a line sent in pieces is kept for its device to send the next one.</summary>
    public static readonly TimeSpan NextPiece = TimeSpan.FromSeconds(1);

    private sealed record Waiting(DeskTypeJob Job, string Device, IReadOnlyList<int>? Selected, DateTimeOffset At,
        TaskCompletionSource<DeskTypeResult> Done)
    {
        /// <summary>Older levels this one replaced: answered with what became of it.</summary>
        public List<Waiting> Replaced { get; } = [];
        public DeskSharing.Selecting? Selecting { get; set; }

        public void Answer(DeskTypeResult result)
        {
            Done.TrySetResult(result);
            foreach (var older in Replaced) older.Answer(result);
        }
    }

    /// <summary>A line whose Enter hasn't come yet: the keys so far, and the piece typed last.</summary>
    private sealed record Unfinished(string Device, List<string> Keys, long Job, DateTimeOffset Since);

    private readonly Func<DateTimeOffset> _now = clock ?? (() => DateTimeOffset.UtcNow);
    private readonly object _gate = new();
    private readonly List<Waiting> _queued = [];
    private readonly Dictionary<long, Waiting> _typing = [];
    private readonly DeskSharing _sharing = new();
    private Unfinished? _unfinished;
    private TaskCompletionSource _arrived = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private long _nextId;
    private int _waiting;
    private DateTimeOffset _lastPoll = DateTimeOffset.MinValue;

    /// <summary>The window app is waiting for keys, or was a moment ago.</summary>
    public bool WindowListening
    {
        get { lock (_gate) return _waiting > 0 || _now() - _lastPoll < TimeSpan.FromSeconds(5); }
    }

    /// <summary>How long a line of this many keys is given to be typed and confirmed.</summary>
    public static TimeSpan Patience(int keys) => TooOld + PerKey * keys + TimeSpan.FromSeconds(2);

    /// <summary>Queues a line; the task ends when the window has typed it, refused it, or `patience` runs out.</summary>
    /// <param name="device">Whose line it is.</param>
    /// <param name="selected">The fixtures a level on its own is for, when the device says.</param>
    public async Task<DeskTypeResult> Enqueue(IReadOnlyList<string> keys, TimeSpan? patience = null, CancellationToken cancel = default,
        string device = "", IReadOnlyList<int>? selected = null)
    {
        Waiting waiting;
        lock (_gate)
        {
            waiting = new Waiting(new DeskTypeJob(++_nextId, keys.ToList()), device, selected, _now(),
                new TaskCompletionSource<DeskTypeResult>(TaskCreationOptions.RunContinuationsAsynchronously));
            _queued.Add(waiting);
            _arrived.TrySetResult();
        }
        try
        {
            return await waiting.Done.Task.WaitAsync(patience ?? Patience(keys.Count), cancel);
        }
        catch (Exception error) when (error is TimeoutException or OperationCanceledException)
        {
            lock (_gate)
            {
                // Still waiting to be picked up: take it back, so it can't be typed late.
                if (_queued.Remove(waiting))
                    return new DeskTypeResult(false, "TitanDeck Host's window didn't pick the keys up, so they weren't typed. Open TitanDeck Host on the PC.", NothingTyped: true);
                _typing.Remove(waiting.Job.Id);
                if (waiting.Selecting is { } line) _sharing.Typed(line, typed: false, nothingTyped: false, _now());
            }
            return new DeskTypeResult(false, "TitanDeck Host's window didn't confirm it typed the keys, so they may not all have been typed.");
        }
    }

    /// <summary>
    /// The next lines to be typed, in order (with only the newest of a device's
    /// back-to-back levels, as <see cref="DeskKeys.Coalesce"/>), or none
    /// after <paramref name="wait"/>. Lines that waited too long are refused here.
    /// </summary>
    public async Task<IReadOnlyList<DeskTypeJob>> Next(TimeSpan wait, CancellationToken cancel)
    {
        lock (_gate) _waiting++;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancel);
            timeout.CancelAfter(wait);
            while (true)
            {
                Task arrived;
                bool held;
                lock (_gate)
                {
                    var jobs = Take();
                    if (jobs.Count > 0) return jobs;
                    if (_arrived.Task.IsCompleted) _arrived = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    arrived = _arrived.Task;
                    held = _queued.Count > 0;
                }
                // Lines behind somebody's unfinished one: look again shortly, in case the rest of it never comes.
                if (held) await Task.WhenAny(arrived, Task.Delay(100, timeout.Token));
                else await arrived.WaitAsync(timeout.Token);
                timeout.Token.ThrowIfCancellationRequested();
            }
        }
        catch (OperationCanceledException)
        {
            return [];
        }
        finally
        {
            lock (_gate)
            {
                _waiting--;
                _lastPoll = _now();
            }
        }
    }

    /// <summary>The queued lines worth typing now. Call inside the gate.</summary>
    private List<DeskTypeJob> Take()
    {
        var now = _now();
        foreach (var late in _queued.Where(w => now - w.At > TooOld).ToList())
        {
            _queued.Remove(late);
            late.Answer(new DeskTypeResult(false, "The keys waited too long for TitanDeck Host's window, so they weren't typed late.", NothingTyped: true));
        }
        var jobs = new List<DeskTypeJob>();
        var handed = 0;
        while (handed < KeysAtOnce && NextUp(now, out var abandoned) is { } waiting)
        {
            var at = _queued.IndexOf(waiting);
            // A level with a newer one straight after it for the same fixtures: only the newer one is typed.
            while (at + 1 < _queued.Count && Replaces(_queued[at + 1], waiting))
            {
                var newer = _queued[at + 1];
                newer.Replaced.Add(waiting);
                _queued.RemoveAt(at);
                waiting = newer;
            }
            _queued.Remove(waiting);
            if (abandoned) _unfinished = null;
            var goesOn = _unfinished is not null;   // the next piece of its own line: not a line to plan
            var (keys, problem) = goesOn ? (waiting.Job.Keys, null)
                : _sharing.Plan(waiting.Device, waiting.Job.Keys, waiting.Selected, desk?.Invoke() ?? DeskSelectionNow.Unknown, now);
            // Somebody's line that never got its Enter: backed out first, so this one doesn't carry on from it.
            if (abandoned) keys = ["exit", .. keys];
            // More keys than it came with: only if they're in before its device gives up on it.
            if (problem is null && keys.Count > waiting.Job.Keys.Count
                && now + PerKey * (handed + keys.Count) > waiting.At + Patience(waiting.Job.Keys.Count))
                problem = "Another device has just used the desk's command line, and there wasn't time to type this after it. Press it again.";
            if (problem is not null)
            {
                waiting.Answer(new DeskTypeResult(false, problem, NothingTyped: true));
                continue;
            }
            List<string> line = goesOn ? [.. _unfinished!.Keys, .. keys] : [.. keys];
            if (line[^1] is "enter" or "exit")
            {
                waiting.Selecting = _sharing.Typing(waiting.Device, line, now);
                _unfinished = null;
            }
            else
            {
                _unfinished = new Unfinished(waiting.Device, line, waiting.Job.Id, now);
            }
            _typing[waiting.Job.Id] = waiting;
            jobs.Add(waiting.Job with { Keys = keys });
            handed += keys.Count;
        }
        return jobs;
    }

    /// <summary>
    /// The first line that can go now. While a device's line is unfinished
    /// that's only its own next piece; `abandoned` once none has come in time.
    /// </summary>
    private Waiting? NextUp(DateTimeOffset now, out bool abandoned)
    {
        abandoned = false;
        if (_unfinished is not { } line) return _queued.FirstOrDefault();
        if (_queued.FirstOrDefault(w => w.Device == line.Device) is { } next) return next;
        if (_typing.ContainsKey(line.Job) || now - line.Since < NextPiece) return null;
        abandoned = true;
        return _queued.FirstOrDefault();
    }

    private bool Replaces(Waiting newer, Waiting older) =>
        _unfinished is null && newer.Device == older.Device
        && DeskKeys.IsLevelOnly(older.Job.Keys) && DeskKeys.IsLevelOnly(newer.Job.Keys)
        && (older.Selected ?? []).ToHashSet().SetEquals(newer.Selected ?? []);

    /// <summary>A device's CLEAR has emptied the desk's selection.</summary>
    public void Cleared(string device)
    {
        lock (_gate) _sharing.Cleared(device, _now());
    }

    /// <summary>The window's report on a line it was given.</summary>
    /// <param name="nothingTyped">It was refused before the first key.</param>
    public void Done(long id, bool typed, string? problem, bool nothingTyped = false)
    {
        Waiting? waiting;
        nothingTyped = !typed && nothingTyped;
        lock (_gate)
        {
            if (!_typing.Remove(id, out waiting)) return;
            if (waiting.Selecting is { } line) _sharing.Typed(line, typed, nothingTyped, _now());
            if (_unfinished is { } open && open.Job == id)
            {
                var first = open.Keys.Count <= waiting.Job.Keys.Count + 1;
                _unfinished = nothingTyped && first ? null : open with { Since = _now() };
            }
        }
        waiting.Answer(new DeskTypeResult(typed, typed ? null : problem ?? "TitanDeck Host's window couldn't type the keys.", nothingTyped));
    }
}
