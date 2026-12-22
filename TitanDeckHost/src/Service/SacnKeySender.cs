using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using TitanDeckHost.Core.Sacn;
using TitanDeckHost.Core.Titan;

namespace TitanDeckHost.Service;

/// <summary>
/// Sends the Host's key presses as sACN (<see cref="SacnKeyStream"/>) for
/// Titan's Triggers window (Host 0.21). Multicast on every adapter that's up
/// and on the loopback one, with multicast loopback on, as Titan is on this
/// same PC. Nothing is sent, and no socket is open, until a key is pressed;
/// a while after the last one it says it's finished and closes them.
/// </summary>
public sealed class SacnKeySender(ILogger<SacnKeySender> log) : BackgroundService
{
    private sealed record Waiting(long Ticket, TaskCompletionSource<string?> Done);

    private readonly object _gate = new();
    private readonly SemaphoreSlim _wake = new(0);
    private readonly Dictionary<IPAddress, Socket> _sockets = [];
    private SacnKeyStream? _stream;
    private Waiting? _waiting;

    /// <summary>
    /// Presses these addresses one after the other; null once every packet has
    /// gone out, else why not. One at a time: the caller sees to that.
    /// </summary>
    public async Task<string?> Press(int universe, byte priority, Guid source, IReadOnlyList<int> addresses, int hold = SacnKeyStream.Hold)
    {
        var done = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (_gate)
        {
            if (_stream is { } old && (old.Universe != universe || old.Priority != priority || old.Source != source))
            {
                foreach (var packet in old.End(DateTimeOffset.UtcNow)) Send(packet, old.Universe);
                _stream = null;
            }
            _stream ??= new SacnKeyStream(universe, priority, source);
            _waiting = new Waiting(_stream.Press(addresses, hold), done);
        }
        _wake.Release();
        var patience = SacnKeyStream.Duration(addresses.Count, hold) + TimeSpan.FromSeconds(1);
        try
        {
            return await done.Task.WaitAsync(patience);
        }
        catch (TimeoutException)
        {
            lock (_gate) _stream?.Drop();   // never the rest of it later
            return "This PC was too busy to send the keys in time, so they may not all have gone out.";
        }
    }

    protected override async Task ExecuteAsync(CancellationToken stopping)
    {
        try
        {
            while (true)
            {
                await _wake.WaitAsync(stopping);
                lock (_gate)
                {
                    if (_stream is null) continue;   // woken for keys that went out with the ones before
                    OpenSockets();
                }
                using var timer = new PeriodicTimer(SacnKeyStream.FrameEvery);
                while (Tick()) await timer.WaitForNextTickAsync(stopping);
            }
        }
        catch (OperationCanceledException)
        {
            // stopping
        }
        finally
        {
            lock (_gate)
            {
                if (_stream is { } stream)
                    foreach (var packet in stream.End(DateTimeOffset.UtcNow)) Send(packet, stream.Universe);
                Close();
            }
        }
    }

    /// <summary>Sends the next packet, if there's one due. False once the universe has been let go.</summary>
    private bool Tick()
    {
        lock (_gate)
        {
            if (_stream is not { } stream) return false;
            if (stream.Next(DateTimeOffset.UtcNow) is { } packet && !Send(packet, stream.Universe) && _waiting is { } failed)
            {
                stream.Drop();
                _waiting = null;
                failed.Done.TrySetResult("This PC couldn't send sACN on any network adapter, so the keys may not all have gone out.");
            }
            if (_waiting is { } waiting && stream.IsSent(waiting.Ticket))
            {
                _waiting = null;
                waiting.Done.TrySetResult(null);
            }
            if (!stream.Finished) return true;
            _stream = null;
            Close();
            return false;
        }
    }

    /// <summary>One packet on every adapter; false when none took it. The same
    /// packet (and sequence number) on each, so Titan drops the copies.</summary>
    private bool Send(byte[] packet, int universe)
    {
        var to = new IPEndPoint(new IPAddress(SacnPacket.MulticastGroup(universe)), SacnPacket.Port);
        var sent = false;
        foreach (var (adapter, socket) in _sockets)
        {
            try
            {
                socket.SendTo(packet, to);
                sent = true;
            }
            catch (SocketException error)
            {
                log.LogDebug("Couldn't send a key on {Adapter}: {Error}", adapter, error.Message);
            }
        }
        return sent;
    }

    private void OpenSockets()
    {
        foreach (var adapter in Adapters().Prepend(IPAddress.Loopback).Where(a => !_sockets.ContainsKey(a)))
        {
            var socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
            try
            {
                socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastTimeToLive, 1);   // never past a router
                socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastLoopback, true);   // Titan's on this PC
                socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, adapter.GetAddressBytes());
                socket.Blocking = false;
                _sockets[adapter] = socket;
            }
            catch (SocketException)
            {
                socket.Dispose();   // an adapter that can't send multicast; the others still do
            }
        }
    }

    private void Close()
    {
        foreach (var socket in _sockets.Values) socket.Dispose();
        _sockets.Clear();
    }

    private static List<IPAddress> Adapters()
    {
        try
        {
            return NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up && n.SupportsMulticast
                            && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
                .SelectMany(n => n.GetIPProperties().UnicastAddresses)
                .Select(a => a.Address)
                .Where(a => a.AddressFamily == AddressFamily.InterNetwork)
                .Distinct()
                .ToList();
        }
        catch (NetworkInformationException)
        {
            return [];
        }
    }
}
