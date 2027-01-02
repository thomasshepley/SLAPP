using TitanDeckHost.Core.Rdp;

namespace TitanDeckHost.Core.Api;

/// <summary>
/// Shapes of the Host's JSON API (camelCase on the wire). The iPad side lives
/// in TitanDeck/Sources/Host - change both together, and bump
/// <see cref="ApiVersion"/> for anything that isn't purely additive.
/// </summary>
public static class Protocol
{
    public const int ApiVersion = 1;
    /// <summary>Paired API, reachable from the show network.</summary>
    public const int NetworkPort = 4431;
    /// <summary>Local control API for the Host's own window, on 127.0.0.1 only.</summary>
    public const int LocalPort = 4432;
    /// <summary>Bonjour/mDNS service type the iPad looks for.</summary>
    public const string ServiceType = "_titandeck-host._tcp";
}

/// <summary>The service's answer to the window's "are you there?" (Host 0.19.1).</summary>
public sealed record PingResponse(string Service, string Version);

public sealed record HelloResponse(string Name, string MachineName, string HostVersion, int ApiVersion, bool Paired);

public sealed record PairRequest(string Code, string DeviceName);

public sealed record PairResponse(string Token, string HostName, string DeviceId);

public sealed record CheckDto(string Id, string Title, string State, string Detail, string? Fix, string? FixTitle)
{
    public static CheckDto From(Check c) => new(c.Id, c.Title, c.State.ToString().ToLowerInvariant(), c.Detail,
        c.Fix == FixAction.None ? null : c.Fix.ToString(), c.Fix == FixAction.None ? null : c.FixTitle);
}

public sealed record StatusResponse(
    string Overall,
    IReadOnlyList<CheckDto> Checks,
    string Edition,
    string WindowsVersion,
    string TermsrvVersion,
    bool TitanRunning,
    int FilesWaitingForIPad,
    string HostVersion,
    string Mode = "test");

public sealed record FixRequest(string Action);

public sealed record FixResponse(bool Success, string Message);

/// <summary>Remote desktop picture settings on the PC. Strings are the enum
/// names in camelCase ("high", "minimumBandwidth"); preset is null when the
/// settings don't match one.</summary>
public sealed record RdpQualityDto(string ImageQuality, string Profile, int FrameRate, string? Preset)
{
    public static RdpQualityDto From(RdpServerQuality q) =>
        new(Camel(q.ImageQuality.ToString()), Camel(q.Profile.ToString()), q.FrameRate, q.Preset is { } p ? Camel(p.ToString()) : null);

    private static string Camel(string name) => char.ToLowerInvariant(name[0]) + name[1..];
}

/// <summary>Either a preset ("best", "balanced", "weakSignal") or the three settings.</summary>
public sealed record RdpQualityRequest(string? Preset, string? ImageQuality, string? Profile, int FrameRate)
{
    public RdpServerQuality? Resolve() =>
        Enum.TryParse<RdpPreset>(Preset, ignoreCase: true, out var preset) && Enum.IsDefined(preset)
            ? RdpServerQuality.For(preset)
            : RdpServerQuality.Parse(ImageQuality, Profile, FrameRate);
}

public sealed record FileEntry(string Name, long Size, DateTimeOffset Modified);

public sealed record UploadResponse(string SavedAs, long Size);

/// <summary>For the Host's own window: pairing code and paired devices.</summary>
public sealed record PairingInfo(string? Code, DateTimeOffset? Expires, IReadOnlyList<DeviceDto> Devices);

public sealed record DeviceDto(string Id, string Name, DateTimeOffset PairedAt, DateTimeOffset? LastSeen);

/// <summary>Live sACN levels of one universe (`GET /api/v1/dmx/{universe}`).
/// Levels are 0-255, starting at DMX address `start`. Sources are the
/// winning senders' names (Titan's own, normally).</summary>
public sealed record DmxLevelsDto(int Universe, int Start, IReadOnlyList<int> Levels, int Priority,
    IReadOnlyList<string> Sources, int AgeMs);

/// <summary>What the Host hears over sACN (`GET /api/v1/dmx`): universes with
/// a live source or announced by discovery, those it's listening to, and why
/// it can't listen, if it can't.</summary>
public sealed record DmxSummaryDto(IReadOnlyList<int> Universes, IReadOnlyList<int> Listening, string? Problem);

/// <summary>One fixture's level now (0...1), or why there isn't one. Source is
/// how its dimmer channel is known: "learnt", "personality" or "dimmer".</summary>
public sealed record FixtureLevelDto(int User, double? Level, string? Why, string? Source, int Universe);

/// <summary>Fixtures' levels (`GET /api/v1/levels?users=404,405`, the whole
/// patch without `users`; Host 0.20), from the sACN this PC hears and Titan's patch.</summary>
public sealed record LevelsDto(IReadOnlyList<FixtureLevelDto> Fixtures, IReadOnlyList<int> Hearing, string? Problem);

/// <summary>TitanDeck is about to set these fixtures to a level (0...1)
/// (`POST /api/v1/levels/expect`): the Host watches which of their channels get there.</summary>
public sealed record LevelsExpectRequest(IReadOnlyList<int> Fixtures, double Level);

/// <summary>Host updates (`GET /local/update`). Ready is the checked installer
/// to run, with its SHA-256 so the window can check it again before running it.</summary>
public sealed record UpdateStatusDto(string Current, string? Latest, bool Available, string? Notes, DateTimeOffset? Published,
    DateTimeOffset? Checked, string? Problem, double? Downloading, string? Ready, string? ReadySha256);

/// <summary>The Titan log since an entry (`GET /local/titanlog?after=`).</summary>
public sealed record TitanLogDto(IReadOnlyList<TitanDeckHost.Core.Titan.TitanLogEntry> Entries,
    IReadOnlyList<TitanDeckHost.Core.Titan.TitanPollSummary> Polls);


/// <summary>One patched fixture (`GET /api/v1/patch`). Universe is Titan's DMX
/// line, taken as the sACN universe it sends on (Titan's default). Intensity
/// is the channels its level is on, 0 = its first channel; null until its
/// personality is found.</summary>
public sealed record PatchFixtureDto(int User, string? Model, string? Mode, int Universe, int Address, int? Channels,
    IReadOnlyList<int>? Intensity, string? Legend);

/// <summary>The patch from Titan's newest patch report (Disk &gt; Reports).
/// Folders are where the Host looks.</summary>
public sealed record PatchDto(string? Source, DateTimeOffset? Written, DateTimeOffset? Read, IReadOnlyList<PatchFixtureDto> Fixtures,
    int Personalities, string? Problem, IReadOnlyList<string> Folders);

/// <summary>Test or Show (`GET/POST /local/mode`): "test" or "show".</summary>
public sealed record ModeDto(string Mode);

/// <summary>A network adapter, for choosing the one TitanDeck uses.</summary>
public sealed record NetworkAdapterDto(string Id, string Name, string Description, IReadOnlyList<string> Addresses, bool Up);

/// <summary>`GET /local/network`: the chosen adapter (null = automatic, every
/// adapter), the address(es) the Host announces, and why not, if the chosen
/// adapter can't be used.</summary>
public sealed record NetworkDto(string? Chosen, string? ChosenName, IReadOnlyList<string> Announcing, string? Problem,
    IReadOnlyList<NetworkAdapterDto> Adapters);

/// <summary>Pick the adapter for TitanDeck by id; null for automatic.</summary>
public sealed record NetworkChoiceRequest(string? Id);

/// <summary>A report file picked in the Host window.</summary>
public sealed record PatchImportRequest(string Name, string Text);

/// <summary>
/// `GET /api/v1/citp/selection`: the desk's selection as Titan shares it with
/// a CITP visualiser. Enabled = the switch is on (Test or Show mode);
/// linked = Titan is connected; fixtures are user numbers.
/// </summary>
public sealed record CitpSelectionDto(bool Enabled, bool Linked, string? Peer, IReadOnlyList<int> Fixtures, string? Problem);

/// <summary>Something on the network announcing itself over CITP (PINF PLoc).</summary>
public sealed record CitpPeerDto(string Address, string Type, string Name, string State, int TcpPort, bool OnThisPc, DateTimeOffset LastSeen);

/// <summary>`GET /local/citp`: the Host window's CITP card.</summary>
public sealed record CitpStatusDto(bool Enabled, bool Allowed, bool Running, int? ListeningPort, IReadOnlyList<CitpPeerDto> Peers,
    string? Connected, string? PeerShow, int Fixtures, IReadOnlyList<int> Selection, string? Problem, string? Announcing = null);

/// <summary>`POST /api/v1/desk/keys`: keypad keys to type on the PC for Titan
/// ("1", "@", "enter", "clear"...; see <c>DeskKeys</c>). Selected (Host 0.21.1,
/// optional): the fixtures a level on its own ("@ 5 0 enter") is for, so it
/// can't land on what another device has just selected. A refusal says
/// `nothingTyped` when the same line can safely be sent again.</summary>
public sealed record DeskKeysRequest(IReadOnlyList<string> Keys, IReadOnlyList<int>? Selected = null);

/// <summary>The answer to `POST /api/v1/desk/keys` (Host 0.19): how many keys,
/// and `Confirmed` when the Host window reported it typed them all. Route
/// (Host 0.21) is the way they went, as in <see cref="DeskRoutesDto"/>.</summary>
public sealed record DeskKeysResponse(int Typed, bool Confirmed, string? Route = null);

/// <summary>A way in to the desk's command line. Id is "typing", "titanKeys" or
/// "sacnKeys"; CanUse once its self test has worked on this PC; NotReady is
/// what's to be done before it can be tested.</summary>
public sealed record DeskRouteDto(string Id, string Name, bool CanUse, string? NotReady, TitanDeckHost.Core.Titan.RouteTestResult? Test);

/// <summary>A desk key for Titan's Triggers window: its address on the triggers' universe, and whether Titan has been taught it.</summary>
public sealed record TriggerKeyDto(string Key, string Label, int Address, bool Taught);

/// <summary>`GET /api/v1/desk/routes` (Host 0.21), and the answer to everything
/// under it: the ways in, which is used, and the sACN triggers. Fixture is the
/// first in Titan's patch; CantWatch is why a test couldn't tell (no selection
/// from the desk).</summary>
public sealed record DeskRoutesDto(string Chosen, IReadOnlyList<DeskRouteDto> Routes, int Universe, IReadOnlyList<TriggerKeyDto> Keys,
    int? Fixture, string? CantWatch);

/// <summary>`POST /api/v1/desk/routes/test` (Test mode): select a fixture on the desk this way and watch for it.</summary>
public sealed record DeskRouteTestRequest(string Route, int? Fixture);

/// <summary>`POST /api/v1/desk/routes/choose`: use this way from now on.</summary>
public sealed record DeskRouteChoiceRequest(string Route);

/// <summary>`POST /api/v1/desk/triggers/universe` (Test mode): the sACN universe the key presses go on.</summary>
public sealed record TriggerUniverseRequest(int Universe);

/// <summary>`POST /api/v1/desk/triggers/send` (Test mode): one key's address, up and down once, for Titan's Learn.</summary>
public sealed record TriggerSendRequest(string Key);

/// <summary>`POST /api/v1/desk/triggers/taught` (Test mode): Titan has (or hasn't) a trigger for this key.</summary>
public sealed record TriggerTaughtRequest(string Key, bool Taught);

/// <summary>`GET /local/desk/jobs/wait`: a line for the Host window to type, whole.</summary>
public sealed record DeskTypeJob(long Id, IReadOnlyList<string> Keys);

/// <summary>`POST /local/desk/jobs/done`: the Host window's report on a line.</summary>
public sealed record DeskJobDoneRequest(long Id, bool Typed, string? Problem, bool NothingTyped = false);

/// <summary>`POST /local/citp`: the on/off switch.</summary>
public sealed record CitpEnableRequest(bool Enabled);

/// <summary>The slate showing (`GET /api/v1/slate`): slate, take, day or night, FX.</summary>
public sealed record SlateStateDto(string Slate, int Take, bool Night, bool Fx);

/// <summary>One thing that changed: fixture user number (null for a bare address), attribute, percent before and after.</summary>
public sealed record LookChangeDto(int? Fixture, string What, double Before, double After);

/// <summary>A line of the Slate Book, without its levels. Kind is "slate", "take" or "change".</summary>
public sealed record SlateEntryDto(long Id, DateTimeOffset Time, string Kind, string Slate, int Take, bool Night, bool Fx,
    IReadOnlyList<LookChangeDto> Changes, string? Note);

/// <summary>
/// `GET /api/v1/slate`: the slate showing and today's book (newest last;
/// none with `?summary=true`).
/// Listening is false when no sACN is coming in (nothing can be logged);
/// Patched is how many fixtures the changes can be named by.
/// </summary>
public sealed record SlateBookDto(string Day, SlateStateDto State, IReadOnlyList<SlateEntryDto> Entries, IReadOnlyList<string> Days,
    bool Listening, int Patched, string? Problem);

/// <summary>`POST /api/v1/slate/new`: the next slate, or the one typed (blank = next).</summary>
public sealed record SlateNewRequest(string? Slate);

/// <summary>`POST /api/v1/slate/set`: change what's showing without logging a look. Nulls are left alone.</summary>
public sealed record SlateSetRequest(bool? Night, bool? Fx, string? Slate, int? Take);

/// <summary>`POST /api/v1/slate/note`: a note on a line of the book (blank removes it).</summary>
public sealed record SlateNoteRequest(string Day, long Id, string? Note);

/// <summary>`GET /api/v1/slate/match`: what's different now from a line of the book (Before = then, After = now).</summary>
public sealed record SlateMatchDto(SlateEntryDto Entry, IReadOnlyList<LookChangeDto> Differences, bool Listening);

/// <summary>A line of the Slate Book saved as a Titan cue (Host 0.23+). State is "ready", "live",
/// "missing", "changed" (not the cue that was saved any more) or "unknown" (Titan isn't answering).</summary>
public sealed record SlateCueDto(string Id, string Day, long EntryId, string Slate, int Take, bool Night, bool Fx,
    DateTimeOffset Saved, string Legend, string Place, string State);

/// <summary>`GET /api/v1/slate/cues`: newest first. Allowed is false in Show mode (releasing still works).</summary>
public sealed record SlateCuesDto(IReadOnlyList<SlateCueDto> Cues, bool Allowed, string? Problem);

/// <summary>`POST /api/v1/slate/cues/save`: a line to record on Titan; today's newest when nothing's given.</summary>
public sealed record SlateCueSaveRequest(string? Day, long? Id);

/// <summary>`POST /api/v1/slate/cues/recall|release|forget`.</summary>
public sealed record SlateCueRequest(string Id);

/// <summary>What happened, in a line, with every step.</summary>
public sealed record SlateCueActionDto(bool Ok, string Message, IReadOnlyList<string> Steps, SlateCueDto? Cue);

/// <summary>`POST /api/v1/actions/cue-fade`: a cue's fade time, set by the Host (Host 0.14+).</summary>
public sealed record CueFadeRequest(int TitanId, bool FadeOut, double Seconds);

/// <summary>What the Host did for a Titan action: whether it worked (checked), in a
/// line, and every step with Titan's answer.</summary>
public sealed record TitanActionDto(bool Ok, string Message, IReadOnlyList<string> Steps);

/// <summary>`GET /api/v1/groups/{titanId}/fixtures` (Host 0.17+): a Titan group's
/// fixture numbers, for TitanDeck to type on the desk and select the group.</summary>
public sealed record GroupFixturesDto(bool Ok, IReadOnlyList<int> Fixtures, string Message, IReadOnlyList<string> Steps);

/// <summary>One control of a Prism layer fixture and its value, as Titan's attribute editor shows it.</summary>
public sealed record FxControlValue(string Control, double Value);

/// <summary>`POST /api/v1/fx/layer` (Host 0.16+, Test mode): a Prism layer fixture's
/// controls set on the WebAPI user's programmer, and/or released.</summary>
public sealed record FxLayerRequest(int Fixture, IReadOnlyList<FxControlValue> Values, bool Release);

/// <summary>`POST /api/v1/fx/group` (Host 0.16+, Test mode): a pixel map's group
/// changed. Mode is replace, add or remove (Fixtures, by user number) or zone
/// (another group's fixtures, by its handle's Titan id).</summary>
public sealed record FxGroupRequest(int Group, string Mode, IReadOnlyList<int> Fixtures, int? ZoneTitanId);

/// <summary>A clip in a Prism bank: its place from 0, the number its name starts with (a media folder), and its file on the PC.</summary>
public sealed record PrismClipDto(int Index, int? Number, string Name, string? Path, long? Bytes, bool Exists);

/// <summary>A Prism bank (Titan's Folder): its place from 0, a number from its folder name, its name and clips (Titan's File).</summary>
public sealed record PrismBankDto(int Index, int? Number, string Name, IReadOnlyList<PrismClipDto> Clips);

/// <summary>
/// `GET /api/v1/fx/media?folder=`: the clips Prism has, bank by bank, read
/// from the file named in Source (Prism's project, or a folder of media).
/// </summary>
public sealed record PrismMediaDto(bool Ok, string Source, DateTimeOffset? Modified, IReadOnlyList<PrismBankDto> Banks,
                                   string Message, IReadOnlyList<string> Steps);

/// <summary>A control name and its id on the probed fixture (null: it hasn't got one).</summary>
public sealed record FxControlDto(string Name, int? Id);

/// <summary>`GET /api/v1/fx/probe?fixture=N&amp;names=a,b`: which controls a Prism layer fixture has.</summary>
public sealed record FxProbeDto(int Fixture, IReadOnlyList<FxControlDto> Controls, IReadOnlyList<string> Steps);
