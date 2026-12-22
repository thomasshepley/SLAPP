namespace TitanDeckHost.Core.Titan;

/// <summary>One of Titan's own buttons, as its menu system names it.</summary>
public sealed record TitanInput(string Id, string Group, int Index);

/// <summary>
/// The keypad pressed as Titan's own buttons, through its WebAPI
/// (Menu/InjectInput: "Inject an input to the menu system. Inputs are button
/// hardware actions such as button presses and fader movements"), so nothing
/// is typed on the PC and Titan needn't be in front. Not InjectPanelInput,
/// which does the same but gets recorded in macros.
/// The names come from macros Titan itself recorded: NumericKeys.1, KeypadAt.0,
/// KeypadEnter.0 (all NoGroup) as they are here. KeypadThrough was only seen in
/// the older short form ("KeypadThrough" with no group), so its ".0" is by the
/// pattern of the others: unconfirmed. And, Not, "." and Backspace weren't
/// found anywhere (Avolites' API pages, the manual, recorded macros), so a
/// line with one of those stays on the typing route.
/// Not proven on Titan 19: its WebAPI is a separate user, so the keys may land
/// in that user's menus and never the desk's. The self test tells.
/// Never Clear: the deck's Clear has its own way (CITP, see TitanActions).
/// </summary>
public static class TitanInputs
{
    private const string NoGroup = "NoGroup";

    public static readonly IReadOnlyDictionary<string, TitanInput> Known = Enumerable.Range(0, 10)
        .Select(n => (Key: n.ToString(), Input: new TitanInput($"NumericKeys.{n}", NoGroup, n)))
        .Append(("@", new TitanInput("KeypadAt.0", NoGroup, 0)))
        .Append(("thro", new TitanInput("KeypadThrough.0", NoGroup, 0)))
        .Append(("enter", new TitanInput("KeypadEnter.0", NoGroup, 0)))
        .ToDictionary(k => k.Item1, k => k.Item2);

    /// <summary>
    /// The calls that press a key and let it go, or null for a key Titan's
    /// name isn't known for. Exit's button name isn't known either, but the
    /// WebAPI has the same thing as a function (what TitanDeck's Exit uses).
    /// </summary>
    public static IReadOnlyList<TitanCall>? Calls(string key)
    {
        if (key == "exit") return [TitanCall.Script("Menu/ExitRootOrLatched")];
        return Known.TryGetValue(key, out var input) ? [Inject("OnButtonDown", input), Inject("OnButtonUp", input)] : null;
    }

    private static TitanCall Inject(string type, TitanInput input) =>
        TitanCall.Script("Menu/InjectInput", ("type", type), ("id", input.Id), ("group", input.Group),
            ("index", input.Index.ToString(System.Globalization.CultureInfo.InvariantCulture)));
}
