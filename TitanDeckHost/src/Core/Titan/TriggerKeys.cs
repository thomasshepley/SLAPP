using TitanDeckHost.Core.Sacn;

namespace TitanDeckHost.Core.Titan;

/// <summary>A desk key and the DMX address that presses it. Label is what's printed on the desk.</summary>
public sealed record TriggerKey(string Key, string Label, int Address);

/// <summary>
/// The keypad on an sACN universe of its own, for Titan's Triggers window
/// (System > Triggers): a "Hardware" trigger on an address presses the desk's
/// button "just as if the user pressed the button" (Titan's manual, External
/// triggering). Titan is taught each key once with its Learn option. The
/// addresses are fixed: changing one would leave every taught desk pressing
/// the wrong key, so only ever add to the end. No Clear, as everywhere.
/// </summary>
public static class TriggerKeys
{
    /// <summary>High, so it's nobody's lighting universe, and in the range Titan's manual says it takes sACN on.</summary>
    public const int DefaultUniverse = 63000;

    /// <summary>In the order they're taught.</summary>
    public static readonly IReadOnlyList<TriggerKey> All =
    [
        new("1", "1", 1), new("2", "2", 2), new("3", "3", 3), new("4", "4", 4), new("5", "5", 5),
        new("6", "6", 6), new("7", "7", 7), new("8", "8", 8), new("9", "9", 9), new("0", "0", 10),
        new("@", "@", 11), new("thro", "Thro", 12), new("and", "And", 13), new("enter", "Enter", 14), new("exit", "Exit", 15),
    ];

    public static TriggerKey? Find(string? key) => All.FirstOrDefault(k => k.Key == key);

    /// <summary>Every fixture number and Enter: what the self test needs Titan to know.</summary>
    public static readonly IReadOnlyList<string> NeededToTest = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "enter"];

    /// <summary>
    /// Why the key presses can't go on this universe, or null when they can:
    /// it has to be a real sACN universe that nothing else is on. Full levels
    /// on a universe with lights on would flash them.
    /// </summary>
    /// <param name="patchedLines">DMX lines Titan's patch uses (line N is taken as universe N).</param>
    /// <param name="heard">Universes this PC hears from anything but the Host.</param>
    public static string? UniverseProblem(int universe, IEnumerable<int> patchedLines, IEnumerable<int> heard)
    {
        if (universe is < 1 or > SacnPacket.MaxUniverse) return $"sACN universes are 1 to {SacnPacket.MaxUniverse}.";
        if (patchedLines.Contains(universe))
            return $"Titan has fixtures patched on universe {universe}, so key presses there would change lights. Pick one nothing uses.";
        if (heard.Contains(universe)) return $"Something else on the network is sending sACN universe {universe}. Pick one nothing uses.";
        return null;
    }
}
