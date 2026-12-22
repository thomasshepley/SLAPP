namespace TitanDeckHost.Core.Sacn;

/// <summary>
/// The Host's own sACN universe, used only to press keys through Titan's
/// Triggers window: one address goes to full and back to zero per key, every
/// other address stays at zero. The caller asks for the next packet every
/// <see cref="FrameEvery"/> and sends it. Each state is held for several
/// packets, so one lost packet can't lose a key or run two together. After
/// the last key it keeps the universe alive for a while (a line soon after
/// starts at once), then says it's finished, so it never holds a universe.
/// No clock, thread or socket in here, so it's tested.
/// </summary>
public sealed class SacnKeyStream(int universe, byte priority, Guid source)
{
    public const string SourceName = "TitanDeck Host keys";
    /// <summary>40 a second: E1.31 allows up to 44.</summary>
    public static readonly TimeSpan FrameEvery = TimeSpan.FromMilliseconds(25);
    /// <summary>Packets with the key down, and with it up again after.</summary>
    public const int Hold = 3;
    public const int Gap = 3;
    /// <summary>Packets of nothing before the first key, so Titan has seen the universe at zero and sees the key go up.</summary>
    public const int Lead = 8;
    /// <summary>E1.31 keeps an unchanging universe alive about once a second.</summary>
    public static readonly TimeSpan KeepAliveEvery = TimeSpan.FromMilliseconds(800);
    public static readonly TimeSpan EndAfter = TimeSpan.FromSeconds(20);
    /// <summary>E1.31 sends "stream terminated" three times.</summary>
    private const int Goodbyes = 3;

    private readonly Queue<int> _frames = new();   // the address at full, 0 for none
    private long _queued;
    private long _sent;
    private byte _sequence;
    private DateTimeOffset _lastPacket;
    private DateTimeOffset _lastFrame;
    private int _goodbyes;

    public int Universe => universe;
    public byte Priority => priority;
    public Guid Source => source;
    /// <summary>Has been sent, and hasn't said goodbye.</summary>
    public bool Live { get; private set; }
    /// <summary>Nothing left to do: no keys waiting and the universe let go.</summary>
    public bool Finished => !Live && _frames.Count == 0;

    /// <summary>Queues key presses, in order. Returns a ticket for <see cref="IsSent"/>.</summary>
    public long Press(IReadOnlyList<int> addresses, int hold = Hold)
    {
        if (addresses.Any(a => a is < 1 or > 512)) throw new ArgumentOutOfRangeException(nameof(addresses), "DMX addresses are 1 to 512.");
        // From nothing, or while saying goodbye: Titan sees the universe start again.
        if (Finished || _goodbyes > 0) Add(0, Lead);
        _goodbyes = 0;
        foreach (var address in addresses)
        {
            Add(address, Math.Max(hold, 1));
            Add(0, Gap);
        }
        return _queued;
    }

    /// <summary>How long these key presses take to go out, from a standing start.</summary>
    public static TimeSpan Duration(int keys, int hold = Hold) => FrameEvery * (Lead + keys * (hold + Gap));

    /// <summary>Every packet of the presses the ticket is for has been handed out.</summary>
    public bool IsSent(long ticket) => _sent >= ticket;

    /// <summary>Drops the keys still waiting; the next packet is all zeros.</summary>
    public void Drop()
    {
        _frames.Clear();
        _sent = _queued;
        if (Live) Add(0, Gap);
    }

    /// <summary>The packet to send now, or null for none.</summary>
    public byte[]? Next(DateTimeOffset now)
    {
        if (_frames.TryDequeue(out var address))
        {
            Live = true;
            _sent++;
            _lastFrame = now;
            return Packet(address, now);
        }
        if (!Live) return null;
        if (now - _lastFrame >= EndAfter)
        {
            _goodbyes++;
            if (_goodbyes == Goodbyes) (Live, _goodbyes) = (false, 0);
            return Packet(0, now, terminated: true);
        }
        return now - _lastPacket >= KeepAliveEvery ? Packet(0, now) : null;
    }

    /// <summary>The packets that let go of the universe at once (the service stopping, or another universe picked).</summary>
    public IReadOnlyList<byte[]> End(DateTimeOffset now)
    {
        _frames.Clear();
        _sent = _queued;
        if (!Live) return [];
        (Live, _goodbyes) = (false, 0);
        return Enumerable.Range(0, Goodbyes).Select(_ => Packet(0, now, terminated: true)).Prepend(Packet(0, now)).ToList();
    }

    private void Add(int address, int packets)
    {
        for (var i = 0; i < packets; i++) _frames.Enqueue(address);
        _queued += packets;
    }

    private byte[] Packet(int address, DateTimeOffset now, bool terminated = false)
    {
        var levels = new byte[512];
        if (address > 0) levels[address - 1] = 255;
        _lastPacket = now;
        return SacnPacket.Build(universe, levels, _sequence++, source, SourceName, priority, terminated);
    }
}
