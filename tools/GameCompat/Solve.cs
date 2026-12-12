/// <summary>Which indexed builds a mod fits. Fits are inclusive build-index ranges; Missing lists (at most 20)
/// members absent from the newest build, only when nothing fits.</summary>
public sealed record CompatResult(List<int[]> Fits, string? Recommended, int Checked, int Unchecked, List<string> Missing);

public static class Solve
{
    public static CompatResult For(ModUse use, GameIndex idx, string? overrideRecommended)
    {
        var n = idx.Builds.Count;
        // Nothing checked means nothing known: no fit, never "fits everything".
        var fit = Enumerable.Range(0, n).Select(i => use.Members.Count > 0 && use.Members.All(m => idx.Has(m, i))).ToArray();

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

        var missing = fits.Count == 0 && use.Members.Count > 0 && n > 0
            ? use.Members.Where(m => !idx.Has(m, n - 1)).OrderBy(m => m, StringComparer.Ordinal).Take(20).ToList()
            : new List<string>();
        return new CompatResult(fits, recommended, use.Members.Count, use.Unchecked, missing);
    }
}
