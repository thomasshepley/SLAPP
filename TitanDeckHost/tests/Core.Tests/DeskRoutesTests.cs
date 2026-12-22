using System.Text.Json;
using TitanDeckHost.Core.Titan;
using Xunit;

namespace TitanDeckHost.Core.Tests;

public class DeskRoutesTests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 22, 20, 0, 0, TimeSpan.Zero);
    private static RouteTestResult Result(string outcome) => new(outcome, 5, outcome == RouteTestResult.Worked ? 180 : null, "", T0);

    private static DeskRouteState Taught(params string[] keys) =>
        keys.Aggregate(new DeskRouteState(), (state, key) => state.WithTaught(key, true));

    private static DeskRouteState AllTaught => Taught(TriggerKeys.All.Select(k => k.Key).ToArray());

    [Fact]
    public void TypingIsUsedUntilAnotherWayHasWorkedHere()
    {
        var state = new DeskRouteState();
        Assert.Equal(DeskRoute.Typing, state.Route);
        Assert.Null(state.CantChoose(DeskRoute.Typing));
        Assert.Contains("hasn't passed", state.CantChoose(DeskRoute.TitanKeys));
        Assert.Equal(DeskRoute.Typing, state.Choose(DeskRoute.TitanKeys).Route);

        state = state.WithResult(DeskRoute.TitanKeys, Result(RouteTestResult.Worked));
        Assert.Equal(DeskRoute.Typing, state.Route);   // passing doesn't choose it
        state = state.Choose(DeskRoute.TitanKeys);
        Assert.Equal(DeskRoute.TitanKeys, state.Route);
        Assert.NotNull(state.CantChoose(DeskRoute.SacnKeys));   // each proves itself
    }

    [Fact]
    public void AWayThatStopsWorkingIsDroppedButOneThatCantBeToldIsKept()
    {
        var state = new DeskRouteState().WithResult(DeskRoute.TitanKeys, Result(RouteTestResult.Worked)).Choose(DeskRoute.TitanKeys);
        var unsure = state.WithResult(DeskRoute.TitanKeys, Result(RouteTestResult.CantTell));
        Assert.Equal(DeskRoute.TitanKeys, unsure.Route);
        Assert.Equal(RouteTestResult.CantTell, unsure.Results["titanKeys"].Outcome);
        var missed = state.WithResult(DeskRoute.TitanKeys, Result(RouteTestResult.Missed));
        Assert.Equal(DeskRoute.Typing, missed.Route);
        Assert.NotNull(missed.CantChoose(DeskRoute.TitanKeys));
        // Another way missing changes nothing about the one in use.
        Assert.Equal(DeskRoute.TitanKeys, state.WithResult(DeskRoute.SacnKeys, Result(RouteTestResult.Missed)).Route);
    }

    [Fact]
    public void AnotherUniverseHasToBeTaughtAndTestedAgain()
    {
        var state = AllTaught.WithResult(DeskRoute.SacnKeys, Result(RouteTestResult.Worked)).Choose(DeskRoute.SacnKeys);
        Assert.Same(state, state.WithUniverse(TriggerKeys.DefaultUniverse));
        var moved = state.WithUniverse(62000);
        Assert.Equal(DeskRoute.Typing, moved.Route);
        Assert.Empty(moved.Taught);
        Assert.NotNull(moved.CantChoose(DeskRoute.SacnKeys));
        Assert.False(moved.Results.ContainsKey("sacnKeys"));
        Assert.Equal(state.Source, moved.Source);
    }

    [Fact]
    public void ItComesBackFromTheSettingsFileAsItWas()
    {
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        var state = Taught("1", "enter").WithResult(DeskRoute.SacnKeys, Result(RouteTestResult.Worked)).Choose(DeskRoute.SacnKeys);
        var back = JsonSerializer.Deserialize<DeskRouteState>(JsonSerializer.Serialize(state, options), options)!;
        Assert.Equal(DeskRoute.SacnKeys, back.Route);
        Assert.Equal(state.Source, back.Source);
        Assert.Equal(["1", "enter"], back.Taught);
        Assert.Null(back.CantChoose(DeskRoute.SacnKeys));
        Assert.Equal(180, back.Results["sacnKeys"].Milliseconds);
        Assert.Equal(100, back.Priority);
    }

    [Fact]
    public void ALineGoesWholeByOneWay()
    {
        var state = new DeskRouteState().WithResult(DeskRoute.TitanKeys, Result(RouteTestResult.Worked)).Choose(DeskRoute.TitanKeys);
        var router = new DeskLineRouter();
        Assert.Equal(DeskRoute.TitanKeys, router.Pick(state, ["1", "thro", "9", "@", "5", "0", "enter"], T0).Route);
        // A key it can't press sends the whole line the old way, decided before anything goes out.
        var and = router.Pick(state, ["1", "and", "9", "enter"], T0);
        Assert.Equal(DeskRoute.Typing, and.Route);
        Assert.Null(and.Problem);
        Assert.Contains("And key isn't known", and.Why);
        Assert.Equal(DeskRoute.TitanKeys, router.Pick(state, ["1", "enter"], T0).Route);
    }

    [Fact]
    public void ThePiecesOfALongLineAllGoTheSameWay()
    {
        var state = new DeskRouteState().WithResult(DeskRoute.TitanKeys, Result(RouteTestResult.Worked)).Choose(DeskRoute.TitanKeys);
        var router = new DeskLineRouter();
        // The first piece could be pressed, but the next might not be: typed, and so is the rest.
        Assert.Equal(DeskRoute.Typing, router.Pick(state, ["1", "0"], T0).Route);
        Assert.Equal(DeskRoute.Typing, router.Pick(state, ["2", "enter"], T0.AddSeconds(1)).Route);
        Assert.Equal(DeskRoute.TitanKeys, router.Pick(state, ["2", "enter"], T0.AddSeconds(2)).Route);
        // Exit backs out a piece the way it went.
        Assert.Equal(DeskRoute.Typing, router.Pick(state, ["1", "0"], T0.AddSeconds(3)).Route);
        Assert.Equal(DeskRoute.Typing, router.Pick(state, ["exit"], T0.AddSeconds(4)).Route);
        Assert.Equal(DeskRoute.TitanKeys, router.Pick(state, ["exit"], T0.AddSeconds(5)).Route);
        // A line left unfinished long ago isn't this one.
        Assert.Equal(DeskRoute.Typing, router.Pick(state, ["1"], T0.AddSeconds(6)).Route);
        Assert.Equal(DeskRoute.TitanKeys, router.Pick(state, ["2", "enter"], T0.AddSeconds(30)).Route);

        var sacn = AllTaught.WithResult(DeskRoute.SacnKeys, Result(RouteTestResult.Worked)).Choose(DeskRoute.SacnKeys);
        router = new DeskLineRouter();
        Assert.Equal(DeskRoute.SacnKeys, router.Pick(sacn, ["1", "and"], T0).Route);
        // Part way along, a key it can't press is refused, never sent another way.
        var stuck = router.Pick(sacn, ["2", "not", "enter"], T0);
        Assert.Equal(DeskRoute.SacnKeys, stuck.Route);
        Assert.NotNull(stuck.Problem);
    }

    [Fact]
    public void AKeyTitanHasntBeenTaughtIsNeverSentAsSacn()
    {
        var state = Taught([.. TriggerKeys.NeededToTest]).WithResult(DeskRoute.SacnKeys, Result(RouteTestResult.Worked)).Choose(DeskRoute.SacnKeys);
        var router = new DeskLineRouter();
        Assert.Equal(DeskRoute.SacnKeys, router.Pick(state, ["1", "0", "enter"], T0).Route);
        // Without the @, "101 @ 50" would be fixture 10150.
        var level = router.Pick(state, ["1", "0", "1", "@", "5", "0", "enter"], T0);
        Assert.Equal(DeskRoute.Typing, level.Route);
        Assert.Contains("hasn't been taught the @ key", level.Why);
    }

    [Fact]
    public void TheTestSelectsAFixtureThatIsntSelected()
    {
        Assert.Equal((5, null), RouteTest.Pick(null, [7, 5, 6], [], null));   // the first in the patch
        Assert.Equal((7, null), RouteTest.Pick(7, [5, 6, 7], [], null));
        Assert.Equal((5, null), RouteTest.Pick(7, [5, 6, 7], [7], null));     // already selected: another one
        Assert.Equal((6, null), RouteTest.Pick(7, [5, 6, 7], [7], 5));        // and not one that may still turn up late
        Assert.Equal((5, null), RouteTest.Pick(5, [5], [], 5));               // unless it's all there is
        Assert.Contains("already selected", RouteTest.Pick(5, [5], [5], null).Problem);
        Assert.Contains("isn't in the patch", RouteTest.Pick(9, [5], [], null).Problem);
        Assert.Contains("pick a fixture", RouteTest.Pick(null, [], [], null).Problem);
        Assert.Equal((9, null), RouteTest.Pick(9, [], [], null));             // no patch to check it against
        Assert.Equal(["1", "0", "1", "enter"], RouteTest.Line(101));
    }

    [Fact]
    public void OnlyAChangeOnTheDeskCounts()
    {
        Assert.True(RouteTest.Arrived([1], [5], 5));
        Assert.True(RouteTest.Arrived([1], [1, 5], 5));    // added to what was selected
        Assert.False(RouteTest.Arrived([5], [5], 5));      // it was there all along
        Assert.False(RouteTest.Arrived([1], [15], 5));
        Assert.Equal(RouteTestResult.Missed, RouteTest.NotArrived([1, 2], [2, 1], 5, false).Outcome);
        var wrong = RouteTest.NotArrived([1], [55], 5, false);
        Assert.Equal(RouteTestResult.Missed, wrong.Outcome);
        Assert.Contains("changed to 55, not fixture 5", wrong.Message);
        Assert.Equal(RouteTestResult.CantTell, RouteTest.NotArrived([1], [1903], 5, guessed: true).Outcome);
    }

    [Fact]
    public void RoutesHaveSteadyNames()
    {
        foreach (var route in DeskRoutes.All) Assert.Equal(route, DeskRoutes.Parse(DeskRoutes.Id(route)));
        Assert.Null(DeskRoutes.Parse("rdp"));
        Assert.Null(DeskRoutes.Parse(null));
        Assert.Equal(["typing", "titanKeys", "sacnKeys"], DeskRoutes.All.Select(DeskRoutes.Id));   // in the settings file and the iPad's API
    }
}

public class TitanInputsTests
{
    [Fact]
    public void KeysArePressedAndLetGoByTitansOwnNames()
    {
        Assert.Equal(
        [
            "/titan/script/2/Menu/InjectInput?type=OnButtonDown&id=NumericKeys.7&group=NoGroup&index=7",
            "/titan/script/2/Menu/InjectInput?type=OnButtonUp&id=NumericKeys.7&group=NoGroup&index=7",
        ], TitanInputs.Calls("7")!.Select(c => c.PathAndQuery));
        Assert.Contains("id=KeypadAt.0&group=NoGroup&index=0", TitanInputs.Calls("@")![0].PathAndQuery);
        Assert.Contains("id=KeypadThrough.0&", TitanInputs.Calls("thro")![0].PathAndQuery);
        Assert.Contains("id=KeypadEnter.0&", TitanInputs.Calls("enter")![0].PathAndQuery);
        Assert.Equal("/titan/script/2/Menu/ExitRootOrLatched", Assert.Single(TitanInputs.Calls("exit")!).PathAndQuery);
    }

    [Fact]
    public void OnlyKeysTitansNameIsKnownForAndNeverClear()
    {
        foreach (var key in new[] { "and", "not", ".", "backspace", "clear", "Clear.0", "" }) Assert.Null(TitanInputs.Calls(key));
        foreach (var key in TitanInputs.Known.Keys) Assert.True(DeskKeys.All.ContainsKey(key), key);
        var every = DeskKeys.All.Keys.Select(TitanInputs.Calls).OfType<IReadOnlyList<TitanCall>>().SelectMany(c => c).ToList();
        Assert.DoesNotContain(every, c => c.PathAndQuery.Contains("Clear", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(every, c => c.PathAndQuery.Contains("Panel") || c.PathAndQuery.Contains("Patch"));   // never recorded in a macro
    }
}

public class TriggerKeysTests
{
    [Fact]
    public void EveryKeyHasItsOwnFixedAddress()
    {
        Assert.Equal(TriggerKeys.All.Count, TriggerKeys.All.Select(k => k.Address).Distinct().Count());
        Assert.All(TriggerKeys.All, k => Assert.InRange(k.Address, 1, 512));
        Assert.All(TriggerKeys.All, k => Assert.True(DeskKeys.All.ContainsKey(k.Key), k.Key));
        // Desks out there have been taught these: they can never change.
        Assert.Equal("1=1 2=2 3=3 4=4 5=5 6=6 7=7 8=8 9=9 0=10 @=11 thro=12 and=13 enter=14 exit=15",
            string.Join(" ", TriggerKeys.All.Select(k => $"{k.Key}={k.Address}")));
        Assert.Null(TriggerKeys.Find("clear"));
    }

    [Fact]
    public void OnlyAnSacnUniverseNothingElseUses()
    {
        Assert.Null(TriggerKeys.UniverseProblem(TriggerKeys.DefaultUniverse, [1, 2, 17], [1, 2, 17]));
        Assert.NotNull(TriggerKeys.UniverseProblem(0, [], []));
        Assert.NotNull(TriggerKeys.UniverseProblem(64000, [], []));
        Assert.Null(TriggerKeys.UniverseProblem(63999, [], []));
        Assert.Contains("patched on universe 17", TriggerKeys.UniverseProblem(17, [1, 17], []));
        Assert.Contains("sending sACN universe 40", TriggerKeys.UniverseProblem(40, [1], [40]));
    }
}
