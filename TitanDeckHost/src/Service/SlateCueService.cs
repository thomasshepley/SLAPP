using System.Text.Json;
using TitanDeckHost.Core.Api;
using TitanDeckHost.Core.Slate;

namespace TitanDeckHost.Service;

/// <summary>
/// Slates as Titan cues: which lines of the Slate Book have been recorded on
/// Titan (Data\SlateBook\cues.json), and recording, recalling and releasing
/// them through <see cref="SlateCueRunner"/>. Recording and recalling are Test
/// mode only until they've been tried on a desk. The Slate Book itself stays
/// read only: nothing here runs unless someone asks for a cue by name.
/// </summary>
public sealed class SlateCueService(HostPaths paths, SlateService slate, TitanActions actions, HostModeStore mode,
                                    ILogger<SlateCueService> log)
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly object gate = new();
    private List<SlateCue>? cues;
    private string File => Path.Combine(paths.Data, "SlateBook", "cues.json");

    public async Task<SlateCuesDto> List()
    {
        var known = Known();
        var handles = known.Count == 0 ? [] : await actions.SlateHandles();
        return new SlateCuesDto(known.Select(c => Dto(c, SlateCueRecipes.State(c, handles))).Reverse().ToList(), !mode.IsShow,
            handles is null ? "Titan isn't answering, so these can't be checked or recalled." : null);
    }

    /// <summary>Records a line of today's book, or its newest with no id.</summary>
    public async Task<IResult> Save(SlateCueSaveRequest request)
    {
        if (mode.IsShow) return ShowMode();
        if (slate.Entry(request.Day, request.Id) is not { } line)
            return Results.NotFound(new { error = request.Id is null ? "Nothing logged today yet: press NEW SLATE or TAKE + first." : "No such line in the Slate Book." });
        var (day, entry) = line;
        var id = SlateCue.IdFor(day, entry.Id);
        var result = await actions.SlateCue(async runner =>
        {
            // Asked inside the queue, so pressing twice can't record it twice.
            if (Known().FirstOrDefault(c => c.Id == id) is { } saved)
            {
                var state = SlateCueRecipes.State(saved, await runner.Window());
                if (state is SlateCueState.Ready or SlateCueState.Live) return new SlateCueResult(true, $"Already saved as \"{saved.Legend}\".", [], saved);
                if (state == SlateCueState.Unknown) return new SlateCueResult(false, "Titan isn't answering. Nothing was recorded.", []);
            }
            var made = await runner.Save(day, entry, () => slate.WhyNotOnStage(entry), DateTimeOffset.Now, slate.SomethingMoving);
            if (made.Cue is { } cue) Change(list => { list.RemoveAll(c => c.Id == id); list.Add(cue); });
            return made;
        });
        return Answer(result);
    }

    public async Task<IResult> Recall(string id)
    {
        if (mode.IsShow) return ShowMode();
        return Known().FirstOrDefault(c => c.Id == id) is { } cue
            ? Answer(await actions.SlateCue(runner => runner.Recall(cue, Known()))) : NoSuchCue();
    }

    /// <summary>Works in Show mode too: a cue that's up must always have a way down.</summary>
    public async Task<IResult> Release(string id) => Known().FirstOrDefault(c => c.Id == id) is { } cue
        ? Answer(await actions.SlateCue(runner => runner.Release(cue))) : NoSuchCue();

    /// <summary>Takes it off TitanDeck's list. The cue on Titan is left alone.</summary>
    public IResult Forget(string id)
    {
        var gone = false;
        Change(list => gone = list.RemoveAll(c => c.Id == id) > 0);
        return gone ? Results.Ok(new SlateCueActionDto(true, "Off the list. The cue itself is still on Titan.", [], null)) : NoSuchCue();
    }

    private static IResult Answer(SlateCueResult result) => Results.Ok(new SlateCueActionDto(result.Ok, result.Message, result.Steps,
        result.Cue is { } cue ? Dto(cue, SlateCueState.Unknown) : null));

    private static IResult NoSuchCue() => Results.NotFound(new { error = "No such slate cue: it may have been taken off the list." });

    private static IResult ShowMode() => Results.Json(
        new { error = "Saving and recalling slates on Titan is Test mode only until it's been tried on a desk: switch TitanDeck Host to Test mode." },
        statusCode: StatusCodes.Status409Conflict);

    private static SlateCueDto Dto(SlateCue cue, SlateCueState state) => new(cue.Id, cue.Day, cue.EntryId, cue.Slate, cue.Take, cue.Night, cue.Fx,
        cue.Saved, cue.Legend, new TitanHandle(cue.TitanId, SlateCueRecipes.Group, cue.Page, cue.Index, cue.Legend, false).Place,
        state.ToString().ToLowerInvariant());

    private IReadOnlyList<SlateCue> Known()
    {
        lock (gate) return Loaded().ToList();
    }

    private void Change(Action<List<SlateCue>> change)
    {
        lock (gate)
        {
            change(Loaded());
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(File)!);
                var temp = File + ".tmp";
                System.IO.File.WriteAllText(temp, JsonSerializer.Serialize(cues, Json));
                System.IO.File.Move(temp, File, overwrite: true);
            }
            catch (Exception error)
            {
                log.LogWarning(error, "Couldn't save the list of slate cues");
            }
        }
    }

    private List<SlateCue> Loaded()
    {
        if (cues is not null) return cues;
        try
        {
            cues = System.IO.File.Exists(File) ? JsonSerializer.Deserialize<List<SlateCue>>(System.IO.File.ReadAllText(File), Json) : null;
        }
        catch (Exception error)
        {
            log.LogWarning(error, "Couldn't read the list of slate cues");
        }
        return cues ??= [];
    }
}
