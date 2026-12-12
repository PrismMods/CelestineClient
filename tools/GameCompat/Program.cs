// GameCompat: indexes ADOFAI's game members per Steam build, and checks which builds a mod fits.
// It only reads assemblies with Cecil; it never loads or runs what it reads.

static int Usage()
{
    Console.Error.WriteLine("usage: GameCompat index <builds.tsv> <out.json.gz>");
    Console.Error.WriteLine("       GameCompat release <Assembly-CSharp.dll>");
    Console.Error.WriteLine("       GameCompat check <game-api.json.gz> <modDir> [--recommended <buildid>]");
    return 2;
}

return args switch
{
    ["index", var tsv, var output] => IndexCommand(tsv, output),
    ["release", var dll] => Index.Release(dll) is { } r ? Print(r) : 1,
    ["check", var api, var modDir] => CheckCommand(api, modDir, null),
    ["check", var api, var modDir, "--recommended", var id] => CheckCommand(api, modDir, id),
    _ => Usage(),
};

static int Print(object o) { Console.WriteLine(o); return 0; }

// builds.tsv: one build per line, "buildid\tmanifest\tversion\trelease\tbranch\tdate\tmanagedDir", in date order;
// "#branch\t<name>\t<buildid>" lines name each branch's current build.
static int IndexCommand(string tsv, string output)
{
    var builds = new List<(BuildInfo, string)>();
    var branches = new Dictionary<string, string>();
    foreach (var line in File.ReadLines(tsv).Where(l => l.Trim().Length > 0))
    {
        var f = line.Split('\t');
        if (f[0] == "#branch" && f.Length == 3) { branches[f[1]] = f[2]; continue; }
        if (f.Length != 7) { Console.Error.WriteLine($"bad line: {line}"); return 1; }
        builds.Add((new BuildInfo(f[0], f[1], f[2], int.Parse(f[3]), f[4], f[5]), f[6]));
    }
    var idx = Index.Build(builds, branches);
    idx.Save(output);
    Console.WriteLine($"indexed {idx.Builds.Count} builds, {idx.Members.Count()} members -> {output}");
    return 0;
}

// Prints one CompatResult as JSON (mod-compat.json's per-version object).
static int CheckCommand(string api, string modDir, string? recommended)
{
    var idx = GameIndex.Load(api);
    ModUse use;
    try { use = Scan.Mod(Directory.GetFiles(modDir, "*.dll", SearchOption.AllDirectories), idx); }
    catch (InvalidDataException e) { Console.Error.WriteLine(e.Message); return 1; }
    Console.WriteLine(System.Text.Json.JsonSerializer.Serialize(Solve.For(use, idx, recommended),
        new System.Text.Json.JsonSerializerOptions { PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase }));
    return 0;
}
