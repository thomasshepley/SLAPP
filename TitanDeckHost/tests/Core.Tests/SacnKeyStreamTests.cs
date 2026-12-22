using TitanDeckHost.Core.Sacn;
using TitanDeckHost.Core.Titan;
using Xunit;

namespace TitanDeckHost.Core.Tests;

public class SacnKeyStreamTests
{
    private static readonly Guid Source = Guid.Parse("6d1b2c3a-0000-4000-8000-00000000c003");
    private static readonly DateTimeOffset T0 = new(2026, 12, 22, 20, 0, 0, TimeSpan.Zero);

    /// <summary>The stream run for a while, a tick at a time, as the service does.</summary>
    private static List<(DateTimeOffset At, SacnData Data)> Run(SacnKeyStream stream, DateTimeOffset from, TimeSpan time)
    {
        var packets = new List<(DateTimeOffset, SacnData)>();
        for (var now = from; now < from + time; now += SacnKeyStream.FrameEvery)
            if (stream.Next(now) is { } packet) packets.Add((now, SacnPacket.ParseData(packet)!));
        return packets;
    }

    private static int Pressed(SacnData data) => Array.IndexOf(data.Levels, (byte)255) + 1;

    /// <summary>The runs of packets with the same key down: (address, how many).</summary>
    private static List<(int Address, int Packets)> Runs(IEnumerable<SacnData> packets)
    {
        var runs = new List<(int Address, int Packets)>();
        foreach (var address in packets.Select(Pressed))
            if (runs.Count > 0 && runs[^1].Address == address) runs[^1] = (address, runs[^1].Packets + 1);
            else runs.Add((address, 1));
        return runs;
    }

    [Fact]
    public void PacketsAreProperSacn()
    {
        var levels = new byte[512];
        levels[10] = 255;
        var bytes = SacnPacket.Build(63000, levels, 9, Source, "TitanDeck Host keys", 100);
        Assert.Equal(638, bytes.Length);
        // The same bytes the tests' own hand-built packet has.
        Assert.Equal(SacnTests.Data(63000, levels, Source, sequence: 9, name: "TitanDeck Host keys"), bytes);
        var goodbye = SacnPacket.Build(63000, new byte[512], 10, Source, "TitanDeck Host keys", 100, terminated: true);
        Assert.Equal(0x40, goodbye[112]);
        Assert.True(SacnPacket.ParseData(goodbye)!.Terminated);
        Assert.Equal(new byte[] { 239, 255, 0xF6, 0x18 }, SacnPacket.MulticastGroup(63000));
    }

    [Fact]
    public void EachKeyGoesUpAndDownOnItsOwn()
    {
        var stream = new SacnKeyStream(63000, 100, Source);
        var ticket = stream.Press([1, 1, 14]);   // "1 1 Enter": the same key twice is two presses
        var packets = Run(stream, T0, SacnKeyStream.Duration(3)).Select(p => p.Data).ToList();
        Assert.Equal([(0, SacnKeyStream.Lead), (1, 3), (0, 3), (1, 3), (0, 3), (14, 3), (0, 3)], Runs(packets));
        Assert.All(packets, p => Assert.True(p.Levels.Count(l => l != 0) <= 1 && p.Levels.All(l => l is 0 or 255)));
        Assert.All(packets, p => Assert.Equal((63000, (byte)100, (byte)0), (p.Universe, p.Priority, p.StartCode)));
        Assert.True(stream.IsSent(ticket));
        // Every packet the next in sequence, so none is thrown away as late.
        for (var i = 1; i < packets.Count; i++) Assert.Equal((byte)(packets[i - 1].Sequence + 1), packets[i].Sequence);
    }

    [Fact]
    public void ALineIsntDoneUntilItsLastPacketIsOut()
    {
        var stream = new SacnKeyStream(63000, 100, Source);
        var ticket = stream.Press([14]);
        Run(stream, T0, SacnKeyStream.Duration(1) - SacnKeyStream.FrameEvery);
        Assert.False(stream.IsSent(ticket));
        stream.Next(T0.AddSeconds(1));
        Assert.True(stream.IsSent(ticket));
    }

    [Fact]
    public void ALineSoonAfterStartsStraightAway()
    {
        var stream = new SacnKeyStream(63000, 100, Source);
        stream.Press([1]);
        Run(stream, T0, TimeSpan.FromSeconds(5));
        stream.Press([2]);
        Assert.Equal(2, Pressed(SacnPacket.ParseData(stream.Next(T0.AddSeconds(5))!)!));
    }

    [Fact]
    public void ItKeepsTheUniverseAliveThenLetsItGo()
    {
        var stream = new SacnKeyStream(63000, 100, Source);
        stream.Press([1]);
        var packets = Run(stream, T0, TimeSpan.FromSeconds(30));
        // Never a gap a receiver would take for the source being lost.
        for (var i = 1; i < packets.Count; i++) Assert.True(packets[i].At - packets[i - 1].At < DmxUniverses.SourceTimeout);
        Assert.Equal([false, true, true, true], packets.TakeLast(4).Select(p => p.Data.Terminated));
        Assert.All(packets.TakeLast(4), p => Assert.Equal(0, Pressed(p.Data)));
        Assert.True(stream.Finished);
        Assert.True(packets[^1].At - T0 < SacnKeyStream.EndAfter + TimeSpan.FromSeconds(2));
        Assert.Null(stream.Next(T0.AddMinutes(5)));   // and sends nothing after

        // The next press starts again from zeros, the numbers carrying on.
        stream.Press([3]);
        var again = SacnPacket.ParseData(stream.Next(T0.AddMinutes(6))!)!;
        Assert.Equal(0, Pressed(again));
        Assert.Equal((byte)(packets[^1].Data.Sequence + 1), again.Sequence);
    }

    [Fact]
    public void AKeyDuringTheGoodbyeStartsItAgain()
    {
        var stream = new SacnKeyStream(63000, 100, Source);
        stream.Press([1]);
        var now = T0;
        while (true)
        {
            now += SacnKeyStream.FrameEvery;
            if (stream.Next(now) is { } packet && SacnPacket.ParseData(packet)!.Terminated) break;
        }
        stream.Press([5]);
        Assert.Equal([(0, SacnKeyStream.Lead), (5, 3), (0, 3)], Runs(Run(stream, now, SacnKeyStream.Duration(1)).Select(p => p.Data)));
    }

    [Fact]
    public void StoppingNeverLeavesAKeyDown()
    {
        var stream = new SacnKeyStream(63000, 100, Source);
        stream.Press([1, 2, 3]);
        for (var i = 0; i <= SacnKeyStream.Lead; i++) stream.Next(T0);   // the first key is down
        var goodbye = stream.End(T0).Select(p => SacnPacket.ParseData(p)!).ToList();
        Assert.Equal([false, true, true, true], goodbye.Select(p => p.Terminated));
        Assert.All(goodbye, p => Assert.Equal(0, Pressed(p)));
        Assert.True(stream.Finished);
        Assert.Empty(stream.End(T0));

        var dropped = new SacnKeyStream(63000, 100, Source);
        dropped.Press([1, 2, 3]);
        for (var i = 0; i <= SacnKeyStream.Lead; i++) dropped.Next(T0);
        dropped.Drop();
        Assert.Equal([(0, SacnKeyStream.Gap)], Runs(Run(dropped, T0, TimeSpan.FromMilliseconds(500)).Select(p => p.Data)));
    }

    [Fact]
    public void TheLongestLineIsOutBeforeTheIPadGivesUp()
    {
        // As DeskKeys.patience in the iPad's DeskKeys.swift, after waiting for the line before (2 s).
        foreach (var keys in new[] { 1, 7, DeskKeys.MaxPerRequest })
            Assert.True(DeskTypeQueue.TooOld + SacnKeyStream.Duration(keys) + TimeSpan.FromSeconds(1)
                        < DeskTypeQueue.Patience(keys) + TimeSpan.FromSeconds(1.5), $"{keys} keys");
        Assert.True(SacnKeyStream.FrameEvery >= TimeSpan.FromSeconds(1.0 / 44));
        Assert.Throws<ArgumentOutOfRangeException>(() => new SacnKeyStream(1, 100, Source).Press([0]));
    }

    [Fact]
    public void TheHostsOwnKeysArentLevels()
    {
        var store = new DmxUniverses { Ignore = Source };
        store.Accept(SacnPacket.Build(63000, [255], 1, Source, SacnKeyStream.SourceName), T0);
        Assert.Empty(store.Known(T0));
        store.Accept(SacnPacket.Build(63000, [255], 1, Guid.NewGuid(), "Something else"), T0);
        Assert.Equal([63000], store.Known(T0));
    }
}
