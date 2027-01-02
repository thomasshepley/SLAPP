using System.Text.Json;
using TitanDeckHost.Core.Deck;

public class SharedDeckTests
{
    private static readonly DateTimeOffset Now = new(2027, 1, 1, 12, 0, 0, TimeSpan.Zero);
    private static JsonElement Parse(string json) => JsonDocument.Parse(json).RootElement;
    private static JsonElement Deck(string name) =>
        Parse($$"""{"profile":{"name":"{{name}}","keyCount":15,"pages":[{"name":"Keypad","keys":[]}]},"heldColour":"#FFB300"}""");

    [Fact]
    public void KeepsTheLastLotAcrossARestart()
    {
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".json");
        try
        {
            var store = new SharedDeckStore(path);
            Assert.Null(store.Current);
            var first = store.Share(Deck("One"), "An iPad", Now);
            var second = store.Share(Deck("Two"), "An iPad", Now);
            Assert.NotEqual(first.Revision, second.Revision);

            var again = new SharedDeckStore(path).Current;
            Assert.Equal(second.Revision, again?.Revision);
            Assert.Equal("An iPad", again?.SharedBy);
            Assert.Equal("Two", again?.Deck.GetProperty("profile").GetProperty("name").GetString());
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void TheSameKeysSentAgainAreTheSameRevision()
    {
        var store = new SharedDeckStore();
        Assert.Equal(store.Share(Deck("One"), "A", Now).Revision, store.Share(Deck("One"), "B", Now.AddHours(1)).Revision);
    }

    [Theory]
    [InlineData("[]")]
    [InlineData("{}")]
    [InlineData("""{"profile":{"keyCount":15,"pages":[]}}""")]
    [InlineData("""{"profile":{"keyCount":"15","pages":[{}]}}""")]
    public void RefusesAnythingElse(string json) => Assert.NotNull(SharedDeckStore.Problem(Parse(json)));

    [Fact]
    public void TakesAProfile() => Assert.Null(SharedDeckStore.Problem(Deck("One")));

    [Fact]
    public void ADamagedFileIsNoKeys()
    {
        var path = Path.GetTempFileName();
        try
        {
            File.WriteAllText(path, "{ not json");
            Assert.Null(new SharedDeckStore(path).Current);
        }
        finally { File.Delete(path); }
    }
}
