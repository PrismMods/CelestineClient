using NUnit.Framework;

public class CheckTests
{
    static readonly GameIndex Idx = Index.Build(new[]
    {
        (new BuildInfo("1", "m1", "3.0.0", 1, "public", "2026-01-01"), Fixture.Dir("V1")),
        (new BuildInfo("2", "m2", "3.1.0", 2, "alpha", "2026-02-01"), Fixture.Dir("V2")),
    }, new Dictionary<string, string> { ["public"] = "1", ["alpha"] = "2" });

    static ModUse Use(params string[] members) => new(new HashSet<string>(members), 0);

    [Test]
    public void Check_UsesNewField_FitsOnlyV2()
    {
        var r = Solve.For(Scan.Mod(Fixture.Dll("ModUsesNew"), Idx), Idx, null);
        Assert.That(r.Fits, Is.EqualTo(new[] { new[] { 1, 1 } }));
        Assert.That(r.Recommended, Is.EqualTo("2"));
        Assert.That(r.Checked, Is.EqualTo(3)); // T:GameTracker, AddHit(float), addedLater
        Assert.That(r.Unchecked, Is.EqualTo(0));
    }

    [Test]
    public void Check_HarmonyAttributeTargetCounts() =>
        Assert.That(Scan.Mod(Fixture.Dll("ModHarmonyAttr"), Idx).Members, Does.Contain("M:GameTracker::AddHit(System.Single)"));

    [Test] // Review Focus 3
    public void Check_OnlyUnresolvableReflection_NoRecommendation()
    {
        var r = Solve.For(Scan.Mod(Fixture.Dll("ModReflectOnly"), Idx), Idx, null);
        Assert.That(r.Checked, Is.EqualTo(0));
        Assert.That(r.Unchecked, Is.EqualTo(2));
        Assert.That(r.Recommended, Is.Null);
        Assert.That(r.Fits, Is.Empty);
    }

    [Test]
    public void Check_NothingFits_ListsMissingFromNewest()
    {
        var r = Solve.For(Use("M:GameController::OnlyInV1()", "F:GameTracker::addedLater"), Idx, null);
        Assert.That(r.Fits, Is.Empty);
        Assert.That(r.Recommended, Is.Null);
        Assert.That(r.Missing, Is.EqualTo(new[] { "M:GameController::OnlyInV1()" }));
    }

    [Test]
    public void Check_PrefersPublicOnTie()
    {
        var idx = Index.Build(new[]
        {
            (new BuildInfo("1", "m1", "3.0.0", 1, "public", "2026-01-01"), Fixture.Dir("V1")),
            (new BuildInfo("2", "m2", "3.1.0", 2, "public", "2026-02-01"), Fixture.Dir("V2")),
            (new BuildInfo("3", "m3", "3.1.0", 2, "alpha", "2026-02-02"), Fixture.Dir("V2")),
        });
        Assert.That(Solve.For(Use("M:GameTracker::AddHit(System.Single)"), idx, null).Recommended, Is.EqualTo("2"));
    }

    [Test] // real index: five public 3.4.0 r150 builds; the newest is the one Steam serves
    public void Check_TieAmongPublicBuilds_Newest()
    {
        var idx = Index.Build(new[]
        {
            (new BuildInfo("1", "m1", "3.1.0", 2, "public", "2026-02-01"), Fixture.Dir("V2")),
            (new BuildInfo("2", "m1", "3.1.0", 2, "public", "2026-02-02"), Fixture.Dir("V2")),
            (new BuildInfo("3", "m2", "3.1.0", 2, "alpha", "2026-02-03"), Fixture.Dir("V2")),
        });
        Assert.That(Solve.For(Use("M:GameTracker::AddHit(System.Single)"), idx, null).Recommended, Is.EqualTo("2"));
    }

    [Test]
    public void Check_OverrideWins() =>
        Assert.That(Solve.For(Use("M:GameController::OnlyInV1()"), Idx, "2").Recommended, Is.EqualTo("2"));

    [Test]
    public void Check_NameLookupMatchesAnyOverload()
    {
        Assert.That(Idx.Has("N:GameTracker::AddHit", 0), Is.True);
        Assert.That(Idx.Has("N:GameController::OnlyInV1", 1), Is.False);
    }

    [Test] // a real mod's [HarmonyPatch(..., MethodType.Getter)] crashed the scan: the enum lives in 0Harmony, which mods don't ship
    public void Check_HarmonyEnumFromMissingAssembly_Read()
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        try
        {
            var dll = Path.Combine(dir, "ModHarmonyEnum.dll");
            File.Copy(Fixture.Dll("ModHarmonyEnum")[0], dll);
            var use = Scan.Mod(new[] { dll }, Idx);
            Assert.That(use.Members, Does.Contain("N:GameTracker::get_Score").And.Contain("N:GameTracker::AddHit"));
            Assert.That(Solve.For(use, Idx, null).Fits, Is.EqualTo(new[] { new[] { 0, 1 } }));
        }
        finally { Directory.Delete(dir, true); }
    }

    [Test] // final review C1: a mod's call to Make<T> reads Make(!!0), the game defines Make(T)
    public void Check_GenericGameMethodCall_Fits()
    {
        var use = Scan.Mod(Fixture.Dll("ModEdges"), Idx);
        Assert.That(use.Members, Does.Contain("N:GameGeneric::Make"));
        Assert.That(Solve.For(use, Idx, null).Fits, Is.EqualTo(new[] { new[] { 0, 1 } }));
    }

    [Test] // final review I1: reflection walks base types; a lookup the index can't place is unchecked, not missing
    public void Check_InheritedLookup_Unchecked()
    {
        var use = Scan.Mod(Fixture.Dll("ModEdges"), Idx);
        Assert.That(use.Members, Has.None.Contains("baseField"));
        Assert.That(use.Unchecked, Is.EqualTo(1));
    }

    [Test] // Course Mod on the real index: its own anonymous type shares a generated name with the game's
    public void Check_ModsOwnTypes_Ignored() =>
        Assert.That(Scan.Mod(Fixture.Dll("ModEdges"), Idx).Members, Has.None.Contains("AnonymousType"));
}
