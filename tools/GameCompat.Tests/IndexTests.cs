using NUnit.Framework;

public class IndexTests
{
    static BuildInfo B(string id, string branch) => new(id, "m" + id, "3.0.0", int.Parse(id), branch, "2026-01-0" + id);

    [Test]
    public void Signatures_MethodOverloadsDiffer() =>
        Assert.That(Signatures.Of(Fixture.Asm("V1")), Does.Contain("M:GameTracker::AddHit(System.Single)")
            .And.Contain("M:GameTracker::AddHit(System.Single,System.Boolean)"));

    [Test]
    public void Signatures_PrivateFieldAndNestedType() =>
        Assert.That(Signatures.Of(Fixture.Asm("V2")), Does.Contain("F:GameTracker::addedLater").And.Contain("T:GameController/State"));

    [Test]
    public void Index_RangesFollowBuildOrder()
    {
        var idx = Index.Build(new[] { (B("1", "public"), Fixture.Dir("V1")), (B("2", "alpha"), Fixture.Dir("V2")) });
        Assert.That(idx.Has("F:GameTracker::addedLater", 0), Is.False);
        Assert.That(idx.Has("F:GameTracker::addedLater", 1), Is.True);
        Assert.That(idx.Has("M:GameController::OnlyInV1()", 0), Is.True);
        Assert.That(idx.Has("M:GameController::OnlyInV1()", 1), Is.False);
        Assert.That(idx.Has("M:GameTracker::AddHit(System.Single)", 0) && idx.Has("M:GameTracker::AddHit(System.Single)", 1));
        Assert.That(idx.Has("M:Nope::Nope()", 0), Is.False);
    }

    [Test]
    public void Index_SaveLoadRoundTrips()
    {
        var idx = Index.Build(new[] { (B("1", "public"), Fixture.Dir("V1")), (B("2", "alpha"), Fixture.Dir("V2")) },
            new Dictionary<string, string> { ["public"] = "1", ["alpha"] = "2" });
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json.gz");
        try
        {
            idx.Save(path);
            var back = GameIndex.Load(path);
            Assert.That(back.Builds, Is.EqualTo(idx.Builds));
            Assert.That(back.Branches, Is.EquivalentTo(idx.Branches));
            Assert.That(back.Has("F:GameTracker::addedLater", 1) && !back.Has("F:GameTracker::addedLater", 0));
            Assert.That(back.Has("M:GameController::OnlyInV1()", 0) && !back.Has("M:GameController::OnlyInV1()", 1));
        }
        finally { File.Delete(path); }
    }

    [Test]
    public void Index_SkipsFrameworkAssemblies()
    {
        var dir = Directory.CreateTempSubdirectory().FullName;
        try
        {
            File.Copy(Path.Combine(Fixture.Dir("V2"), "Assembly-CSharp.dll"), Path.Combine(dir, "System.Foo.dll"));
            var idx = Index.Build(new[] { (B("1", "public"), dir) });
            Assert.That(idx.Has("F:GameTracker::addedLater", 0), Is.False);
        }
        finally { Directory.Delete(dir, true); }
    }

    [Test] // fetch-builds.sh labels each downloaded build with its release number
    public void Release_ReadsReleaseNumber()
    {
        Assert.That(Index.Release(Path.Combine(Fixture.Dir("V1"), "Assembly-CSharp.dll")), Is.EqualTo(130));
        Assert.That(Index.Release(Path.Combine(Fixture.Dir("V2"), "Assembly-CSharp.dll")), Is.EqualTo(140));
    }
}
