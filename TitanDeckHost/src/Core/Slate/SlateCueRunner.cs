using TitanDeckHost.Core.Titan;

namespace TitanDeckHost.Core.Slate;

/// <summary>How a slate cue action went; <c>Cue</c> is the one saved, when there is one.</summary>
public sealed record SlateCueResult(bool Ok, string Message, IReadOnlyList<string> Steps, SlateCue? Cue = null);

/// <summary>
/// Records, fires and releases slate cues, one call to Titan at a time and
/// each checked before the next. Anything that can't be checked stops it.
/// Nothing here replaces, deletes or edits a cue that was there already. The
/// calls to Titan come in as a function, so the awkward cases are tested.
/// </summary>
public sealed class SlateCueRunner(Func<TitanCall, Task<(int Status, string Body)>> send, Func<TimeSpan, Task>? wait = null)
{
    private readonly Func<TimeSpan, Task> wait = wait ?? Task.Delay;

    /// <param name="stageMatches">Null while the stage still looks like the line being saved, else why not.</param>
    public async Task<SlateCueResult> Save(string day, SlateEntry entry, Func<string?> stageMatches, DateTimeOffset now, Func<bool>? moving = null)
    {
        var steps = new List<string>();
        SlateCueResult Stop(string why) => new(false, why, steps);

        if (stageMatches() is { } moved) return Stop(moved);
        var before = await Everything();
        if (before is null) return Stop("Titan didn't list its playbacks, so there's no telling which buttons are free. Nothing was recorded.");
        if (SlateCueRecipes.FreeIndex(before) is not { } index)
            return Stop("Titan didn't say where its playbacks are, so there's no telling which buttons are free. Nothing was recorded.");
        steps.Add($"Button {index + 1} is free on every page of the Playbacks window");

        var mode = SlateCueRecipes.Mode(await Read(SlateCueRecipes.ReadRecordMode()));
        if (mode is null) return Stop("Titan didn't say which record mode it's in, so it couldn't be put back afterwards. Nothing was recorded.");
        var stored = false;
        var late = false;   // no answer in time: it may have been recorded after the mode went back
        string? storeProblem = null, restoreProblem;
        try
        {
            if (!await StageMode(mode, steps))
                storeProblem = "Titan wouldn't change to recording by stage. Nothing was recorded.";
            else if (stageMatches() is { } movedSince)   // right before recording, not just when the button was pressed
                storeProblem = movedSince;
            else
            {
                stored = true;
                var (status, body) = await send(SlateCueRecipes.Store(index));
                steps.Add($"StoreCue on button {index + 1}: HTTP {status} {Short(body)}");
                late = status == NoAnswer;
                if (!Took(status)) storeProblem = $"Titan didn't record it: {(body.Length == 0 ? $"HTTP {status}" : Short(body))}";
            }
        }
        finally
        {
            restoreProblem = await Restore(mode, steps);
        }
        string Also(string text) => restoreProblem is null ? text : $"{text} {restoreProblem}";
        if (!stored) return Stop(Also(storeProblem!));

        // Whatever Titan answered, what's on it now is what counts. It's never asked twice.
        IReadOnlyList<TitanHandle>? after = null;
        TitanHandle? made = null;
        for (var look = 0; look < (storeProblem is null || late ? 6 : 2) && made is null; look++)
        {
            if (look > 0) await wait(TimeSpan.FromMilliseconds(300));
            after = await Everything() ?? after;
            if (after is not null) made = SlateCueRecipes.Recorded(before, after, index);
        }
        if (late)
            return Stop(Also(made is null
                ? "Titan didn't answer in time, and no new cue has appeared. Look at the Playbacks window before trying again."
                : $"Titan was slow to answer, so the cue that's appeared at {made.Place} may not hold the whole look. TitanDeck won't use it: delete it on the desk, then save again."));
        if (made is null)
            return Stop(Also(storeProblem is not null
                ? storeProblem + " No new cue has appeared."
                : $"Titan took it, but there's no new cue on button {index + 1} of the Playbacks window. Look at Titan before trying again."));
        steps.Add($"New cue {made.TitanId} at {made.Place}");

        var legend = SlateCueRecipes.Legend(entry);
        foreach (var call in SlateCueRecipes.Label(made.TitanId, legend))
        {
            var (status, body) = await send(call);
            if (Took(status)) continue;
            steps.Add($"{call.PathAndQuery}: HTTP {status} {Short(body)}");
            break;   // never SetLegend after a source handle Titan refused
        }
        await send(SlateCueRecipes.ClearSourceHandles());
        after = await Everything();
        if (after?.FirstOrDefault(h => h.TitanId == made.TitanId && h.Group == SlateCueRecipes.Group)?.Legend.Trim() != legend)
            return Stop(Also($"Recorded at {made.Place}, but Titan didn't take its name, so TitanDeck can't be sure of finding it again and won't recall it. Fire or delete it on the desk."));

        var cue = new SlateCue(SlateCue.IdFor(day, entry.Id), day, entry.Id, entry.Slate, entry.Take, entry.Night, entry.Fx, now,
            made.TitanId, made.Page, made.Index, legend);
        var message = $"Saved as \"{legend}\" at {made.Place}.";
        if (stageMatches() is not null) message += " The lights changed while it was recording, so check it with Match after a recall.";
        if (moving?.Invoke() == true) message += " Something was moving (an effect, perhaps): the cue holds one moment of it.";
        var disturbed = SlateCueRecipes.Disturbed(before, after!);
        if (disturbed.Count > 0)
            message += $" Something else changed on Titan at the same moment: check {string.Join(", ", disturbed.Take(3).Select(h => $"\"{h.Legend}\" ({h.Place})"))}.";
        return new SlateCueResult(true, Also(message), steps, cue);
    }

    /// <summary>
    /// Fires a slate cue, then lets go of any other slate cue that's playing
    /// (or the two looks would add up). Nothing else on Titan is released.
    /// </summary>
    public async Task<SlateCueResult> Recall(SlateCue cue, IReadOnlyList<SlateCue> all)
    {
        var steps = new List<string>();
        if (Refused(cue, await Window()) is { } why) return new(false, why, steps);
        var (status, body) = await send(SlateCueRecipes.Fire(cue.TitanId));
        steps.Add($"Fired {cue.Legend}: HTTP {status} {Short(body)}");

        IReadOnlyList<TitanHandle>? now = null;
        for (var look = 0; look < 4; look++)
        {
            if (look > 0) await wait(TimeSpan.FromMilliseconds(250));
            now = await Window() ?? now;
            if (SlateCueRecipes.State(cue, now) == SlateCueState.Live) break;
        }
        if (SlateCueRecipes.State(cue, now) != SlateCueState.Live)
            return new(false, Took(status)
                ? $"Titan took it, but {cue.Legend} doesn't show as playing. Look at the desk. Nothing else was released."
                : $"Titan didn't fire it: {(body.Length == 0 ? $"HTTP {status}" : Short(body))}. Nothing else was released.", steps);

        var stuck = new List<string>();
        foreach (var other in all.Where(c => c.TitanId != cue.TitanId && SlateCueRecipes.State(c, now) == SlateCueState.Live))
        {
            var (released, answer) = await send(SlateCueRecipes.Release(other.TitanId));
            steps.Add($"Released {other.Legend}: HTTP {released} {Short(answer)}");
            if (!Took(released)) stuck.Add(other.Legend);
        }
        return new(true, $"{cue.Legend} is playing."
            + (stuck.Count == 0 ? "" : $" {string.Join(", ", stuck)} wouldn't release, so the two looks may be adding up."), steps, cue);
    }

    public async Task<SlateCueResult> Release(SlateCue cue)
    {
        var steps = new List<string>();
        var handles = await Window();
        if (Refused(cue, handles) is { } why) return new(false, why, steps);
        if (SlateCueRecipes.State(cue, handles) == SlateCueState.Ready) return new(true, $"{cue.Legend} wasn't playing.", steps, cue);
        var (status, body) = await send(SlateCueRecipes.Release(cue.TitanId));
        steps.Add($"Released {cue.Legend}: HTTP {status} {Short(body)}");
        return Took(status) ? new(true, $"Released {cue.Legend}.", steps, cue)
            : new(false, $"Titan didn't release it: {(body.Length == 0 ? $"HTTP {status}" : Short(body))}.", steps);
    }

    /// <summary>The Playbacks window's handles, or null when Titan doesn't list them.</summary>
    public async Task<IReadOnlyList<TitanHandle>?> Window() => SlateCueRecipes.Handles(await Read(SlateCueRecipes.WindowHandles()));

    private static string? Refused(SlateCue cue, IReadOnlyList<TitanHandle>? handles) => SlateCueRecipes.State(cue, handles) switch
    {
        SlateCueState.Unknown => "Titan didn't list its playbacks, so the cue couldn't be checked. Nothing was sent.",
        SlateCueState.Missing => $"{cue.Legend} isn't in the show Titan has open. Nothing was sent.",
        SlateCueState.Changed => $"Something else is where {cue.Legend} was, so it's been renamed or recorded over. Nothing was sent.",
        _ => null,
    };

    /// <summary>
    /// Every handle, from the whole list and the window's own together, so
    /// neither leaving something out makes a button look free. Null unless both answer.
    /// </summary>
    private async Task<IReadOnlyList<TitanHandle>?> Everything()
    {
        var all = SlateCueRecipes.Handles(await Read(SlateCueRecipes.AllHandles()));
        var window = all is null ? null : await Window();
        if (all is null || window is null) return null;
        // The window's list may leave its own group's name off.
        return all.Concat(window.Select(h => h.Group.Length == 0 ? h with { Group = SlateCueRecipes.Group } : h)).Distinct().ToList();
    }

    /// <summary>Record by stage, and Titan says so. A number for a mode only counts if it differs from by fixture's.</summary>
    private async Task<bool> StageMode(string was, List<string> steps)
    {
        string? fixture = null;
        if (SlateCueRecipes.IsNumber(was))
        {
            if (!Took((await send(SlateCueRecipes.SetFixtureMode())).Status)) return false;
            fixture = SlateCueRecipes.Mode(await Read(SlateCueRecipes.ReadRecordMode()));
            if (fixture is null) return false;
        }
        var (status, body) = await send(SlateCueRecipes.SetRecordMode(SlateCueRecipes.StageMode));
        var now = SlateCueRecipes.Mode(await Read(SlateCueRecipes.ReadRecordMode()));
        steps.Add($"Record mode {was}, asked for stage: HTTP {status} {Short(body)}, now {now ?? "unknown"}");
        if (!Took(status) || now is null) return false;
        return fixture is null ? SlateCueRecipes.IsStage(now) : SlateCueRecipes.IsNumber(now) && now != fixture;
    }

    /// <summary>Puts the record mode back, twice if need be; what to tell the person if it won't go.</summary>
    private async Task<string?> Restore(string mode, List<string> steps)
    {
        for (var attempt = 0; attempt < 2; attempt++)
        {
            await send(SlateCueRecipes.SetRecordMode(mode));
            if (SlateCueRecipes.Mode(await Read(SlateCueRecipes.ReadRecordMode())) == mode)
            {
                steps.Add($"Record mode back to {mode}");
                return null;
            }
        }
        steps.Add($"Record mode didn't go back to {mode}");
        return "Titan's record mode may still be Record Stage: check it in the Record menu before you record anything.";
    }

    private async Task<string?> Read(TitanCall call)
    {
        var (status, body) = await send(call);
        return status == 200 ? body : null;
    }

    /// <summary>What a call comes back as when Titan never answered it.</summary>
    public const int NoAnswer = 502;
    private static bool Took(int status) => status is >= 200 and < 300;
    private static string Short(string body) => body.Length <= 160 ? body : body[..160] + "...";
}
