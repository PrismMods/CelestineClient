using System.IO.Compression;
using System.Text.Json;
using Mono.Cecil;

/// <summary>One Steam build of the game, as the index labels it.</summary>
public sealed record BuildInfo(string Id, string Manifest, string Version, int Release, string Branch, string Date);

/// <summary>The game's members per build: each member with the inclusive ranges of build indices it exists in.</summary>
public sealed class GameIndex
{
    public IReadOnlyList<BuildInfo> Builds { get; }
    /// <summary>Branch name -> its current build id.</summary>
    public IReadOnlyDictionary<string, string> Branches { get; }
    readonly IReadOnlyDictionary<string, int[][]> _members;

    public GameIndex(IReadOnlyList<BuildInfo> builds, IReadOnlyDictionary<string, string> branches, IReadOnlyDictionary<string, int[][]> members)
    {
        Builds = builds; Branches = branches; _members = members;
    }

    public IEnumerable<string> Members => _members.Keys;

    /// <summary>Whether build <paramref name="buildIndex"/> has <paramref name="member"/>. "N:Type::Name" asks for
    /// any method or field of that name (a lookup by name, which matches any overload).</summary>
    public bool Has(string member, int buildIndex) =>
        (member.StartsWith("N:", StringComparison.Ordinal)
            ? ByName.TryGetValue(member[2..], out var all) ? all : Array.Empty<int[]>()
            : _members.TryGetValue(member, out var one) ? one : Array.Empty<int[]>())
        .Any(r => r[0] <= buildIndex && buildIndex <= r[1]);

    public bool HasAnywhere(string member) => Enumerable.Range(0, Builds.Count).Any(i => Has(member, i));

    public bool HasType(string typeFullName) => _members.ContainsKey("T:" + typeFullName);

    Dictionary<string, int[][]>? _byName;
    Dictionary<string, int[][]> ByName => _byName ??= _members
        .Where(kv => !kv.Key.StartsWith("T:", StringComparison.Ordinal))
        .GroupBy(kv => { var k = kv.Key[2..]; var p = k.IndexOf('('); return p < 0 ? k : k[..p]; }, StringComparer.Ordinal)
        .ToDictionary(g => g.Key, g => g.SelectMany(kv => kv.Value).ToArray(), StringComparer.Ordinal);

    sealed record Dto(List<BuildInfo> Builds, Dictionary<string, string> Branches, Dictionary<string, int[][]> Members);

    static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };

    public void Save(string path)
    {
        using var gz = new GZipStream(File.Create(path), CompressionLevel.SmallestSize);
        JsonSerializer.Serialize(gz, new Dto(Builds.ToList(), new(Branches), new(_members)), Json);
    }

    public static GameIndex Load(string path)
    {
        using var gz = new GZipStream(File.OpenRead(path), CompressionMode.Decompress);
        var d = JsonSerializer.Deserialize<Dto>(gz, Json) ?? throw new InvalidDataException($"{path}: empty index");
        return new GameIndex(d.Builds, d.Branches, d.Members);
    }
}

public static class Index
{
    /// <summary>The game's <c>Releases.releaseNumber</c> constant, or null when the assembly has none.</summary>
    public static int? Release(string assemblyCSharp)
    {
        using var asm = Mono.Cecil.AssemblyDefinition.ReadAssembly(assemblyCSharp);
        // In Releases since 3.x, in another class before.
        var all = asm.MainModule.Types.OrderByDescending(t => t.Name == "Releases").SelectMany(t => t.Fields);
        return all.Where(f => f.Name == "releaseNumber").Select(f => f.Constant).OfType<int>().Cast<int?>().FirstOrDefault();
    }

    static readonly string[] Framework = { "System", "Mono", "mscorlib", "netstandard", "Unity." };

    /// <summary>The game's own assemblies plus UnityEngine's; never the BCL, Mono or Unity packages.</summary>
    public static bool Indexed(string dllName)
    {
        var n = Path.GetFileNameWithoutExtension(dllName);
        if (n.StartsWith("Assembly-CSharp", StringComparison.Ordinal) || n.StartsWith("UnityEngine", StringComparison.Ordinal)) return true;
        return !Framework.Any(f => n.StartsWith(f, StringComparison.Ordinal));
    }

    /// <summary>Indexes <paramref name="builds"/>, given in date order; <paramref name="branches"/> maps branch -> current build id.</summary>
    public static GameIndex Build(IReadOnlyList<(BuildInfo Info, string ManagedDir)> builds, IReadOnlyDictionary<string, string>? branches = null)
    {
        var seen = new Dictionary<string, List<int>>(StringComparer.Ordinal);
        for (var i = 0; i < builds.Count; i++)
        foreach (var dll in Directory.GetFiles(builds[i].ManagedDir, "*.dll").Where(Indexed).OrderBy(p => p, StringComparer.Ordinal))
        {
            AssemblyDefinition asm;
            try { asm = AssemblyDefinition.ReadAssembly(dll); }
            catch (BadImageFormatException) { Console.Error.WriteLine($"skipped {dll}: not a .NET assembly"); continue; }
            using (asm)
                foreach (var sig in Signatures.Of(asm))
                {
                    if (!seen.TryGetValue(sig, out var at)) seen[sig] = at = new List<int>();
                    if (at.Count == 0 || at[^1] != i) at.Add(i);
                }
        }
        var members = seen.ToDictionary(kv => kv.Key, kv => Ranges(kv.Value), StringComparer.Ordinal);
        return new GameIndex(builds.Select(b => b.Info).ToList(), branches ?? new Dictionary<string, string>(), members);
    }

    static int[][] Ranges(List<int> sorted)
    {
        var r = new List<int[]>();
        foreach (var i in sorted)
            if (r.Count > 0 && r[^1][1] == i - 1) r[^1][1] = i;
            else r.Add(new[] { i, i });
        return r.ToArray();
    }
}
