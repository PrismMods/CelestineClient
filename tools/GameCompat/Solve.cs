/// <summary>Which indexed builds a mod fits. Fits are inclusive build-index ranges; Missing lists (at most 20)
/// members absent from the newest build, only when nothing fits.</summary>
public sealed record CompatResult(List<int[]> Fits, string? Recommended, int Checked, int Unchecked, List<string> Missing);

public static class Solve
{
    public static CompatResult For(ModUse use, GameIndex idx, string? overrideRecommended)
    {
        var n = idx.Builds.Count;
        var on = idx.Builds.Select(b => use.On(b.Release)).ToArray();
        // Nothing checked means nothing known: no fit, never "fits everything".
        bool Fits(int i, ModUse u) => u.Members.Count > 0 && u.Members.All(m => idx.Has(m, i));
        var fit = on.Select((u, i) => Fits(i, u)).ToArray();
        if (!fit.Any(f => f))
        {
            // No mod is made for no build at all: it names code of several and uses what is there (Iridium, Sapphire).
            var compiled = on.Select(u => u.Compiled()).ToArray();
            if (compiled.Where((u, i) => Fits(i, u)).Any()) (on, fit) = (compiled, compiled.Select((u, i) => Fits(i, u)).ToArray());
        }

        var fits = new List<int[]>();
        for (var i = 0; i < n; i++)
            if (fit[i])
                if (fits.Count > 0 && fits[^1][1] == i - 1) fits[^1][1] = i;
                else fits.Add(new[] { i, i });

        string? recommended = overrideRecommended;
        if (recommended is null && fits.Count > 0)
        {
            var newest = idx.Builds[fits[^1][1]];
            // On a tie (same version and release) prefer the newest public build.
            recommended = Enumerable.Range(0, n).Where(i => fit[i]).Select(i => idx.Builds[i])
                .LastOrDefault(b => b.Branch == "public" && b.Version == newest.Version && b.Release == newest.Release)?.Id ?? newest.Id;
        }

        // Counts and missing members are the recommended build's, or the newest one's when none is recommended.
        var at = Enumerable.Range(0, n).Where(i => idx.Builds[i].Id == recommended).DefaultIfEmpty(n - 1).First();
        var counted = n > 0 ? on[at] : use;
        var missing = fits.Count == 0 && n > 0
            ? on[n - 1].Members.Where(m => !idx.Has(m, n - 1)).OrderBy(m => m, StringComparer.Ordinal).Take(20).ToList()
            : new List<string>();
        return new CompatResult(fits, recommended, counted.Members.Count, counted.Unchecked, missing);
    }
}
