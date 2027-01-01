using TitanDeckHost.Core.Titan;
using Xunit;

namespace TitanDeckHost.Core.Tests;

/// <summary>Two devices on one desk: nobody's level on somebody else's fixtures.</summary>
public class DeskSharingTests
{
    private static readonly TimeSpan Long = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan Short = TimeSpan.FromMilliseconds(50);
    private DateTimeOffset _now = DateTimeOffset.UtcNow;
    private DeskSelectionNow _desk = DeskSelectionNow.Unknown;
    private readonly DeskTypeQueue _queue;

    public DeskSharingTests() => _queue = new DeskTypeQueue(() => _now, () => _desk);

    private static string[] Keys(string line) => line.Split(' ');
    private Task<DeskTypeResult> Send(string device, string line, params int[] selected) =>
        _queue.Enqueue(Keys(line), Long, device: device, selected: selected.Length == 0 ? null : selected);

    private async Task<List<string>> Type(bool ok = true)
    {
        var jobs = await _queue.Next(Short, default);
        foreach (var job in jobs) _queue.Done(job.Id, ok, ok ? null : "Titan isn't in front", nothingTyped: !ok);
        return jobs.Select(j => string.Join(" ", j.Keys)).ToList();
    }

    private void Linked(DateTimeOffset at, params int[] fixtures) => _desk = new DeskSelectionNow(true, false, fixtures, at);

    [Fact]
    public async Task ALevelNamesItsFixturesWhenAnotherDeviceHasJustSelected()
    {
        _ = Send("iPad", "1 0 1 enter");
        _ = Send("Pi", "2 0 1 enter");
        var level = Send("iPad", "@ 5 0 enter", 101);
        _ = Send("Pi", "@ 8 0 enter");   // doesn't say: what it last selected
        Assert.Equal(["1 0 1 enter", "2 0 1 enter", "1 0 1 @ 5 0 enter", "2 0 1 @ 8 0 enter"], await Type());
        Assert.True((await level).Typed);
    }

    [Fact]
    public async Task OneDeviceOnItsOwnIsTypedAsItCame()
    {
        _ = Send("iPad", "1 0 1 enter");
        _ = Send("iPad", "@ 5 0 enter", 101);
        Assert.Equal(["1 0 1 enter", "@ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task OnceLinkedDecksHaveSeenTheOtherSelectionALevelIsForThat()
    {
        _ = Send("Pi", "1 0 1 enter");
        _ = Send("iPad", "2 0 1 enter");
        await Type();
        Linked(_now, 201);
        _now += TimeSpan.FromSeconds(2);
        _ = Send("Pi", "@ 5 0 enter");
        Assert.Equal(["@ 5 0 enter"], await Type());
        _ = Send("Pi", "@ 6 0 enter", 201);
        Assert.Equal(["@ 6 0 enter"], await Type());
    }

    [Fact]
    public async Task ADeckNotFollowingTheDeskStillGetsItsOwnFixtures()
    {
        _ = Send("iPad", "1 0 1 enter");
        _ = Send("Pi", "2 0 1 enter");
        await Type();
        Linked(_now.AddMilliseconds(100), 201);
        _now += TimeSpan.FromSeconds(20);
        _ = Send("iPad", "@ 5 0 enter", 101);
        Assert.Equal(["1 0 1 @ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task ADeskSelectionJustMadeAfterAnotherDevicesIsLeftAloneToo()
    {
        _ = Send("iPad", "1 0 1 enter");
        _ = Send("Pi", "2 0 1 enter");
        await Type();
        _now += TimeSpan.FromSeconds(5);
        Linked(_now, 105);
        var level = Send("iPad", "@ 5 0 enter", 101);
        Assert.Empty(await Type());
        Assert.False((await level).Typed);
        _ = Send("iPad", "@ 5 0 enter", 105);
        Assert.Equal(["@ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task ClearFromAnotherDeviceDoesntLoseTheLevel()
    {
        _ = Send("iPad", "1 0 1 enter");
        await Type();
        _queue.Cleared("Pi");
        _ = Send("iPad", "@ 5 0 enter", 101);
        Assert.Equal(["1 0 1 @ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task ASelectionJustMadeOnTheDeskIsLeftAlone()
    {
        _ = Send("iPad", "1 0 1 enter");
        await Type();
        _now += TimeSpan.FromSeconds(5);
        Linked(_now, 102);
        var level = Send("iPad", "@ 5 0 enter", 101);
        Assert.Empty(await Type());
        var result = await level;
        Assert.False(result.Typed);
        Assert.True(result.NothingTyped);
        // Later the deck is taken at its word (it may not be following the desk).
        _now += TimeSpan.FromSeconds(2);
        _ = Send("iPad", "@ 5 0 enter", 101);
        Assert.Equal(["@ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task AnEarlierLineComingBackLateIsntAChangeOnTheDesk()
    {
        _ = Send("iPad", "1 0 1 enter");
        _ = Send("iPad", "1 0 2 enter");
        await Type();
        Linked(_now + TimeSpan.FromMilliseconds(100), 101);
        _now += TimeSpan.FromMilliseconds(200);
        _ = Send("iPad", "@ 5 0 enter", 102);
        Assert.Equal(["@ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task NobodyTypesInTheMiddleOfALineSentInPieces()
    {
        _ = Send("iPad", "1 0 1 and");
        var other = Send("Pi", "2 0 1 @ 8 0 enter");
        Assert.Equal(["1 0 1 and"], await Type());
        _ = Send("iPad", "1 0 3 enter");
        Assert.Equal(["1 0 3 enter", "2 0 1 @ 8 0 enter"], await Type());
        Assert.True((await other).Typed);
        _ = Send("iPad", "@ 5 0 enter", 101, 103);
        Assert.Equal(["1 0 1 and 1 0 3 @ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task ALineNeverFinishedIsBackedOut()
    {
        _ = Send("iPad", "1 0 1 and");
        await Type();
        _now += TimeSpan.FromSeconds(1.5);
        _ = Send("Pi", "2 0 1 enter");
        Assert.Equal(["exit 2 0 1 enter"], await Type());
    }

    [Fact]
    public async Task LevelsFromTwoDevicesDontReplaceEachOther()
    {
        _ = Send("Pi", "@ 5 0 enter", 201);
        _ = Send("iPad", "@ 6 0 enter", 101);
        Assert.Equal(2, (await Type()).Count);
    }

    [Fact]
    public async Task AReplacedLevelSharesTheNewOnesAnswer()
    {
        var older = Send("iPad", "@ 5 0 enter", 101);
        var newer = Send("iPad", "@ 6 0 enter", 101);
        Assert.Equal(["@ 6 0 enter"], await Type(ok: false));
        Assert.False((await older).Typed);
        Assert.False((await newer).Typed);
    }

    [Fact]
    public async Task ARefusedSelectionDoesntCount()
    {
        _ = Send("iPad", "1 0 1 enter");
        await Type();
        _ = Send("Pi", "2 0 1 enter");
        await Type(ok: false);
        _ = Send("iPad", "@ 5 0 enter", 101);
        Assert.Equal(["@ 5 0 enter"], await Type());
    }

    [Fact]
    public async Task TheWindowIsntGivenMoreThanItCanTypeInTime()
    {
        foreach (var n in Enumerable.Range(1, 9)) _ = Send("iPad", $"1 0 {n} enter");
        Assert.Equal(4, (await Type()).Count);
        _now += TimeSpan.FromSeconds(1);
        Assert.Equal(4, (await Type()).Count);
        _now += TimeSpan.FromSeconds(1.5);
        Assert.Empty(await Type());   // refused by now, not typed late
    }

    [Fact]
    public void ReadsAndWritesFixtures()
    {
        Assert.Equal("1 thro 1 0 and 1 5 and 1 7 and 1 8", string.Join(" ", DeskKeys.Naming([18, 17, 15, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10])));
        Assert.True(DeskKeys.Selects(Keys("1 thro 3 and 7 @ 5 0 enter"), out var fixtures));
        Assert.True(fixtures!.SetEquals([1, 2, 3, 7]));
        Assert.True(DeskKeys.Selects(Keys("1 thro 3 not 2 enter"), out fixtures));
        Assert.Null(fixtures);
        Assert.False(DeskKeys.Selects(Keys("@ 5 0 enter"), out _));
        Assert.False(DeskKeys.Selects(Keys("enter"), out _));
    }
}
