using System.Diagnostics;
using System.Text;
using TitanDeckHost.Core.Api;
using TitanDeckHost.Core.Titan;

namespace TitanDeckHost.Service;

/// <summary>
/// TitanDeck's cue fade and Clear keys, done here on the Titan PC through
/// Titan's WebAPI (4430), so a better way of doing them only needs a Host
/// update. Each way (<see cref="TitanRecipes"/>) is tried in turn and checked
/// (the time read back from the cue, the desk's selection over CITP), and
/// every call is in the Titan log. One action at a time: the WebAPI user's
/// editor is shared.
/// </summary>
public sealed partial class TitanActions(TitanLog titanLog, CitpService citp)
{
    private const string Who = "Host - Titan actions";
    private static readonly HttpClient Titan = Core.Net.LocalHttp.Client(TimeSpan.FromSeconds(3));
    private readonly SemaphoreSlim one = new(1, 1);

    public async Task<TitanActionDto> CueFade(CueFadeRequest request, CancellationToken token)
    {
        await one.WaitAsync(token);
        try
        {
            return await RunCueFade(request.TitanId, request.FadeOut, request.Seconds, token);
        }
        finally
        {
            one.Release();
        }
    }

    public async Task<TitanActionDto> ClearSelection(CancellationToken token)
    {
        // Over CITP it never touches the WebAPI user's editor, so it doesn't
        // wait for a cue fade that's still being set (that can take seconds).
        if (ClearOverCitp() is { } cleared) return cleared;
        await one.WaitAsync(token);
        try
        {
            return await RunClear(token);
        }
        finally
        {
            one.Release();
        }
    }

    private async Task<TitanActionDto> RunCueFade(int titanId, bool fadeOut, double seconds, CancellationToken token)
    {
        var steps = new List<string>();
        var what = $"handle {titanId} fade {(fadeOut ? "out" : "in")} {TitanRecipes.Number(seconds)}s";
        var other = await Read(TitanRecipes.PlaybackHandles(), token) is { } handles ? TitanRecipes.OtherPlayback(handles, titanId) : null;
        steps.Add(other is null
            ? "No other playback to open in between, so a time read back can't be told from the editor holding it"
            : $"Reads go through playback {other} first, so they come from the cue and not the editor");
        if (!await Open(titanId, steps, token))
            return new TitanActionDto(false, $"Couldn't open cue 1 of handle {titanId} in Titan's editor: " + steps[^1], steps);
        steps.Add("Selected cues: " + (await Read(TitanRecipes.SelectedCues(), token) ?? "Titan didn't say"));
        var (current, currentSeconds) = await ReadFromCue(titanId, other, fadeOut, steps, token);
        var otherSeconds = fadeOut ? TitanRecipes.Seconds(await Read(TitanRecipes.ReadFade(false), token) ?? "") : null;
        steps.Add("The cue has " + (current ?? "nothing Titan could read"));
        if (other is not null && currentSeconds is { } now && Math.Abs(now - seconds) < 0.05)
            return new TitanActionDto(true, $"{what}: the cue already has it", steps);

        var single = await Read(TitanRecipes.IsSingleCue(titanId), token);
        steps.Add($"A single cue: {single ?? "Titan didn't say"}" + (TitanRecipes.SaysYes(single) ? "" : ", so the cue-time macro isn't tried"));
        var errors = new List<string>();
        foreach (var attempt in TitanRecipes.CueFadeAttempts(titanId, fadeOut, seconds, otherSeconds, current, TitanRecipes.SaysYes(single)))
        {
            if (!attempt.OpensCue && !await Open(titanId, steps, token)) break;
            var refused = await Run(attempt, steps, token);
            if (refused is not null)
            {
                errors.Add($"{attempt.Name}: {refused}");
                continue;
            }
            var editor = await ReadSeconds(fadeOut, token);
            var (_, onCue) = await ReadFromCue(titanId, other, fadeOut, steps, token);
            if (onCue is { } got && Math.Abs(got - seconds) < 0.05)
            {
                if (other is not null)
                    return new TitanActionDto(true, $"{what}: set with {attempt.Name}, checked on the cue", steps);
                return new TitanActionDto(true, $"{what}: set with {attempt.Name} (read back, but with no other playback to open in between it may only be Titan's editor: check the cue)", steps);
            }
            var why = editor is { } e && Math.Abs(e - seconds) < 0.05
                ? $"Titan's editor showed {TitanRecipes.Number(e)}s, but the cue still has {(onCue is null ? "a time Titan couldn't read" : TitanRecipes.Number(onCue.Value) + "s")}"
                : editor is null ? "taken, but the time couldn't be read back" : $"taken, but the time stayed {TitanRecipes.Number(editor.Value)}s";
            errors.Add($"{attempt.Name}: {why}");
            steps.Add($"{attempt.Name}: {why}");
        }
        return new TitanActionDto(false,
            $"{what} not set. Tried {string.Join(" | ", errors)}. The cue had {current ?? "nothing Titan could read"}.", steps);
    }

    /// <summary>
    /// The cue's time as Titan reads it once the editor has let go of the cue
    /// and opened another playback (when there is one) before opening the cue
    /// again: then it can't be the editor still holding what was just set.
    /// </summary>
    private async Task<(string? Text, double? Seconds)> ReadFromCue(int titanId, int? other, bool fadeOut, List<string> steps, CancellationToken token)
    {
        await Send(TitanRecipes.LetGo(), token);
        if (other is { } elsewhere)
        {
            await Open(elsewhere, steps, token);
            await Send(TitanRecipes.LetGo(), token);
        }
        await Open(titanId, steps, token);
        var text = await Read(TitanRecipes.ReadFade(fadeOut), token);
        return (text, text is null ? null : TitanRecipes.Seconds(text));
    }

    /// <summary>
    /// Tells Titan over CITP that nothing is selected; null with no link to
    /// send it on. Titan clears the desk's selection but doesn't send it back,
    /// so there's nothing to check it with: the Host's copy of the selection is
    /// cleared with it (CitpSession). No WebAPI clears after this: on Titan 19
    /// they don't reach the desk's selection, and they held up the keys pressed
    /// after CLEAR by seconds.
    /// </summary>
    private TitanActionDto? ClearOverCitp()
    {
        var before = citp.Selection();
        if (TitanRecipes.PlanClear(before.Linked) != TitanRecipes.ClearPlan.CitpClear || !citp.ClearDeskSelection()) return null;
        var had = before.Fixtures.Count == 0 ? "the Host knew of none selected" : $"{before.Fixtures.Count} were selected";
        return new TitanActionDto(true, $"Cleared over CITP ({had})", [$"CITP: told Titan nothing is selected ({had})"]);
    }

    private async Task<TitanActionDto> RunClear(CancellationToken token)
    {
        var steps = new List<string>();
        var errors = new List<string>();
        if (ClearOverCitp() is { } cleared) return cleared;
        steps.Add("CITP isn't linked, so the Host can't clear the desk's selection over CITP or check it");
        foreach (var attempt in TitanRecipes.ClearSelectionAttempts())
        {
            var refused = await Run(attempt, steps, token);
            if (refused is not null)
            {
                errors.Add($"{attempt.Name}: {refused}");
                continue;
            }
            if (!citp.Selection().Linked)
                return new TitanActionDto(true, $"Cleared with {attempt.Name} (CITP isn't linked, so the desk's selection couldn't be checked)", steps);
            if (await DeskCleared(token)) return new TitanActionDto(true, $"Cleared with {attempt.Name}, checked over CITP", steps);
            var left = citp.Selection().Fixtures.Count;
            errors.Add($"{attempt.Name}: taken, but the desk still has {left} selected");
            steps.Add($"{attempt.Name}: the desk still has {left} selected (CITP)");
        }
        return new TitanActionDto(false, "The desk's selection didn't clear. Tried " + string.Join(" | ", errors), steps);
    }

    /// <summary>
    /// The desk's selection (CITP) is empty, or goes empty within a second
    /// (Titan sends a new selection as it changes). Short, because the keys
    /// pressed after CLEAR wait for it.
    /// </summary>
    private async Task<bool> DeskCleared(CancellationToken token)
    {
        for (var wait = 0; wait < 10 && citp.Selection().Fixtures.Count > 0; wait++)
            await Task.Delay(100, token);
        return citp.Selection().Fixtures.Count == 0;
    }

    /// <summary>Opens the cue; false if selecting it failed.</summary>
    private async Task<bool> Open(int titanId, List<string> steps, CancellationToken token)
    {
        var calls = TitanRecipes.OpenCue(titanId);
        foreach (var call in calls)
        {
            var (status, body) = await Send(call, token);
            if (call == calls[^1] && status is < 200 or >= 300)
            {
                steps.Add($"{call.PathAndQuery}: {Answer(status, body)}");
                return false;
            }
        }
        return true;
    }

    /// <summary>Runs an attempt's calls; null when Titan took them all, else what it said.</summary>
    private async Task<string?> Run(TitanAttempt attempt, List<string> steps, CancellationToken token)
    {
        foreach (var call in attempt.Calls)
        {
            var (status, body) = await Send(call, token);
            if (status is < 200 or >= 300)
            {
                steps.Add($"{attempt.Name}: {Answer(status, body)}");
                return Answer(status, body);
            }
        }
        steps.Add($"{attempt.Name}: Titan took it");
        return null;
    }

    private async Task<string?> Read(TitanCall call, CancellationToken token)
    {
        var (status, body) = await Send(call, token);
        return status == 200 ? body : null;
    }

    private async Task<double?> ReadSeconds(bool fadeOut, CancellationToken token) =>
        await Read(TitanRecipes.ReadFade(fadeOut), token) is { } text ? TitanRecipes.Seconds(text) : null;

    /// <param name="limit">Shorter than the usual 3 s, for keys.</param>
    /// <param name="logFine">False leaves calls Titan took out of the Titan log (a keypad line is dozens).</param>
    private async Task<(int Status, string Body)> Send(TitanCall call, CancellationToken token, TimeSpan? limit = null, bool logFine = true)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        if (limit is { } most) timeout.CancelAfter(most);
        var watch = Stopwatch.StartNew();
        using var request = new HttpRequestMessage(new HttpMethod(call.Method), $"http://127.0.0.1:{TitanUiConfig.ApiPort}{call.PathAndQuery}");
        if (call.Body is not null) request.Content = new StringContent(call.Body, Encoding.UTF8, "application/json");
        var question = call.PathAndQuery.IndexOf('?');
        var path = question < 0 ? call.PathAndQuery : call.PathAndQuery[..question];
        var query = question < 0 ? "" : Uri.UnescapeDataString(call.PathAndQuery[(question + 1)..]);
        try
        {
            using var response = await Titan.SendAsync(request, timeout.Token);
            var bytes = await response.Content.ReadAsByteArrayAsync(timeout.Token);
            var status = (int)response.StatusCode;
            if (logFine || !response.IsSuccessStatusCode) titanLog.Add(Who, "Host", call.Method, path, query + (call.Body is null ? "" : " " + call.Body), status,
                (int)watch.ElapsedMilliseconds, DeskLink.AnswerNote(bytes, response.IsSuccessStatusCode), null,
                !response.IsSuccessStatusCode, DateTimeOffset.Now);
            return (status, Encoding.UTF8.GetString(bytes).Trim());
        }
        catch (Exception error) when (error is HttpRequestException or OperationCanceledException && !token.IsCancellationRequested)
        {
            titanLog.Add(Who, "Host", call.Method, path, query, 502, (int)watch.ElapsedMilliseconds,
                "Titan's WebAPI isn't answering on " + TitanUiConfig.ApiPort, null, true, DateTimeOffset.Now);
            return (502, "Titan's WebAPI isn't answering");
        }
    }

    private static string Answer(int status, string body) =>
        $"HTTP {status}" + (body.Length == 0 ? "" : ": " + (body.Length <= 200 ? body : body[..200] + "..."));
}
