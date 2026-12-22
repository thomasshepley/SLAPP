using System.Diagnostics;
using TitanDeckHost.Core.Titan;

namespace TitanDeckHost.Service;

/// <summary>
/// A keypad line pressed as Titan's own keys through its WebAPI (Host 0.21,
/// <see cref="TitanInputs"/>). Titan's WebAPI is its own user on Titan 19, so
/// whether these reach the desk is what the self test finds out: only used
/// once it has seen them get there. All or nothing as far as it can be: it
/// stops at the first key Titan refuses and says how far it got.
/// </summary>
public sealed partial class TitanActions
{
    /// <summary>Titan is on this PC and answers in milliseconds; past this it isn't going to.</summary>
    private static readonly TimeSpan KeyLimit = TimeSpan.FromSeconds(1);
    private static readonly TimeSpan AfterEnter = TimeSpan.FromMilliseconds(50);

    /// <param name="logAll">Every call in the Titan log (the self test), not just refused ones.</param>
    public async Task<DeskTypeResult> PressKeys(IReadOnlyList<string> keys, bool logAll, CancellationToken token)
    {
        // Every key known before any is pressed.
        var calls = keys.Select(TitanInputs.Calls).ToList();
        if (calls.Any(c => c is null)) return new DeskTypeResult(false, "Titan's own name for one of those keys isn't known, so nothing was sent.");
        if (!await one.WaitAsync(DeskTypeQueue.TooOld, token))
            return new DeskTypeResult(false, "TitanDeck Host was still busy with another Titan action, so the keys weren't sent late.");
        try
        {
            // From here the line is finished whether or not the iPad is still
            // listening: half a line on the desk is worse than either.
            var watch = Stopwatch.StartNew();
            var most = DeskTypeQueue.Patience(keys.Count) - DeskTypeQueue.TooOld - KeyLimit;
            for (var i = 0; i < keys.Count; i++)
            {
                if (watch.Elapsed > most) return Stopped(i, keys.Count, "Titan was taking too long over each key");
                foreach (var call in calls[i]!)
                {
                    var (status, body) = await Send(call, CancellationToken.None, KeyLimit, logAll);
                    if (status is >= 200 and < 300) continue;
                    // The key always comes back up, whatever Titan said about it going down.
                    if (call != calls[i]![^1]) await Send(calls[i]![^1], CancellationToken.None, KeyLimit, logAll);
                    return Stopped(i, keys.Count, Answer(status, body));
                }
                if (keys[i] == "enter") await Task.Delay(AfterEnter, CancellationToken.None);
            }
            return new DeskTypeResult(true, null);
        }
        finally
        {
            one.Release();
        }
    }

    private static DeskTypeResult Stopped(int done, int keys, string why) => new(false, done == 0
        ? $"Titan's WebAPI didn't take the keys ({why})."
        : $"Titan's WebAPI stopped taking keys after {done} of {keys} ({why}), so the line is only part typed.");

    /// <summary>
    /// Remembers the WebAPI user's selection for the self test: when the keys
    /// land in that user's menus and not the desk's, it's put back.
    /// </summary>
    public async Task<Func<Task>> HoldSelection(CancellationToken token)
    {
        await one.WaitAsync(token);
        IReadOnlyList<int>? before;
        try { before = await KeepSelection(token); }
        finally { one.Release(); }
        return async () =>
        {
            await one.WaitAsync(CancellationToken.None);
            try { await PutBackSelection(before); }
            finally { one.Release(); }
        };
    }
}
