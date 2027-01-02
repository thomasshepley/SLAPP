using TitanDeckHost.Core.Slate;

namespace TitanDeckHost.Service;

/// <summary>
/// Slates as Titan cues (Host 0.23), in the same queue as the other actions.
/// Never cancelled half way: an iPad that's stopped waiting mustn't leave
/// Titan in the wrong record mode.
/// </summary>
public sealed partial class TitanActions
{
    public async Task<SlateCueResult> SlateCue(Func<SlateCueRunner, Task<SlateCueResult>> action)
    {
        await one.WaitAsync();
        try
        {
            return await action(new SlateCueRunner(call => Send(call, CancellationToken.None)));
        }
        finally
        {
            one.Release();
        }
    }

    /// <summary>The Playbacks window's handles (asked while the Slates tab is open, so left out of the log).</summary>
    public Task<IReadOnlyList<TitanHandle>?> SlateHandles() =>
        new SlateCueRunner(call => Send(call, CancellationToken.None, logFine: false)).Window();
}
