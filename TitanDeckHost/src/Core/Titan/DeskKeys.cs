namespace TitanDeckHost.Core.Titan;

/// <summary>
/// The deck's keypad typed on the Titan PC as if on its own keyboard, so it
/// lands on the desk's command line and the selection shows on the desk.
/// Titan captures the PC keyboard while it runs; its shortcuts (Avolites
/// manual, Front panel buttons, keyboard shortcuts): number keys, number-pad
/// * = @, / = Thro, + = And, - = Not, Enter, Esc = Exit.
/// Only these keys can be sent: a paired iPad can't type anything else on the PC.
/// Never Alt or any modifier: after Host 0.11 typed Alt+C (Clear) the desk's
/// own Clear and wheels stopped working, Host 0.14.1-0.14.3's Alt+C didn't
/// clear Titan 19's selection, and 0.15.1's Alt+arrows for RIG (Next,
/// Previous, Highlight) did nothing on Titan 19 either. TitanDeck's CLEAR goes
/// over CITP; RIG types fixture numbers.
/// Scan codes are PC set 1 (Extended = the E0 prefix). Keep in step with
/// TitanDeck's DeskKeys.swift.
/// </summary>
public static class DeskKeys
{
    public sealed record Key(ushort Scancode, bool Extended = false);

    public const int MaxPerRequest = 32;

    public static readonly IReadOnlyDictionary<string, Key> All = new Dictionary<string, Key>
    {
        ["1"] = new(0x02), ["2"] = new(0x03), ["3"] = new(0x04), ["4"] = new(0x05), ["5"] = new(0x06),
        ["6"] = new(0x07), ["7"] = new(0x08), ["8"] = new(0x09), ["9"] = new(0x0A), ["0"] = new(0x0B),
        ["."] = new(0x34),
        ["@"] = new(0x37),                     // * on the number pad
        ["thro"] = new(0x35, Extended: true),  // / on the number pad
        ["and"] = new(0x4E),                   // + on the number pad
        ["not"] = new(0x4A),                   // - on the number pad
        ["enter"] = new(0x1C),
        ["exit"] = new(0x01),                  // Esc
        ["backspace"] = new(0x0E),
    };

    /// <summary>
    /// The keys with every level command ("@ 64 Enter" on its own, as the
    /// deck's intensity keys and faded flashes type them) dropped when
    /// another level command comes straight after it: only the newest level
    /// is typed. Fewer keys in a row means fewer for Titan to miss, and a
    /// missed "@" or Enter in a run of them turned a level into a fixture
    /// number ("@ 64 @ 48" read as fixture 64), so fixtures got selected
    /// mid-fade. Anything else typed is kept as it is.
    /// </summary>
    public static IReadOnlyList<string> Coalesce(IReadOnlyList<string> keys)
    {
        var commands = new List<List<string>>();
        var current = new List<string>();
        foreach (var key in keys)
        {
            current.Add(key);
            if (key != "enter") continue;
            commands.Add(current);
            current = [];
        }
        if (current.Count > 0) commands.Add(current);
        var kept = new List<string>();
        for (var i = 0; i < commands.Count; i++)
        {
            var next = i + 1 < commands.Count ? commands[i + 1] : null;
            if (IsLevel(commands[i]) && next is not null && IsLevel(next)) continue;
            kept.AddRange(commands[i]);
        }
        return kept;
    }

    /// <summary>A whole request that is one level command and nothing else ("@ 6 4 Enter").</summary>
    public static bool IsLevelOnly(IReadOnlyList<string> keys) => IsLevel(keys.ToList());

    /// <summary>Fixtures as they're typed in front of a level: "1 THRU 10 AND 15" (no Enter). As TitanDeck's `DeskKeys.selecting`.</summary>
    public static IReadOnlyList<string> Naming(IEnumerable<int> fixtures)
    {
        var keys = new List<string>();
        var numbers = fixtures.Where(f => f > 0).Distinct().Order().ToList();
        for (var i = 0; i < numbers.Count; i++)
        {
            var first = i;
            while (i + 1 < numbers.Count && numbers[i + 1] == numbers[i] + 1) i++;
            if (i == first + 1) i = first;   // two in a row: "1 AND 2"
            if (keys.Count > 0) keys.Add("and");
            keys.AddRange(numbers[first].ToString().Select(c => c.ToString()));
            if (i == first) continue;
            keys.Add("thro");
            keys.AddRange(numbers[i].ToString().Select(c => c.ToString()));
        }
        return keys;
    }

    /// <summary>
    /// Whether whole lines select fixtures, and which are selected after them
    /// (null when that can't be told, such as with NOT).
    /// </summary>
    public static bool Selects(IReadOnlyList<string> keys, out IReadOnlySet<int>? fixtures)
    {
        fixtures = null;
        var selects = false;
        var line = new List<string>();
        foreach (var key in keys)
        {
            if (key == "exit") { line.Clear(); continue; }
            if (key != "enter") { line.Add(key); continue; }
            var names = line.TakeWhile(k => k != "@").ToList();
            line.Clear();
            if (names.Count == 0) continue;
            selects = true;
            fixtures = Named(names);
        }
        return selects;
    }

    private static HashSet<int>? Named(List<string> names)
    {
        var all = new HashSet<int>();
        foreach (var part in string.Concat(names.Select(k => k switch { "and" => "+", "thro" => ">", _ => k.Length == 1 ? k : "?" })).Split('+'))
        {
            var ends = part.Split('>');
            if (ends.Length > 2 || !ends.All(e => e.Length is > 0 and < 6 && e.All(char.IsAsciiDigit))) return null;
            var (from, to) = (int.Parse(ends[0]), int.Parse(ends[^1]));
            for (var f = Math.Min(from, to); f <= Math.Max(from, to); f++) all.Add(f);
        }
        return all;
    }

    /// <summary>"@", digits, Enter: a level for the selection.</summary>
    private static bool IsLevel(List<string> command) =>
        command.Count >= 3 && command[0] == "@" && command[^1] == "enter"
        && command.Skip(1).Take(command.Count - 2).All(k => k.Length == 1 && char.IsAsciiDigit(k[0]));

    /// <summary>
    /// A process that is Titan's (as <c>WindowsProbe</c> finds Titan running):
    /// "titan" in its name, and not TitanDeck Host itself.
    /// </summary>
    public static bool IsTitanProcess(string name) =>
        name.Contains("titan", StringComparison.OrdinalIgnoreCase)
        && !name.StartsWith("TitanDeckHost", StringComparison.OrdinalIgnoreCase)
        && !name.StartsWith("TitanDeck Host", StringComparison.OrdinalIgnoreCase);

    /// <summary>Why these keys can't be typed, or null when they all can.</summary>
    public static string? Problem(IReadOnlyList<string>? keys)
    {
        if (keys is null || keys.Count == 0) return "No keys.";
        if (keys.Count > MaxPerRequest) return $"At most {MaxPerRequest} keys at a time.";
        var unknown = keys.FirstOrDefault(k => !All.ContainsKey(k));
        return unknown is null ? null : $"\"{unknown}\" isn't a keypad key TitanDeck Host types.";
    }
}
