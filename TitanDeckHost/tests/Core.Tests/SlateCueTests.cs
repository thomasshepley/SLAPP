using System.Text.Json;
using TitanDeckHost.Core.Slate;
using TitanDeckHost.Core.Titan;
using Xunit;

namespace TitanDeckHost.Core.Tests;

/// <summary>
/// Slates as Titan cues, mostly the ways it could go wrong on a live desk.
/// <see cref="Replies"/> answers as Avolites' reference says Titan does; it
/// proves the Host's decisions, not that a real Titan behaves like this.
/// </summary>
public class SlateCueTests
{
    private static readonly DateTimeOffset T0 = new(2027, 1, 2, 14, 32, 0, TimeSpan.Zero);
    private static SlateEntry Entry(long id = 7, string slate = "112A", int take = 3) =>
        new(id, T0, SlateEntry.NewTake, slate, take, false, false, [], new() { [1] = Convert.ToBase64String(new byte[512]) });

    private sealed class Replies
    {
        public List<TitanHandle> Handles = [new(10, "PlaybackWindow", 0, 4, "Warm wash", true), new(11, "PlaybackWindow", 2, 30, "Blues", false),
                                            new(12, "Playbacks", 0, 0, "House", true)];
        public string Mode = "RecordCueModeFixture";
        public bool Numbers, StageRefused, RestoreFails, NoName, FireIgnored, NoReleases;
        public (int, string)? StoreAnswer;
        public bool StoreRecordsAnyway;
        public string? ModeWhenStored, HandlesAnswer;
        public readonly List<string> Calls = [];
        private int source;
        private string pending = "";
        private static readonly string[] Names = ["RecordCueModeFixture", "RecordCueModeProgrammer", "RecordCueModeStage"];

        public Task<(int, string)> Send(TitanCall call)
        {
            Calls.Add(Uri.UnescapeDataString(call.PathAndQuery));
            return Task.FromResult(Answer(call.PathAndQuery));
        }

        private (int, string) Answer(string path)
        {
            var query = path.Contains('?') ? path[(path.IndexOf('?') + 1)..].Split('&').Select(p => p.Split('=')).ToDictionary(p => p[0], p => Uri.UnescapeDataString(p[1])) : [];
            var name = path.Split('?')[0];
            if (name.StartsWith("/titan/handles")) return (200, HandlesAnswer ?? Json(name.EndsWith("PlaybackWindow") ? Handles.Where(h => h.Group == "PlaybackWindow") : Handles));
            if (name.EndsWith("/get/2/Playbacks/RecordMode")) return (200, Numbers ? Array.IndexOf(Names, Mode).ToString() : $"\"{Mode}\"");
            if (name.EndsWith("SetProperty/Enum"))
            {
                var to = int.TryParse(query["value"], out var n) ? Names[n] : query["value"];
                if (to.EndsWith("Stage") && StageRefused) return (500, "no");
                if (!to.EndsWith("Stage") && RestoreFails && ModeWhenStored is not null) return (200, "");
                Mode = to;
                return (200, "");
            }
            if (name.EndsWith("StoreCue"))
            {
                ModeWhenStored = Mode;
                if (StoreAnswer is null || StoreRecordsAnyway) Handles.Add(new(99, "PlaybackWindow", 1, int.Parse(query["index"]), "", false));
                return StoreAnswer ?? (200, "1");
            }
            if (name.EndsWith("SetSourceHandleFromHandle")) { source = int.Parse(query["handle_titanId"]); return NoName ? (500, "no") : (200, ""); }
            if (name.EndsWith("ActionScript/SetProperty")) { pending = query["value"]; return (200, ""); }
            if (name.EndsWith("SetLegend")) { Update(source, h => h with { Legend = pending }); return (200, ""); }
            if (name.EndsWith("FirePlaybackAtLevel")) { if (!FireIgnored) Update(int.Parse(query["handle_titanId"]), h => h with { Active = true }); return (200, ""); }
            if (name.EndsWith("ReleasePlayback")) { if (NoReleases) return (500, "no"); Update(int.Parse(query["handle_titanId"]), h => h with { Active = false }); return (200, ""); }
            return (200, "");
        }

        private void Update(int id, Func<TitanHandle, TitanHandle> change) => Handles = Handles.Select(h => h.TitanId == id ? change(h) : h).ToList();

        private static string Json(IEnumerable<TitanHandle> handles) => JsonSerializer.Serialize(handles.Select(h => new
        {
            handleLocation = new { group = h.Group, index = h.Index, page = h.Page }, titanId = h.TitanId, type = "playbackHandle", h.Active, h.Legend,
        }));

        public int Count(string what) => Calls.Count(c => c.Contains(what));
        public SlateCueRunner Runner => new(Send, _ => Task.CompletedTask);
        public Task<SlateCueResult> Save(Func<string?>? matches = null) => Runner.Save("2027-01-02", Entry(), matches ?? (() => null), T0);
    }

    private static SlateCue Cue(int titanId, string legend) => new("2027-01-02-" + titanId, "2027-01-02", titanId, "1", 1, false, false, T0, titanId, 0, 50, legend);

    [Fact]
    public async Task SavingRecordsByStageOnAButtonFreeOnEveryPageAndPutsTheModeBack()
    {
        var titan = new Replies();
        var result = await titan.Save();
        Assert.True(result.Ok, result.Message);
        Assert.Equal("RecordCueModeStage", titan.ModeWhenStored);
        Assert.Equal("RecordCueModeFixture", titan.Mode);
        Assert.Contains(titan.Calls, c => c.Contains("StoreCue?group=PlaybackWindow&index=31&updateOnly=false"));
        Assert.Equal((99, "SL 112A TK3 14:32", "2027-01-02-7"), (result.Cue!.TitanId, result.Cue.Legend, result.Cue.Id));
        Assert.Equal(["Warm wash", "Blues", "House", "SL 112A TK3 14:32"], titan.Handles.Select(h => h.Legend));
        Assert.Equal(0, titan.Count("FirePlayback"));   // saving never changes what's on stage
        Assert.Equal(0, titan.Count("Replace") + titan.Count("Delete") + titan.Count("ClearAll"));
    }

    [Fact]
    public async Task ARecordModeGivenAsANumberIsCheckedToo()
    {
        var titan = new Replies { Numbers = true, Mode = "RecordCueModeProgrammer" };
        Assert.True((await titan.Save()).Ok);
        Assert.Equal(("RecordCueModeStage", "RecordCueModeProgrammer"), (titan.ModeWhenStored, titan.Mode));
    }

    [Fact]
    public async Task NothingIsRecordedUnlessItsSafeTo()
    {
        foreach (var titan in new[]
                 {
                     new Replies { HandlesAnswer = "Service Unavailable" }, new Replies { StageRefused = true },
                     new Replies { HandlesAnswer = """[{"titanId":5,"Legend":"x","handleLocation":{"group":"PlaybackWindow"}}]""" },
                     new Replies { Mode = "" },
                 })
        {
            var result = await titan.Save();
            Assert.False(result.Ok);
            Assert.Null(result.Cue);
            Assert.Equal(0, titan.Count("StoreCue"));
        }
        var changed = new Replies();
        Assert.Equal("moved", (await changed.Save(() => "moved")).Message);
        Assert.Empty(changed.Calls);
    }

    [Fact]
    public async Task LightsMovingAtTheLastMomentStopItAndTheModeGoesBack()
    {
        var titan = new Replies();
        var asked = 0;
        var result = await titan.Save(() => ++asked == 1 ? null : "moved");
        Assert.Equal((false, "moved"), (result.Ok, result.Message));
        Assert.Equal(0, titan.Count("StoreCue"));
        Assert.Equal("RecordCueModeFixture", titan.Mode);
    }

    [Fact]
    public async Task ARefusalIsNeverTriedAgain()
    {
        var titan = new Replies { StoreAnswer = (500, "Playback already in use") };
        var result = await titan.Save();
        Assert.False(result.Ok);
        Assert.Contains("already in use", result.Message);
        Assert.Equal(1, titan.Count("StoreCue"));
        Assert.Equal("RecordCueModeFixture", titan.Mode);
        Assert.Equal(0, titan.Count("SetLegend"));
    }

    [Fact]
    public async Task ASlowTitansCueIsntTrusted()
    {
        var titan = new Replies { StoreAnswer = (SlateCueRunner.NoAnswer, "Titan's WebAPI isn't answering"), StoreRecordsAnyway = true };
        var result = await titan.Save();
        Assert.Equal((false, true), (result.Ok, result.Cue is null));
        Assert.Contains("delete it on the desk", result.Message);
        Assert.Equal(1, titan.Count("StoreCue"));
    }

    [Fact]
    public async Task ACueThatCouldntBeNamedIsntKeptAndNothingElseIsRenamed()
    {
        var titan = new Replies { NoName = true };
        var result = await titan.Save();
        Assert.Equal((false, true), (result.Ok, result.Cue is null));
        Assert.Contains("won't recall it", result.Message);
        Assert.Equal(0, titan.Count("Handles/SetLegend"));
    }

    [Fact]
    public async Task AModeThatWontGoBackIsSaidOutLoud()
    {
        var titan = new Replies { RestoreFails = true };
        Assert.Contains("may still be Record Stage", (await titan.Save()).Message);
    }

    [Fact]
    public async Task RecallFiresThatCueThenReleasesOnlyOtherSlates()
    {
        var titan = new Replies();
        var (a, b) = (Cue(20, "SL 1 TK1 09:00"), Cue(21, "SL 2 TK1 10:00"));
        titan.Handles.Add(new(20, "PlaybackWindow", 0, 50, a.Legend, true));
        titan.Handles.Add(new(21, "PlaybackWindow", 0, 51, b.Legend, false));
        Assert.True((await titan.Runner.Recall(b, [a, b])).Ok);
        Assert.Equal([10, 12, 21], titan.Handles.Where(h => h.Active).Select(h => h.TitanId));   // his own cues stay up
        Assert.True(titan.Calls.FindIndex(c => c.Contains("FirePlayback")) < titan.Calls.FindIndex(c => c.Contains("ReleasePlayback")), "no blackout in between");
    }

    [Fact]
    public async Task ASlateThatWontReleaseIsSaidOutLoud()
    {
        var titan = new Replies { NoReleases = true };
        var (a, b) = (Cue(20, "SL 1 TK1 09:00"), Cue(21, "SL 2 TK1 10:00"));
        titan.Handles.Add(new(20, "PlaybackWindow", 0, 50, a.Legend, true));
        titan.Handles.Add(new(21, "PlaybackWindow", 0, 51, b.Legend, false));
        Assert.Contains("adding up", (await titan.Runner.Recall(b, [a, b])).Message);
    }

    [Theory]
    [InlineData("Somebody's own cue")]   // recorded over, or another show
    [InlineData(null)]                   // deleted
    public async Task ACueThatIsntTheOneSavedIsNeverFiredOrReleased(string? legend)
    {
        var titan = new Replies();
        if (legend is not null) titan.Handles.Add(new(20, "PlaybackWindow", 0, 50, legend, true));
        var cue = Cue(20, "SL 1 TK1 09:00");
        Assert.False((await titan.Runner.Recall(cue, [cue])).Ok);
        Assert.False((await titan.Runner.Release(cue)).Ok);
        Assert.Equal(0, titan.Count("/script/"));
    }

    [Fact]
    public async Task ARecallThatDidntTakeLeavesTheOtherSlateUp()
    {
        var titan = new Replies { FireIgnored = true };
        var (a, b) = (Cue(20, "SL 1 TK1 09:00"), Cue(21, "SL 2 TK1 10:00"));
        titan.Handles.Add(new(20, "PlaybackWindow", 0, 50, a.Legend, true));
        titan.Handles.Add(new(21, "PlaybackWindow", 0, 51, b.Legend, false));
        Assert.False((await titan.Runner.Recall(b, [a, b])).Ok);
        Assert.Equal(0, titan.Count("ReleasePlayback"));
    }

    [Fact]
    public async Task ReleaseOnlyLetsGoOfACueThatsUp()
    {
        var titan = new Replies();
        var cue = Cue(20, "SL 1 TK1 09:00");
        titan.Handles.Add(new(20, "PlaybackWindow", 0, 50, cue.Legend, false));
        Assert.True((await titan.Runner.Release(cue)).Ok);
        Assert.Equal(0, titan.Count("ReleasePlayback"));
        Assert.True((await titan.Runner.Recall(cue, [cue])).Ok);
        Assert.True((await titan.Runner.Release(cue)).Ok);
        Assert.Equal(1, titan.Count("ReleasePlayback"));
    }
}
